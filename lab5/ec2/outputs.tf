output "asg_names" {
  description = "Noms des Auto Scaling Groups déployés (nginx et tomcat)"
  value       = { for service, mod in module.asg : service => mod.asg_name }
}

output "launch_template_ids" {
  description = "IDs des Launch Templates déployés (nginx et tomcat)"
  value       = { for service, mod in module.asg : service => mod.launch_template_id }
}
