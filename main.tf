locals {
  name = "${var.project_name}-${var.environment}"
}

resource "random_id" "suffix" { byte_length = 3 }

module "network" {
  source   = "./modules/network"
  name     = local.name
  cidr     = "10.0.0.0/16"
  az_count = 2
}

############ Release bucket (the "deployment pipeline" target)
resource "aws_s3_bucket" "releases" {
  bucket        = "${local.name}-releases-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "releases" {
  bucket                  = aws_s3_bucket.releases.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "releases" {
  bucket = aws_s3_bucket.releases.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "releases" {
  bucket = aws_s3_bucket.releases.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "releases" {
  bucket = aws_s3_bucket.releases.id
  rule {
    id     = "expire-old-releases"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration { noncurrent_days = 14 }
  }
}

# Package + publish each tier. Changing app/ or frontend/ and running `terraform apply`
# uploads a new zip; instances detect the new ETag and roll it out themselves (pull-based deploy).
data "archive_file" "app" {
  type        = "zip"
  source_dir  = "${path.module}/app"
  output_path = "${path.module}/build/app.zip"
}

data "archive_file" "frontend" {
  type        = "zip"
  source_dir  = "${path.module}/frontend"
  output_path = "${path.module}/build/frontend.zip"
}

resource "aws_s3_object" "app_release" {
  bucket = aws_s3_bucket.releases.id
  key    = "app/release.zip"
  source = data.archive_file.app.output_path
  etag   = data.archive_file.app.output_md5
}

resource "aws_s3_object" "frontend_release" {
  bucket = aws_s3_bucket.releases.id
  key    = "web/release.zip"
  source = data.archive_file.frontend.output_path
  etag   = data.archive_file.frontend.output_md5
}

resource "aws_s3_object" "app_config" {
  bucket       = aws_s3_bucket.releases.id
  key          = "config/app.env"
  content_type = "text/plain"
  content      = <<-ENV
    DB_HOST=${aws_db_instance.db.address}
    DB_USER=${aws_db_instance.db.username}
    DB_PASS=${random_password.db.result}
    DB_NAME=${aws_db_instance.db.db_name}
  ENV
}
