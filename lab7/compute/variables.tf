variable "aws_region" {
  description = "Région dans laquelle rechercher le réseau et l'AMI."
  type        = string
  default     = "eu-west-3"
}

variable "student_pair" {
  description = "Identifiant du binôme : Student X = 8, Student Y = 21."
  type        = string
  default     = "student_21_8"
}

variable "instance_type" {
  description = "Taille de l'EC2 dédiée au LAB7."
  type        = string
  default     = "t3.micro"
}

# Valeurs obligatoires fournies par Student X pour cibler la policy S3.
variable "bucket_name" {
  description = "Nom du bucket LAB7 fourni par Student X, pas le bucket du backend."
  type        = string
  nullable    = false
}

variable "bucket_arn" {
  description = "ARN du bucket LAB7 fourni par Student X, utilisé par la policy IAM."
  type        = string
  nullable    = false
}
