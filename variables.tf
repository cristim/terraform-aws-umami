variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t4g.nano"
}

variable "region" {
  description = "AWS region"
  type        = string
  default     = "eu-west-1"
}

variable "domain" {
  description = "Domain for Umami (e.g., stats.example.com)"
  type        = string
}

variable "letsencrypt_email" {
  description = "Email for Let's Encrypt certificate notifications"
  type        = string
}

variable "app_secret" {
  description = "Random string for Umami APP_SECRET (generate with: openssl rand -hex 32)"
  type        = string
  sensitive   = true
}

variable "ssh_key_name" {
  description = "Name of the SSH key pair for EC2 access"
  type        = string
  default     = null
}

variable "allowed_ssh_cidr" {
  description = "CIDR block allowed for SSH access (e.g., your IP)"
  type        = string
  default     = null
}

variable "root_volume_size" {
  description = "Root EBS volume size in GB (needs ~8GB for Docker images)"
  type        = number
  default     = 8
}

variable "data_volume_size" {
  description = "Data EBS volume size in GB (for PostgreSQL and Caddy certs)"
  type        = number
  default     = 10
}

variable "tracker_script_name" {
  description = "Custom tracker script name to avoid ad blockers (e.g., 'data' becomes '/data.js')"
  type        = string
  default     = "data"
}

variable "vpc_id" {
  description = "VPC ID. If not specified, uses the default VPC"
  type        = string
  default     = null
}

variable "subnet_id" {
  description = "Subnet ID for the instance. If not specified, uses the first subnet in the VPC"
  type        = string
  default     = null
}

variable "availability_zone" {
  description = "Availability zone for the EBS volume. If not specified, uses the first available AZ"
  type        = string
  default     = null
}

variable "route53_zone_name" {
  description = "Route 53 hosted zone name (e.g., example.com). If provided, creates DNS A record for the domain"
  type        = string
  default     = null
}

variable "alert_email" {
  description = "Email address to receive monitoring alerts. If provided, creates SNS topic and CloudWatch alarms"
  type        = string
  default     = null
}

variable "disk_threshold_percent" {
  description = "Disk usage percentage threshold to trigger alert"
  type        = number
  default     = 80
}

variable "memory_threshold_percent" {
  description = "Memory usage percentage threshold to trigger alert"
  type        = number
  default     = 80
}

variable "cpu_threshold_percent" {
  description = "CPU usage percentage threshold to trigger alert"
  type        = number
  default     = 80
}

variable "tags" {
  description = "Tags to apply to resources"
  type        = map(string)
  default = {
    Terraform = "true"
    Project   = "umami"
  }
}
