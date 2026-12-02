output "bastion_sg_id" {
  description = "Affiche l'id du SG pour le bastion"
<<<<<<< HEAD
  value = aws_security_group.bastion.id
}
=======
  value       = aws_security_group.bastion.id
}

output "bastion_public_ip" {
  description = "Affiche l'IP publique du bastion"
  value       = aws_instance.bastion.public_ip
}

output "ssh_command" {
  description = "Commande SSH pour se connecter au bastion"
  value       = "ssh -i ${trimsuffix(var.ssh_public_key_path, ".pub")} ec2-user@${aws_instance.bastion.public_ip}"
}
>>>>>>> ff49b19 (Finalisation bastion lab6)
