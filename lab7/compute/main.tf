# Identité AWS de la future EC2. Cette trust policy autorise EC2 à utiliser le rôle,
# mais elle n'accorde, à elle seule, aucune permission S3 ou SSM.
resource "aws_iam_role" "ec2" {
  name = "student-21-8-lab7-ec2-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "sts:AssumeRole"
      Principal = {
        Service = "ec2.amazonaws.com"
      }
    }]
  })

  tags = {
    Name = "student-21-8-lab7-ec2-role"
  }
}

# Permissions de l'agent SSM : la future EC2 pourra communiquer avec Systems Manager.
# La policy existe déjà chez AWS ; on l'attache au rôle sans la recréer.
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Conteneur du rôle IAM associé à l'EC2 par iam_instance_profile ci-dessous.
resource "aws_iam_instance_profile" "ec2" {
  name = "student-21-8-lab7-ec2-profile"
  role = aws_iam_role.ec2.name
}

# Permissions du rôle : uniquement lister, lire et écrire dans shared/.
# Cette policy ne crée pas de bucket et ne modifie pas celui du collègue.
resource "aws_iam_role_policy" "s3_shared" {
  name = "student-21-8-lab7-s3-shared"
  role = aws_iam_role.ec2.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListSharedPrefix"
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = var.bucket_arn
        Condition = {
          StringLike = {
            "s3:prefix" = ["shared/", "shared/*"]
          }
        }
      },
      {
        Sid      = "ReadWriteSharedObjects"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "${var.bucket_arn}/shared/*"
      }
    ]
  })

  lifecycle {
    precondition {
      condition     = var.bucket_arn == "arn:aws:s3:::${var.bucket_name}"
      error_message = "bucket_arn doit être l'ARN du bucket indiqué par bucket_name, sans préfixe ni chemin supplémentaire."
    }
  }
}

# Aucun accès entrant : la connexion se fera par Session Manager, sans SSH.
# Les sorties permettent de joindre SSM, S3 et les dépôts de paquets.
resource "aws_security_group" "ec2" {
  name        = "student-21-8-lab7-ec2-sg"
  description = "Lab7 EC2: no inbound access, outbound allowed"
  vpc_id      = data.aws_vpc.default.id

  ingress = []

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "student-21-8-lab7-ec2-sg"
  }
}

# Machine dédiée au LAB7 : réseau existant, mais SG et identité propres à ce lab.
resource "aws_instance" "ec2" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnet.public.id
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.ec2.id]
  iam_instance_profile        = aws_iam_instance_profile.ec2.name

  # IMDSv2 obligatoire pour l'accès aux métadonnées et credentials temporaires.
  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 8
    encrypted             = true
    delete_on_termination = true
  }

  # Exécuté par root au premier démarrage, sans clé AWS ni mot de passe.
  user_data = <<-EOF
    #!/bin/bash
    set -euo pipefail
    if ! rpm -q amazon-ssm-agent >/dev/null 2>&1; then
      dnf install -y amazon-ssm-agent
    fi
    systemctl enable --now amazon-ssm-agent
    if ! command -v aws >/dev/null 2>&1; then
      dnf install -y awscli2
    fi
  EOF

  # Un changement du script recréera la machine pour le rejouer au démarrage.
  user_data_replace_on_change = true

  # Ces policies ne sont pas référencées dans les attributs de l'EC2 :
  # on attend explicitement leurs attachements avant de lancer la machine.
  depends_on = [
    aws_iam_role_policy.s3_shared,
    aws_iam_role_policy_attachment.ssm,
    data.aws_route_table.public
  ]

  tags = {
    Name = "student-21-8-lab7-ec2"
  }
}
