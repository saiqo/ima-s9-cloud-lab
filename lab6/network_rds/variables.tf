variable "aws_region" {
  description = "Région AWS du VPC de cours."
  type        = string
  default     = "eu-west-3"
}

variable "vpc_name" {
  description = "Tag Name du VPC de cours à réutiliser."
  type        = string
  default     = "Lab5-6"
}

variable "student_pair" {
  description = "Identifiant du binôme utilisé dans les tags."
  type        = string
  default     = "student_21_8"
}

variable "student_x_number" {
  description = "Numéro de Student A, utilisé pour les CIDR privés."
  type        = number
  default     = 21
}

variable "student_y_number" {
  description = "Numéro de Student B, utilisé pour le CIDR public."
  type        = number
  default     = 8
}

variable "db_engine_version" {
  description = "Version mineure PostgreSQL 14 proposée par AWS RDS."
  type        = string
  default     = "14.25"
}

variable "bastion_sg_id" {
  description = "ID du Security Group Bastion fourni par Student B."
  type        = string
  default     = "sg-0f4746a5df9cef6b8"
}
