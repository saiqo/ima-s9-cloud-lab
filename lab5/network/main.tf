locals {
  # Pour le binôme 8/21 : privé .21, publics .8 et .108, tous en /24.
  private_cidr = "192.168.${var.student_x_number}.0/24"
  public_cidrs = {
    a = "192.168.${var.student_y_number}.0/24"
    b = "192.168.${100 + var.student_y_number}.0/24"
  }
}

# Subnet privé : aucune route Internet directe n'est ajoutée ici.
resource "aws_subnet" "private" {
  vpc_id                  = data.aws_vpc.lab5.id
  cidr_block              = local.private_cidr
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.student_pair}_Private"
  }
}

# Association explicite à une route table sans route Internet directe.
resource "aws_route_table" "private" {
  vpc_id = data.aws_vpc.lab5.id

  tags = {
    Name = "${var.student_pair}_private"
  }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# Deux subnets publics, placés dans deux zones de disponibilité différentes.
resource "aws_subnet" "public" {
  for_each = local.public_cidrs

  vpc_id                  = data.aws_vpc.lab5.id
  cidr_block              = each.value
  availability_zone       = data.aws_availability_zones.available.names[each.key == "a" ? 0 : 1]
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.student_pair}_Public_${each.key}"
  }
}

# Route Internet commune aux deux subnets publics.
resource "aws_route_table" "public" {
  vpc_id = data.aws_vpc.lab5.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = data.aws_internet_gateway.lab5.id
  }

  tags = {
    Name = "${var.student_pair}_public"
  }
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

# Security group attaché à l'ALB : HTTP depuis Internet.
resource "aws_security_group" "public" {
  name        = "${var.student_pair}_public"
  description = "Allow public HTTP traffic for LAB5"
  vpc_id      = data.aws_vpc.lab5.id

  ingress {
    description = "HTTP from Internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Allow outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.student_pair}_public"
  }
}

# Security group des instances : HTTP uniquement depuis le SG de l'ALB.
resource "aws_security_group" "internal" {
  name        = "${var.student_pair}_internal"
  description = "Allow HTTP only from the public load balancer"
  vpc_id      = data.aws_vpc.lab5.id

  ingress {
    description     = "HTTP from public load balancer"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.public.id]
  }

  egress {
    description = "Allow outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.student_pair}_internal"
  }
}

# ALB public avec une cible et une règle de chemin pour chaque application.
module "alb" {
  source = "./modules/alb"

  name               = "student-21-8-alb"
  vpc_id             = data.aws_vpc.lab5.id
  subnet_ids         = [for key in sort(keys(aws_subnet.public)) : aws_subnet.public[key].id]
  security_group_ids = [aws_security_group.public.id]

  target_groups = {
    nginx = {
      name         = "student-21-8-nginx"
      path_pattern = "/nginx*"
      priority     = 100
    }
    tomcat = {
      name         = "student-21-8-tomcat"
      path_pattern = "/tomcat*"
      priority     = 110
    }
  }

  # Attendre que les deux subnets soient réellement routés vers l'Internet Gateway.
  depends_on = [aws_route_table_association.public]
}
