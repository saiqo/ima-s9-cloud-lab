variable "name" {
  description = "Nom AWS de l'ALB (max 32 caractères, lettres/chiffres/tirets)."
  type        = string
}

variable "vpc_id" {
  description = "ID du VPC contenant l'ALB et les target groups."
  type        = string
}

variable "subnet_ids" {
  description = "IDs d'au moins deux subnets publics dans des AZ différentes."
  type        = list(string)

  validation {
    condition     = length(var.subnet_ids) >= 2
    error_message = "Un ALB Application doit utiliser au moins deux subnets."
  }
}

variable "security_group_ids" {
  description = "Security groups associés à l'ALB."
  type        = list(string)
}

variable "target_groups" {
  description = "Target groups avec leur nom, chemin de routage et priorité."
  type = map(object({
    name         = string
    path_pattern = string
    priority     = number
  }))
}
