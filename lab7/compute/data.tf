# Une AMI est un modèle de système : cette recherche ne lance pas d'EC2.
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "state"
    values = ["available"]
  }
}

# Indépendant de Lab5-6 : lecture du VPC par défaut existant dans la région.
data "aws_vpc" "default" {
  default = true
}

# Le VPC peut contenir plusieurs subnets : on récupère les subnets par défaut.
data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }

  lifecycle {
    postcondition {
      condition     = length(self.ids) > 0
      error_message = "Aucun subnet par défaut trouvé dans ce VPC. Aucun réseau ne sera créé automatiquement."
    }
  }
}

# Le tri stabilise le choix : on prend le premier ID de subnet dans la liste triée.
data "aws_subnet" "public" {
  id = sort(data.aws_subnets.default.ids)[0]
}

# Recherche des associations explicites : cette liste peut être vide si le subnet
# utilise implicitement la table principale du VPC.
data "aws_route_tables" "subnet" {
  vpc_id = data.aws_vpc.default.id

  filter {
    name   = "association.subnet-id"
    values = [data.aws_subnet.public.id]
  }
}

# Association explicite si elle existe ; sinon, table principale du VPC.
# On vérifie ensuite sa route Internet sans créer ni modifier de route.
data "aws_route_table" "public" {
  route_table_id = length(data.aws_route_tables.subnet.ids) > 0 ? one(data.aws_route_tables.subnet.ids) : data.aws_vpc.default.main_route_table_id

  lifecycle {
    postcondition {
      condition = anytrue([
        for route in self.routes :
        route.cidr_block == "0.0.0.0/0" && can(regex("^igw-", route.gateway_id))
      ])
      error_message = "Le subnet sélectionné n'a pas de route IPv4 par défaut vers une Internet Gateway. Il ne convient pas à l'architecture publique prévue."
    }
  }
}
