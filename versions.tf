terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 5.0" }
    random  = { source = "hashicorp/random", version = "~> 3.5" }
    archive = { source = "hashicorp/archive", version = "~> 2.4" }
  }
  # For CI/CD use a remote backend (S3 + DynamoDB lock):
  # backend "s3" { bucket = "..." key = "3tier/terraform.tfstate" region = "us-east-1" dynamodb_table = "tf-lock" }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = var.project_name, Environment = var.environment, ManagedBy = "terraform" }
  }
}
