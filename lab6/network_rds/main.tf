locals {
  # Avec Student A = 21 et Student B = 8 : privés .21/.121, public .8.
  private_cidrs = {
    a = "192.168.${var.student_x_number}.0/24"
    b = "192.168.${100 + var.student_x_number}.0/24"
  }
  public_cidr = "192.168.${var.student_y_number}.0/24"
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
