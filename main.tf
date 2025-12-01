provider "aws" {
  region = var.region
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

# Get latest Amazon Linux 2023 ARM64 Minimal AMI from SSM Parameter Store
data "aws_ssm_parameter" "amazon_linux_2023_arm64_minimal" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-minimal-kernel-default-arm64"
}

# Default VPC (used if vpc_id not specified)
data "aws_vpc" "default" {
  count   = var.vpc_id == null ? 1 : 0
  default = true
}

# Specified VPC (used if vpc_id is provided)
data "aws_vpc" "specified" {
  count = var.vpc_id != null ? 1 : 0
  id    = var.vpc_id
}

locals {
  vpc_id = var.vpc_id != null ? var.vpc_id : data.aws_vpc.default[0].id
}

# Get subnets for the VPC (used if subnet_id not specified)
data "aws_subnets" "vpc" {
  count = var.subnet_id == null ? 1 : 0
  filter {
    name   = "vpc-id"
    values = [local.vpc_id]
  }
}

# Get subnet details to determine AZ
data "aws_subnet" "selected" {
  id = var.subnet_id != null ? var.subnet_id : data.aws_subnets.vpc[0].ids[0]
}

locals {
  subnet_id         = var.subnet_id != null ? var.subnet_id : data.aws_subnets.vpc[0].ids[0]
  availability_zone = var.availability_zone != null ? var.availability_zone : data.aws_subnet.selected.availability_zone
}

# Security Group - open to internet for Let's Encrypt
resource "aws_security_group" "umami" {
  name        = "umami"
  description = "Security group for Umami analytics"
  vpc_id      = local.vpc_id

  # HTTP (for Let's Encrypt ACME challenge and redirect)
  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "HTTP for LetsEncrypt and redirect"
  }

  # HTTPS
  ingress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "HTTPS"
  }

  # SSH access (optional)
  dynamic "ingress" {
    for_each = var.allowed_ssh_cidr != null ? [var.allowed_ssh_cidr] : []
    content {
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
      description = "SSH access"
    }
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow all outbound"
  }

  tags = merge(var.tags, {
    Name = "umami"
  })
}

# EBS Data Volume (persistent, survives instance recycling)
resource "aws_ebs_volume" "umami_data" {
  availability_zone = local.availability_zone
  size              = var.data_volume_size
  type              = "gp3"
  encrypted         = true

  tags = merge(var.tags, {
    Name = "umami-data"
  })
}

# Elastic IP
resource "aws_eip" "umami" {
  domain = "vpc"

  tags = merge(var.tags, {
    Name = "umami"
  })
}

# IAM Role for EC2 to attach EBS and associate EIP
resource "aws_iam_role" "umami" {
  name = "umami-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })

  tags = var.tags
}

resource "aws_iam_role_policy" "umami" {
  name = "umami-ebs-eip-policy"
  role = aws_iam_role.umami.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ec2:AttachVolume",
          "ec2:DetachVolume",
          "ec2:DescribeVolumes"
        ]
        Resource = [
          aws_ebs_volume.umami_data.arn,
          "arn:aws:ec2:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:instance/*"
        ]
      },
      {
        Effect = "Allow"
        Action = [
          "ec2:AssociateAddress",
          "ec2:DescribeAddresses"
        ]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "cloudwatch:PutMetricData"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "cloudwatch:namespace" = "CWAgent"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "umami_ssm" {
  role       = aws_iam_role.umami.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "umami" {
  name = "umami-instance-profile"
  role = aws_iam_role.umami.name

  tags = var.tags
}

# Launch Template
resource "aws_launch_template" "umami" {
  name          = "umami"
  image_id      = data.aws_ssm_parameter.amazon_linux_2023_arm64_minimal.value
  instance_type = var.instance_type
  key_name      = var.ssh_key_name

  iam_instance_profile {
    arn = aws_iam_instance_profile.umami.arn
  }

  network_interfaces {
    associate_public_ip_address = true
    security_groups             = [aws_security_group.umami.id]
  }

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = var.root_volume_size
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/user_data.sh", {
    domain              = var.domain
    app_secret          = var.app_secret
    tracker_script_name = var.tracker_script_name
    ebs_volume_id       = aws_ebs_volume.umami_data.id
    eip_allocation_id   = aws_eip.umami.id
    aws_region          = var.region
    letsencrypt_email   = var.letsencrypt_email
  }))

  tag_specifications {
    resource_type = "instance"
    tags = merge(var.tags, {
      Name = "umami"
    })
  }

  tags = var.tags
}

