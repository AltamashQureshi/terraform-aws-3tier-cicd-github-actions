data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  puller_web = templatefile("${path.module}/templates/puller.sh.tftpl", {
    region   = var.region
    bucket   = aws_s3_bucket.releases.id
    prefix   = "web"
    dest     = "/var/www/frontend"
    post_cmd = "true"
  })
  puller_app = templatefile("${path.module}/templates/puller.sh.tftpl", {
    region   = var.region
    bucket   = aws_s3_bucket.releases.id
    prefix   = "app"
    dest     = "/opt/app"
    post_cmd = "aws s3 cp s3://${aws_s3_bucket.releases.id}/config/app.env /etc/app.env && systemctl restart app"
  })
}

# ---- App tier: PRIVATE subnet, no public IP, no NAT (reaches S3 via gateway endpoint)
resource "aws_instance" "app" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = module.network.private_subnet_ids[0]
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.app.name

  metadata_options { http_tokens = "required" }
  root_block_device {
    volume_size = 8
    volume_type = "gp3"
    encrypted   = true
  }

  user_data = templatefile("${path.module}/templates/app.sh.tftpl", {
    puller = local.puller_app
  })
  user_data_replace_on_change = true
  depends_on                  = [aws_s3_object.app_release, aws_s3_object.app_config, module.network]
  tags                        = { Name = "${local.name}-app", Tier = "app" }
}

# ---- Web tier: PUBLIC subnet, nginx serves the frontend and reverse-proxies /api to the app tier
resource "aws_instance" "web" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = module.network.public_subnet_ids[0]
  vpc_security_group_ids = [aws_security_group.web.id]
  iam_instance_profile   = aws_iam_instance_profile.web.name

  metadata_options { http_tokens = "required" }
  root_block_device {
    volume_size = 8
    volume_type = "gp3"
    encrypted   = true
  }

  user_data = templatefile("${path.module}/templates/web.sh.tftpl", {
    puller = local.puller_web
    app_ip = aws_instance.app.private_ip
  })
  user_data_replace_on_change = true
  depends_on                  = [aws_s3_object.frontend_release]
  tags                        = { Name = "${local.name}-web", Tier = "web" }
}
