terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # State propre à Student A, distinct de celui du bastion de Student B.
  backend "s3" {
    bucket         = "terraform-state-w9e85"
    key            = "global/s3/student_21_8/network_rds.tfstate"
    region         = "eu-west-3"
    dynamodb_table = "terraform-up-and-running-locks"
    encrypt        = true
  }
}

provider "aws" {
  region = var.aws_region
}
