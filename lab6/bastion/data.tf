data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

data "aws_vpc" "lab" {
  filter {
    name   = "tag:Name"
    values = [var.vpc_name]
  }
}

# Query for ressource created by other student pair
data "aws_subnet" "public" {
  vpc_id = data.aws_vpc.lab.id

  filter {
    name   = "tag:Name"
    values = ["${var.student_pair}_lab6_Public_a"]
  }
}

# Check if the RDS SG created by Student A exists
data "aws_security_group" "rds" {
  vpc_id = data.aws_vpc.lab.id
  name   = "${var.student_pair}_lab6_rds"
}

# Ensure that the SSM parameters created by Student A exist and are accessible.
# The bastion reads its values dynamically via its IAM role, but for demonstration purposes, we can validate their existence here.
data "aws_ssm_parameter" "db" {
  for_each = toset(["host", "port", "dbname", "username"])
  name     = "/lab6/db/${var.student_pair}/${each.key}"
}