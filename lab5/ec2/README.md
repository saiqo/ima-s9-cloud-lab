# Lab 5 — Couche Compute / Auto Scaling Groups (`student_21_8`)

Ce dossier contient la partie **Compute (Student Y — Student 8)** du Lab 5, réalisée en binôme avec **Student X (Student 21)** en charge de la couche réseau et du Load Balancer (`lab5/network/`).

---

## 1. Architecture déployée

```text
Internet (0.0.0.0/0)
        │  HTTP (80) / HTTPS (443)
        ▼
┌─────────────────────────────────────────────────────────────┐
│  VPC "Lab5-6" (192.168.0.0/16)                              │
│                                                             │
│  Subnets publics (eu-west-3a : .8.0/24, eu-west-3b : .108)  │  (lab5/network)
│  SG "student_21_8_public" (80/443 depuis Internet)          │
│  Application Load Balancer : student-21-8-alb               │
│     ├── /nginx*  ──► Target Group "student-21-8-nginx"      │
│     └── /tomcat* ──► Target Group "student-21-8-tomcat"     │
│                             │                               │
│                             │  HTTP (80) — ALB uniquement   │
│                             ▼                               │
│  Subnet privé (student_21_8_Private : 192.168.21.0/24)      │  (lab5/network)
│  SG "student_21_8_internal" (80/443 depuis SG public seul)  │
│                                                             │
│   ┌──────────────────────┐    ┌──────────────────────┐      │
│   │ ASG nginx (2/2 EC2)  │    │ ASG tomcat (2/2 EC2) │      │  (lab5/ec2)
│   │ HTTP Python port 80  │    │ HTTP Python port 80  │      │
│   └──────────────────────┘    └──────────────────────┘      │
└─────────────────────────────────────────────────────────────┘
```

---

## 2. Séparation des responsabilités et des states

L'infrastructure est découpée en deux configurations racines indépendantes sur le workspace `default`, partageant le même dossier S3 (`global/s3/student_21_8/`) avec verrouillage DynamoDB :

| Couche | Dossier | State S3 | Responsabilité |
|---|---|---|---|
| Réseau & ALB | `lab5/network/` (Student 21) | `global/s3/student_21_8/network.tfstate` | VPC `Lab5-6`, 3 subnets (2 publics, 1 privé), Security Groups `public` et `internal`, module ALB et Target Groups |
| Compute / ASG | `lab5/ec2/` (Student 8) | `global/s3/student_21_8/ec2.tfstate` | Module ASG réutilisable, déploiement des 2 ASG (`nginx` et `tomcat`, taille 2/2) dans le subnet privé |

Ce découpage isole les cycles de vie des deux couches : les modifications sur les Auto Scaling Groups n'impactent pas le state réseau et les deux membres peuvent travailler en parallèle sans contention de verrou.

---

## 3. Structure des fichiers

```text
lab5/ec2/
├── providers.tf          # Provider AWS (eu-west-3) et backend S3 (ec2.tfstate)
├── variables.tf          # Paramètres globaux (région, VPC, identifiants binôme, type EC2, min/max)
├── data.tf               # Découverte dynamique de l'AMI AL2023 et des ressources réseau de Student X
├── main.tf               # Instanciation du module ASG pour nginx et tomcat via for_each
├── outputs.tf            # Exposition des noms d'ASG et IDs de Launch Templates
└── modules/
    └── asg/
        ├── versions.tf   # Contraintes de version du provider AWS
        ├── variables.tf  # Interface configurable du module (AMI, instance_type, min/max, subnets, SG, TG, user_data)
        ├── main.tf       # aws_launch_template + aws_autoscaling_group
        └── outputs.tf    # Outputs du module (asg_name, asg_arn, launch_template_id)
```

---

## 4. Choix techniques

- **Couplage faible entre states (`data.tf`)** : aucun identifiant AWS (`subnet-...`, `sg-...`, ARN) n'est codé en dur. Les ressources créées par `lab5/network/` sont résolues dynamiquement via des datasources (`aws_vpc`, `aws_subnet`, `aws_security_group`, `aws_lb_target_group`) en s'appuyant sur une convention de nommage commune (`student_21_8_*` / `student-21-8-*`).
- **Isolation réseau et sécurité** : les instances EC2 sont déployées dans le subnet privé (`vpc_zone_identifier`) sans IP publique et associées uniquement au Security Group `student_21_8_internal`, qui n'autorise le trafic HTTP/HTTPS qu'en provenance du Security Group de l'ALB (`student_21_8_public`).
- **Intégration avec l'ALB** : chaque ASG enregistre automatiquement ses instances dans le Target Group correspondant via `target_group_arns`. Le module bascule automatiquement le `health_check_type` sur `"ELB"` dès qu'au moins un Target Group est fourni (`length(var.target_group_arns) > 0 ? "ELB" : "EC2"`), garantissant le remplacement automatique d'une instance si le service HTTP cesse de répondre.
- **Launch Template & `user_data`** : le module encode le script de démarrage avec `base64encode(...)` uniquement lorsqu'un `user_data` est fourni (`var.user_data != "" ? base64encode(var.user_data) : null`), conformément à l'API AWS Launch Template, et utilise `create_before_destroy = true`.
- **Factorisation via module + `for_each`** : un seul appel `module "asg"` itère sur `toset(["nginx", "tomcat"])`, évitant toute duplication et injectant directement `${each.key}` dans le script `user_data` (serveur HTTP Python port 80 affichant le nom du service et l'ID d'instance récupéré via IMDSv2).

---

## 5. Utilisation

### Prérequis
La couche réseau (`lab5/network/`) doit être déployée en premier afin que le subnet privé, le Security Group interne et les Target Groups existent sur AWS.

### Déploiement
```bash
cd lab5/ec2
terraform init
terraform validate
terraform plan
terraform apply
```

### Vérification
Une fois les instances démarrées et en état `Healthy` dans les Target Groups `student-21-8-nginx` et `student-21-8-tomcat`, vérifier le routage et la répartition de charge via le DNS de l'ALB :
- `http://<alb_dns_name>/nginx/` → affiche `nginx` et l'ID de l'instance répondante (qui alterne au rafraîchissement).
- `http://<alb_dns_name>/tomcat/` → affiche `tomcat` et l'ID de l'instance répondante.

### Nettoyage
La destruction doit être effectuée dans l'ordre inverse du déploiement :
1. Détruire la couche compute (`lab5/ec2/`) : `terraform destroy`
2. Détruire la couche réseau (`lab5/network/`) : `terraform destroy`
