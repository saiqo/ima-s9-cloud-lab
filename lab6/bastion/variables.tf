variable "aws_region" {
  description = "Région AWS où déployer les ressources"
  type        = string
  default     = "eu-west-3"
}

variable "vpc_name" {
  description = "Nom du VPC existant"
  type        = string
  default     = "Lab5-6"
}

variable "student_pair" {
  description = "Identifiant du binôme (ex: student_21_8)"
  type        = string
  default     = "student_21_8"
}

variable "instance_type" {
  description = "Type d'instance EC2 pour le bastion (t2.micro ou t3.micro)"
  type        = string
  default     = "t3.micro"
}

variable "allowed_ssh_cidr" {
  description = "Plage d'adresses IP autorisées à accéder au bastion"
  type        = string
}

variable "ssh_public_key_path" {
  description = "Chemin vers la clé publique SSH"
  type        = string
  default     = "~/.ssh/aws-lab6.pub"

  validation {
    condition     = fileexists(pathexpand(var.ssh_public_key_path))
    error_message = "Le fichier de clé publique SSH est introuvable."
  }
}
