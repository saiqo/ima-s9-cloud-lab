output "asg_name" {
  description = "Nom de l'Auto Scaling Group créé"
  value       = aws_autoscaling_group.this.name
}

output "asg_arn" {
  description = "ARN de l'Auto Scaling Group créé"
  value       = aws_autoscaling_group.this.arn
}

output "launch_template_id" {
  description = "ID du Launch Template créé"
  value       = aws_launch_template.this.id
}

output "launch_template_version" {
  description = "Version du Launch Template créé"
  value       = aws_launch_template.this.latest_version
}