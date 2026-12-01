# Le VPC est fourni par le cours ; on le retrouve par son tag Name.
data "aws_vpc" "lab5" {
  filter {
    name   = "tag:Name"
    values = ["Lab5-6"]
  }
}

# Les deux subnets publics doivent se trouver dans des zones distinctes
# pour satisfaire la contrainte de l'Application Load Balancer.
data "aws_availability_zones" "available" {
  state = "available"
}

# On réutilise l'Internet Gateway déjà attachée au VPC du cours.
data "aws_internet_gateway" "lab5" {
  filter {
    name   = "attachment.vpc-id"
    values = [data.aws_vpc.lab5.id]
  }
}
