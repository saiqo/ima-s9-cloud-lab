# Le VPC existe déjà : on le retrouve par son tag Name.
data "aws_vpc" "lab6" {
  filter {
    name   = "tag:Name"
    values = [var.vpc_name]
  }
}

# Les deux subnets privés doivent être dans des AZ différentes pour le DB Subnet Group.
data "aws_availability_zones" "available" {
  state = "available"
}

# La route table publique réutilisera l'Internet Gateway du VPC existant.
data "aws_internet_gateway" "lab6" {
  filter {
    name   = "attachment.vpc-id"
    values = [data.aws_vpc.lab6.id]
  }
}

# Le SG du bastion est créé dans le state de Student B ; on le lit par son ID.
data "aws_security_group" "bastion" {
  id = var.bastion_sg_id
}
