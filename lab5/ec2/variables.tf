variable "aws_region" {
  description = "Région AWS où déployer les ressources"
  type        = string
  default     = "eu-west-3"
}

variable "vpc_name" {
  description = "Tag Name du VPC existant"
  type        = string
  default     = "Lab5-6"
}

variable "student_x" {
  description = "Numéro de Student X (partie réseau)"
  type        = number
  default     = 21
}

variable "student_y" {
  description = "Numéro de Student Y (partie EC2 / ASG)"
  type        = number
  default     = 8
}

variable "instance_type" {
  description = "Type d'instance EC2 pour les ASG (t2.micro ou t3.micro)"
  type        = string
  default     = "t3.micro"

  validation {
    condition     = contains(["t2.micro", "t3.micro"], var.instance_type)
    error_message = "instance_type doit être t2.micro ou t3.micro."
  }
}

variable "asg_min_size" {
  description = "Nombre minimum d'instances par ASG"
  type        = number
  default     = 2
}

variable "asg_max_size" {
  description = "Nombre maximum d'instances par ASG"
  type        = number
  default     = 2
}
