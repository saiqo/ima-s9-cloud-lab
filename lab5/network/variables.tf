variable "aws_region" {
  description = "Région AWS du VPC de cours."
  type        = string
  default     = "eu-west-3"
}

variable "student_pair" {
  description = "Identifiant commun du binôme utilisé dans les noms AWS."
  type        = string
  default     = "student_21_8"
}

variable "student_x_number" {
  description = "Numéro de Student X, utilisé pour le CIDR privé."
  type        = number
  default     = 21
}

variable "student_y_number" {
  description = "Numéro de Student Y, utilisé pour les CIDR publics."
  type        = number
  default     = 8
}