# Auto Scaling Group
resource "aws_autoscaling_group" "umami" {
  name                = "umami"
  desired_capacity    = 1
  max_size            = 1
  min_size            = 1
  vpc_zone_identifier = [local.subnet_id]
  health_check_type   = "EC2"

  launch_template {
    id      = aws_launch_template.umami.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "umami"
    propagate_at_launch = true
  }

  dynamic "tag" {
    for_each = var.tags
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Route 53 DNS Record (optional)
data "aws_route53_zone" "main" {
  count = var.route53_zone_name != null ? 1 : 0
  name  = var.route53_zone_name
}

resource "aws_route53_record" "umami" {
  count   = var.route53_zone_name != null ? 1 : 0
  zone_id = data.aws_route53_zone.main[0].zone_id
  name    = var.domain
  type    = "A"
  ttl     = 300
  records = [aws_eip.umami.public_ip]
}

# SNS Topic for Alerts (optional)
resource "aws_sns_topic" "umami_alerts" {
  count = var.alert_email != null ? 1 : 0
  name  = "umami-alerts"
  tags  = var.tags
}

resource "aws_sns_topic_subscription" "umami_email" {
  count     = var.alert_email != null ? 1 : 0
  topic_arn = aws_sns_topic.umami_alerts[0].arn
  protocol  = "email"
  endpoint  = var.alert_email
}

# CloudWatch Alarms (optional - only created if alert_email is provided)
resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  count               = var.alert_email != null ? 1 : 0
  alarm_name          = "umami-cpu-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "cpu_usage_active"
  namespace           = "CWAgent"
  period              = 300
  statistic           = "Average"
  threshold           = var.cpu_threshold_percent
  alarm_description   = "Umami CPU usage above ${var.cpu_threshold_percent}%"
  alarm_actions       = [aws_sns_topic.umami_alerts[0].arn]
  ok_actions          = [aws_sns_topic.umami_alerts[0].arn]

  dimensions = {
    cpu = "cpu-total"
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "memory_high" {
  count               = var.alert_email != null ? 1 : 0
  alarm_name          = "umami-memory-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "mem_used_percent"
  namespace           = "CWAgent"
  period              = 300
  statistic           = "Average"
  threshold           = var.memory_threshold_percent
  alarm_description   = "Umami memory usage above ${var.memory_threshold_percent}%"
  alarm_actions       = [aws_sns_topic.umami_alerts[0].arn]
  ok_actions          = [aws_sns_topic.umami_alerts[0].arn]

  # Memory metric has no dimensions
  dimensions = {}

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "disk_high" {
  count               = var.alert_email != null ? 1 : 0
  alarm_name          = "umami-disk-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "disk_used_percent"
  namespace           = "CWAgent"
  period              = 300
  statistic           = "Average"
  threshold           = var.disk_threshold_percent
  alarm_description   = "Umami disk usage above ${var.disk_threshold_percent}%"
  alarm_actions       = [aws_sns_topic.umami_alerts[0].arn]
  ok_actions          = [aws_sns_topic.umami_alerts[0].arn]

  dimensions = {
    path   = "/"
    fstype = "xfs"
    device = "nvme0n1p1"
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "disk_data_high" {
  count               = var.alert_email != null ? 1 : 0
  alarm_name          = "umami-disk-data-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "disk_used_percent"
  namespace           = "CWAgent"
  period              = 300
  statistic           = "Average"
  threshold           = var.disk_threshold_percent
  alarm_description   = "Umami data disk usage above ${var.disk_threshold_percent}%"
  alarm_actions       = [aws_sns_topic.umami_alerts[0].arn]
  ok_actions          = [aws_sns_topic.umami_alerts[0].arn]

  dimensions = {
    path   = "/data"
    fstype = "ext4"
    device = "nvme1n1"
  }

  tags = var.tags
}

resource "aws_cloudwatch_metric_alarm" "docker_health" {
  count               = var.alert_email != null ? 1 : 0
  alarm_name          = "umami-docker-unhealthy"
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 2
  metric_name         = "docker_containers_running"
  namespace           = "CWAgent"
  period              = 300
  statistic           = "Minimum"
  threshold           = 3
  alarm_description   = "Less than 3 Docker containers running (expected: caddy, umami, postgres)"
  alarm_actions       = [aws_sns_topic.umami_alerts[0].arn]
  ok_actions          = [aws_sns_topic.umami_alerts[0].arn]

  dimensions = {
    InstanceId = "umami"
  }

  tags = var.tags
}
