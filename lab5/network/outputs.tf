output "vpc_id" {
  description = "ID du VPC Lab5-6."
  value       = data.aws_vpc.lab5.id
}

output "vpc_cidr_block" {
  description = "CIDR du VPC de cours."
  value       = data.aws_vpc.lab5.cidr_block
}

output "private_subnet_id" {
  description = "ID du subnet privé destiné aux instances EC2."
  value       = aws_subnet.private.id
}

output "private_subnet_cidr" {
  description = "CIDR du subnet privé."
  value       = aws_subnet.private.cidr_block
}

output "public_subnet_ids" {
  description = "IDs des deux subnets publics, indexés par a et b."
  value       = { for az, subnet in aws_subnet.public : az => subnet.id }
}

output "public_subnet_cidrs" {
  description = "CIDR des deux subnets publics."
  value       = { for az, subnet in aws_subnet.public : az => subnet.cidr_block }
}

output "public_security_group_id" {
  description = "ID du security group public destiné à l'ALB."
  value       = aws_security_group.public.id
}

output "internal_security_group_id" {
  description = "ID du security group interne destiné aux instances."
  value       = aws_security_group.internal.id
}

output "alb_dns_name" {
  description = "DNS public de l'Application Load Balancer."
  value       = module.alb.dns_name
}

output "alb_arn" {
  description = "ARN de l'Application Load Balancer."
  value       = module.alb.arn
}

output "target_group_arns" {
  description = "ARN des target groups nginx et tomcat, à transmettre à Student Y."
  value       = module.alb.target_group_arns
}

output "target_group_names" {
  description = "Noms des target groups nginx et tomcat."
  value       = module.alb.target_group_names
}
