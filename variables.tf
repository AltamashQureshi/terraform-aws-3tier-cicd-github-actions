variable "region" {
  type    = string
  default = "us-east-1"
}
variable "project_name" {
  type    = string
  default = "three-tier"
}
variable "environment" {
  type    = string
  default = "dev"
}
variable "alert_email" { type = string }
variable "my_ip_cidr" {
  type        = string
  description = "Your public IP as x.x.x.x/32; only this IP can reach the web tier"
}
variable "instance_type" {
  type    = string
  default = "t3.micro" # t2.micro where t3.micro is not free-tier eligible
}
variable "db_instance_class" {
  type    = string
  default = "db.t3.micro"
}
variable "monthly_budget_usd" {
  type    = number
  default = 5
}
