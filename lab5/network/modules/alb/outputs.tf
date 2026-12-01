output "arn" {
  description = "ARN de l'ALB."
  value       = aws_lb.this.arn
}

output "dns_name" {
  description = "DNS public de l'ALB."
  value       = aws_lb.this.dns_name
}

output "zone_id" {
  description = "Zone ID hébergée de l'ALB."
  value       = aws_lb.this.zone_id
}

output "target_group_arns" {
  description = "ARN des target groups indexés par application."
  value       = { for app, target_group in aws_lb_target_group.this : app => target_group.arn }
}

output "target_group_names" {
  description = "Noms des target groups indexés par application."
  value       = { for app, target_group in aws_lb_target_group.this : app => target_group.name }
}
