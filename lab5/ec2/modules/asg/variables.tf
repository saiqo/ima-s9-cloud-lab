variable "name" {
  description = "Nom de base pour le Launch Template, l'ASG et les instances EC2"
  type        = string
}

variable "ami_id" {
  description = "ID de l'AMI à utiliser dans le Launch Template"
  type        = string
}

variable "instance_type" {
  description = "Type d'instance EC2 (t2.micro ou t3.micro)"
  type        = string
  default     = "t3.micro"

  validation {
    condition     = contains(["t2.micro", "t3.micro"], var.instance_type)
    error_message = "instance_type doit être t2.micro ou t3.micro."
  }
}

variable "min_size" {
  description = "Nombre minimum d'instances dans l'ASG"
  type        = number
}

variable "max_size" {
  description = "Nombre maximum d'instances dans l'ASG"
  type        = number
}

variable "subnet_ids" {
  description = "Liste des IDs de subnets où déployer les instances de l'ASG"
  type        = list(string)
}

variable "security_group_ids" {
  description = "Liste des IDs de Security Groups à associer aux instances"
  type        = list(string)
}

variable "target_group_arns" {
  description = "Liste des ARNs de Target Groups ALB à attacher à l'ASG"
  type        = list(string)
  default     = []
}

variable "user_data" {
  description = "Script user_data (texte brut, encodé en base64 par le module)"
  type        = string
  default     = ""
}
