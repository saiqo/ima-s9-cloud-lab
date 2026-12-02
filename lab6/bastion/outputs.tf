output "bastion_sg_id" {
  description = "Affiche l'id du SG pour le bastion"
  value = aws_security_group.bastion.id
}
