output "elastic_ip" {
  description = "Elastic IP address for DNS"
  value       = aws_eip.umami.public_ip
}

output "url" {
  description = "Umami URL"
  value       = "https://${var.domain}"
}

output "dns_record" {
  description = "DNS record to create (A record pointing to this IP)"
  value       = "${var.domain} -> ${aws_eip.umami.public_ip}"
}

output "asg_name" {
  description = "Auto Scaling Group name"
  value       = aws_autoscaling_group.umami.name
}

output "data_volume_id" {
  description = "EBS data volume ID"
  value       = aws_ebs_volume.umami_data.id
}

output "default_credentials" {
  description = "Default Umami login credentials (change immediately!)"
  value       = "username: admin, password: umami"
}

output "recycle_instance_command" {
  description = "Command to recycle the instance (terminate and let ASG replace it)"
  value       = "aws autoscaling set-desired-capacity --auto-scaling-group-name ${aws_autoscaling_group.umami.name} --desired-capacity 0 && sleep 30 && aws autoscaling set-desired-capacity --auto-scaling-group-name ${aws_autoscaling_group.umami.name} --desired-capacity 1"
}
