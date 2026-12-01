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

# data "aws_subnet" "public" {
#     vpc_id = data.aws_vpc.lab.id

#     filter {
#         name   = "tag:Name"
#         values = ["${var.student_pair}_lab6_Public_a"]
#     }
# }
