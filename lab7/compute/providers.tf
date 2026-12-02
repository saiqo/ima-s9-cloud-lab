terraform {
  required_version = ">= 1.3.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # State propre à Student Y (21), distinct de storage.tfstate de Student X.
  # Le bucket backend et la table de verrouillage existent déjà : on ne les crée pas.
  backend "s3" {
    bucket         = "terraform-state-w9e85"
    key            = "global/s3/student_21_8/compute.tfstate"
    region         = "eu-west-3"
    dynamodb_table = "terraform-up-and-running-locks"
    encrypt        = true
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Pair = var.student_pair
      Lab  = "lab7"
    }
  }
}
