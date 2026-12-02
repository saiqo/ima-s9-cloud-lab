# Identifiants IAM, disponibles après l'application des ressources concernées.
output "iam_role_arn" {
  description = "ARN du rôle de la future EC2, auquel est attachée la policy S3 shared."
  value       = aws_iam_role.ec2.arn
}

output "instance_profile_name" {
  description = "Nom du profil IAM à associer à la future EC2."
  value       = aws_iam_instance_profile.ec2.name
}

# Les autres sorties affichent les ressources existantes lues dans AWS.
output "ami_id" {
  description = "AMI Amazon Linux 2023 sélectionnée pour la future EC2."
  value       = data.aws_ami.al2023.id
}

output "vpc_id" {
  description = "VPC par défaut réutilisé, sans lien avec les ressources du LAB6."
  value       = data.aws_vpc.default.id
}

output "public_subnet_id" {
  description = "Subnet existant sélectionné pour la future EC2."
  value       = data.aws_subnet.public.id
}

output "public_subnet_az" {
  description = "Zone de disponibilité du subnet sélectionné."
  value       = data.aws_subnet.public.availability_zone
}

output "public_route_table_id" {
  description = "Table de routage vérifiée pour le subnet sélectionné."
  value       = data.aws_route_table.public.id
}

output "instance_id" {
  description = "Identifiant de l'EC2 LAB7 à retrouver dans la console AWS."
  value       = aws_instance.ec2.id
}

output "public_ip" {
  description = "IP publique pour la sortie Internet ; aucun port entrant n'est ouvert."
  value       = aws_instance.ec2.public_ip
}

output "ec2_security_group_id" {
  description = "Security Group de l'EC2 : aucune entrée, sorties IPv4 autorisées."
  value       = aws_security_group.ec2.id
}

output "ssm_start_session_command" {
  description = "Commande à lancer localement après l'enregistrement de l'EC2 dans SSM."
  value       = "aws ssm start-session --target ${aws_instance.ec2.id} --region ${var.aws_region}"
}
