output "vpc_id" {
  description = "ID du VPC Lab5-6 réutilisé."
  value       = data.aws_vpc.lab6.id
}

output "rds_security_group_id" {
  description = "ID du Security Group RDS, qui autorise PostgreSQL depuis le bastion seulement."
  value       = aws_security_group.rds.id
}

output "db_subnet_group_name" {
  description = "Nom du groupe de subnets privés destiné à RDS."
  value       = aws_db_subnet_group.rds.name
}

output "rds_address" {
  description = "Adresse DNS privée de l'instance PostgreSQL (sans identifiants)."
  value       = aws_db_instance.rds.address
}

output "rds_port" {
  description = "Port PostgreSQL de l'instance RDS."
  value       = aws_db_instance.rds.port
}

output "ssm_parameter_prefix" {
  description = "Préfixe SSM des paramètres de connexion (pas leurs valeurs)."
  value       = local.ssm_prefix
}

output "private_subnet_ids" {
  description = "IDs des deux subnets privés, indexés par AZ a et b."
  value       = { for az, subnet in aws_subnet.private : az => subnet.id }
}

output "private_subnet_cidrs" {
  description = "CIDR des deux subnets privés."
  value       = { for az, subnet in aws_subnet.private : az => subnet.cidr_block }
}

output "public_subnet_id" {
  description = "ID du subnet public où Student B placera le bastion."
  value       = aws_subnet.public_a.id
}

output "public_subnet_cidr" {
  description = "CIDR du subnet public du bastion."
  value       = aws_subnet.public_a.cidr_block
}
