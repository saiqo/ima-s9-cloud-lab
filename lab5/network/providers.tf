terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # État réseau séparé de celui des EC2, dans le workspace default.
  backend "s3" {
    bucket         = "terraform-state-w9e85"
    key            = "global/s3/student_21_8/network.tfstate"
    region         = "eu-west-3"
    dynamodb_table = "terraform-up-and-running-locks"
    encrypt        = true
  }
}

provider "aws" {
  region = var.aws_region
}
