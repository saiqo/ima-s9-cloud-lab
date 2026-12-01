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

data "aws_subnet" "private" {
  vpc_id = data.aws_vpc.lab.id

  filter {
    name   = "tag:Name"
    values = ["${local.prefix_underscore}_Private"]
  }
}

data "aws_security_group" "internal" {
  vpc_id = data.aws_vpc.lab.id
  name   = "${local.prefix_underscore}_internal"
}

data "aws_lb_target_group" "services" {
  for_each = local.services
  name     = "${local.prefix_dash}-${each.key}"
}
