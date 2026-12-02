variable "aws_region" {
  description = "Région AWS où déployer les ressources"
  type        = string
  default     = "eu-west-3"
}

variable "student_pair" {
  description = "Identifiant du binôme (ex: student_21_8)"
  type        = string
  default     = "student_21_8"
}

variable "bucket_prefix" {
  description = "Prefix bucket s3"
  type        = string
  default     = "student-21-8-lab7-storage"
}
