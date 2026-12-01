resource "aws_security_group" "bastion" {
  name        = "${var.student_pair}_lab6_bastion"
  vpc_id      = data.aws_vpc.lab.id
  description = "Allow inbound SSH (port 22) from lab student's IP range"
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