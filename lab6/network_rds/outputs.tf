output "vpc_id" {
  description = "ID du VPC Lab5-6 réutilisé."
  value       = data.aws_vpc.lab6.id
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
