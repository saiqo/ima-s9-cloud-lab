locals {
  services          = toset(["nginx", "tomcat"])
  prefix_underscore = "student_${var.student_x}_${var.student_y}"
  prefix_dash       = "student-${var.student_x}-${var.student_y}"
}

module "asg" {
  for_each = local.services
  source   = "./modules/asg"

  name               = "${local.prefix_dash}-${each.key}"
  ami_id             = data.aws_ami.al2023.id
  instance_type      = var.instance_type
  min_size           = var.asg_min_size
  max_size           = var.asg_max_size
  subnet_ids         = [data.aws_subnet.private.id]
  security_group_ids = [data.aws_security_group.internal.id]
  target_group_arns  = [data.aws_lb_target_group.services[each.key].arn]

  user_data = <<-EOF
    #!/bin/bash
    TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
    ID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
    mkdir -p /srv/${each.key}
    echo "<h1>${each.key}</h1><p>served by $ID</p>" | tee /srv/index.html /srv/${each.key}/index.html
    cd /srv && nohup python3 -m http.server 80 >/dev/null 2>&1 &
  EOF
}
