locals {
  # Avec Student A = 21 et Student B = 8 : privés .21/.121, public .8.
  private_cidrs = {
    a = "192.168.${var.student_x_number}.0/24"
    b = "192.168.${100 + var.student_x_number}.0/24"
  }
  public_cidr = "192.168.${var.student_y_number}.0/24"
  ssm_prefix  = "/lab6/db/${var.student_pair}"
}

# Security Group RDS : PostgreSQL est accessible uniquement depuis le bastion.
resource "aws_security_group" "rds" {
  name        = "${var.student_pair}_lab6_rds"
  description = "Security group for the Lab 6 PostgreSQL database"
  vpc_id      = data.aws_vpc.lab6.id

  # Une référence à un SG autorise les instances qui le portent, pas toute une IP.
  ingress {
    description     = "PostgreSQL from the bastion only"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [data.aws_security_group.bastion.id]
  }

  # Le RDS n'a pas besoin d'initier de connexion, mais on garde la sortie
  # standard autorisée. Les réponses aux connexions entrantes sont stateful.
  egress {
    description = "Allow outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.student_pair}_lab6_rds"
  }

  lifecycle {
    precondition {
      condition     = data.aws_security_group.bastion.vpc_id == data.aws_vpc.lab6.id
      error_message = "Le Security Group du bastion doit appartenir au VPC Lab5-6."
    }
  }
}

# RDS exige un DB Subnet Group : il indique les subnets privés utilisables.
# Deux AZ sont déclarées, mais la base reste simple AZ (multi_az = false).
resource "aws_db_subnet_group" "rds" {
  name        = "student-21-8-lab6-db-subnets"
  description = "Private subnets for the Lab 6 PostgreSQL database"
  subnet_ids  = [for subnet in aws_subnet.private : subnet.id]

  tags = {
    Name = "student-21-8-lab6-db-subnets"
  }
}

# Le mot de passe est généré une seule fois puis conservé dans le state Terraform.
# Le state S3 est chiffré ; on ne publie jamais ce secret dans un output.
resource "random_password" "rds_master" {
  length  = 24
  special = false
}

# Base PostgreSQL privée : elle utilise les deux subnets via le DB Subnet Group
# et le Security Group RDS, qui n'accepte que le trafic du bastion sur 5432.
resource "aws_db_instance" "rds" {
  identifier                 = "student-21-8-lab6-db"
  engine                     = "postgres"
  engine_version             = var.db_engine_version
  instance_class             = "db.t3.micro"
  allocated_storage          = 20
  storage_encrypted          = true
  db_name                    = "labdb"
  username                   = "labadmin"
  password                   = random_password.rds_master.result
  port                       = 5432
  db_subnet_group_name       = aws_db_subnet_group.rds.name
  vpc_security_group_ids     = [aws_security_group.rds.id]
  publicly_accessible        = false
  multi_az                   = false
  auto_minor_version_upgrade = true
  backup_retention_period    = 0
  deletion_protection        = false
  skip_final_snapshot        = true

  tags = {
    Name = "student-21-8-lab6-db"
  }
}

# Paramètres de connexion lisibles par le rôle IAM du futur bastion.
# Les valeurs viennent directement de l'instance RDS, sans copie manuelle.
resource "aws_ssm_parameter" "rds_connection" {
  for_each = {
    host     = aws_db_instance.rds.address
    port     = tostring(aws_db_instance.rds.port)
    dbname   = aws_db_instance.rds.db_name
    username = aws_db_instance.rds.username
  }

  name        = "${local.ssm_prefix}/${each.key}"
  description = "Lab 6 PostgreSQL connection setting: ${each.key}"
  type        = "String"
  value       = each.value
}

# SecureString chiffre le paramètre dans Parameter Store avec la clé AWS par défaut.
# Attention : comme tout secret géré par Terraform, sa valeur est aussi dans le state.
resource "aws_ssm_parameter" "rds_password" {
  name        = "${local.ssm_prefix}/password"
  description = "Lab 6 PostgreSQL master password"
  type        = "SecureString"
  value       = random_password.rds_master.result
}

# Deux subnets privés dans deux AZ, utilisés plus tard par le DB Subnet Group RDS.
resource "aws_subnet" "private" {
  for_each = local.private_cidrs

  vpc_id                  = data.aws_vpc.lab6.id
  cidr_block              = each.value
  availability_zone       = data.aws_availability_zones.available.names[each.key == "a" ? 0 : 1]
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.student_pair}_lab6_Private_${each.key}"
  }
}

# Route table isolée : les subnets privés ne reçoivent pas de route Internet directe.
resource "aws_route_table" "private" {
  vpc_id = data.aws_vpc.lab6.id

  tags = {
    Name = "${var.student_pair}_lab6_private"
  }
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private.id
}

# Un subnet public pour le bastion de Student B.
resource "aws_subnet" "public_a" {
  vpc_id                  = data.aws_vpc.lab6.id
  cidr_block              = local.public_cidr
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.student_pair}_lab6_Public_a"
  }
}

resource "aws_route_table" "public" {
  vpc_id = data.aws_vpc.lab6.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = data.aws_internet_gateway.lab6.id
  }

  tags = {
    Name = "${var.student_pair}_lab6_public"
  }
}

resource "aws_route_table_association" "public_a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public.id
}
