########################
# Security Group
########################
# Bastion Security Group
resource "aws_security_group" "bastion" {
  name        = "${var.student_pair}_lab6_bastion"
  vpc_id      = data.aws_vpc.lab.id
  description = "Allow inbound SSH (port 22) from lab student IP range"
  ingress {
    description = "SSH from allowed CIDR"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.allowed_ssh_cidr]
  }
  egress {
    description = "Allow all outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "${var.student_pair}_lab6_bastion"
  }
}


########################
# IAM Role and Policy 
########################
# IAM Role for Bastion Host : who can use the role (trust policy)
resource "aws_iam_role" "bastion" {
  name = "${var.student_pair}_lab6_bastion_role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Sid       = ""
      Principal = { Service = "ec2.amazonaws.com" }
    }, ]
  })
}

# IAM Policy for Bastion Host -> what the role can do (policy to read SSM parameters)
resource "aws_iam_role_policy" "ssm_read" {
  name = "${var.student_pair}_lab6_ssm_read"
  role = aws_iam_role.bastion.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
      Resource = "arn:aws:ssm:${var.aws_region}:*:parameter/lab6/db/${var.student_pair}/*"
    }, ]
  })
}

# IAM Instance Profile -> for the future EC2 instance to use the IAM role
resource "aws_iam_instance_profile" "bastion" {
  name = "${var.student_pair}_lab6_bastion_profile"
  role = aws_iam_role.bastion.name
}

# Connect without SSH key, using SSM Session Manager, AmazonSSMManagedInstanceCore is managed by AWS to allow minimal permissions for SSM Session Manager to work
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.bastion.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}


########################
# Bastion EC2 Instance
########################
resource "aws_key_pair" "bastion" {
  key_name   = "${var.student_pair}_lab6_bastion_key"
  public_key = file(pathexpand(var.ssh_public_key_path))

}

resource "aws_instance" "bastion" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.bastion.id]
  associate_public_ip_address = true
  key_name                    = aws_key_pair.bastion.key_name
  iam_instance_profile        = aws_iam_instance_profile.bastion.name

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    aws_region   = var.aws_region
    student_pair = var.student_pair
  })

  tags = {
    Name = "${var.student_pair}_lab6_bastion"
  }
}
