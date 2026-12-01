# LAB 5 — Réseau et ALB (Student X : 21)

Ce guide explique la partie réseau du binôme student_21_8 : l'architecture, les fichiers,
les principaux blocs Terraform, leurs connexions, les commandes et les vérifications.

## 1. Schéma de l'architecture

    UTILISATEUR
        │ requête HTTP sur le port 80
        ▼
    INTERNET
        │
        ▼
    Internet Gateway (déjà présente dans le VPC)
        │ route publique
        ▼
    ALB public dans les deux subnets publics
    Security Group public : autorise HTTP depuis Internet
        │
        ▼
    Listener HTTP, port 80
        ├── URL commençant par /nginx
        │       ▼
        │   Target Group nginx
        │       ▼
        │   ASG nginx de Student Y
        │       └── instances EC2 dans le subnet privé
        │
        └── URL commençant par /tomcat
                ▼
            Target Group tomcat
                ▼
            ASG tomcat de Student Y
                └── instances EC2 dans le subnet privé

    Security Group internal des instances :
    autorise HTTP uniquement depuis le Security Group public de l'ALB.

Les ressources réseau sont placées dans le VPC existant Lab5-6 :

    VPC : 192.168.0.0/16
    ├── Subnet public a : 192.168.8.0/24, première AZ disponible
    ├── Subnet public b : 192.168.108.0/24, deuxième AZ disponible
    └── Subnet privé   : 192.168.21.0/24, première AZ disponible

Le navigateur contacte l'ALB. Le listener examine le chemin de l'URL et choisit un
target group. Ce groupe envoie la requête à une instance EC2 saine enregistrée par l'ASG
de Student Y.

## 2. Glossaire vulgarisé

| Terme | Signification | En termes simples |
|---|---|---|
| AWS | Amazon Web Services | Le fournisseur cloud qui héberge les ressources. |
| VPC | Virtual Private Cloud | Le grand réseau privé dans AWS. |
| Subnet | Sub-network | Une partie du VPC, située dans une zone de disponibilité. |
| CIDR | Classless Inter-Domain Routing | La notation d'une plage IP, par exemple 192.168.21.0/24. |
| AZ | Availability Zone | Une zone physique séparée dans une région AWS. |
| IGW | Internet Gateway | La passerelle reliant le VPC à Internet. |
| ALB | Application Load Balancer | Le répartiteur qui reçoit les requêtes web et les dirige. |
| SG | Security Group | Un pare-feu virtuel attaché à l'ALB ou à une instance. |
| HTTP / HTTPS | Hypertext Transfer Protocol / Secure | Protocoles web ; HTTPS chiffre la connexion. |
| Listener | — | La porte d'entrée de l'ALB ; ici, elle écoute HTTP sur le port 80. |
| Target group (TG) | Groupe de cibles | La liste logique d'instances vers lesquelles l'ALB peut envoyer le trafic. |
| Health check | Vérification de santé | Le test régulier qui vérifie si une instance répond. |
| ASG | Auto Scaling Group | Le groupe AWS qui crée et maintient le nombre d'instances demandé. |
| EC2 | Elastic Compute Cloud | Le service AWS des machines virtuelles. |
| AMI | Amazon Machine Image | Le modèle de système d'exploitation utilisé pour démarrer une EC2. |
| S3 | Simple Storage Service | Le stockage AWS où Terraform conserve son fichier d'état distant. |
| State / tfstate | Terraform state | Le fichier qui mémorise les ressources connues de Terraform et leurs IDs AWS. |
| ARN | Amazon Resource Name | L'identifiant AWS complet d'une ressource, comme un target group. |
| DNS | Domain Name System | Le nom lisible qui permet de retrouver un service sur le réseau. |
| IP | Internet Protocol address | L'adresse numérique d'une machine ou d'une interface réseau. |
| NAT | Network Address Translation | Mécanisme de sortie Internet pour un subnet privé ; ce lab n'en crée pas. |
| Data source | Source de données | Une lecture d'une ressource AWS existante ; elle ne la crée pas. |
| Resource | Ressource | Un élément que Terraform crée ou gère dans AWS. |
| Module | — | Un dossier Terraform réutilisable appelé par une autre configuration. |
| Output | — | Une valeur produite par Terraform, affichée et conservée dans le state. |

## 3. Ce que fait Student X

Cette configuration crée :

- trois subnets : deux publics et un privé ;
- une route table publique et ses associations aux deux subnets publics ;
- une route table privée sans route Internet directe ;
- deux Security Groups ;
- un ALB public, un listener HTTP, deux target groups et deux règles de chemin.

Elle lit le VPC, les zones et l'Internet Gateway qui existent déjà. Elle ne crée pas le VPC,
l'Internet Gateway, le bucket S3, la table DynamoDB, les ASG ou les instances EC2. Les ASG
et les instances sont la partie de Student Y.

Le TP ne prévoit qu'un seul subnet privé. Les instances de Y seront donc dans une seule
AZ : c'est conforme au TP, mais moins résilient qu'un déploiement sur deux subnets privés.
Le subnet privé n'a pas de route Internet ni de NAT ; le userdata de Y doit démarrer sans
télécharger de paquets.

## 4. Les fichiers

- providers.tf configure le provider AWS, la région et le backend S3.
- data.tf recherche le VPC Lab5-6, les zones disponibles et l'Internet Gateway.
- variables.tf contient les valeurs configurables et leurs valeurs par défaut.
- main.tf crée les subnets, routes, associations, SG et appelle le module ALB.
- modules/alb/ contient le code réutilisable de l'ALB et de ses règles.
- outputs.tf publie des IDs, ARN et DNS utiles, notamment pour Student Y.
- .gitignore évite de versionner le dossier .terraform et les states locaux.

Terraform charge ensemble tous les fichiers .tf du même dossier. Les séparer par thème
améliore la lecture sans changer le résultat.

## 5. Comment lire le code Terraform

On peut retenir ces mots :

- variable : valeur configurable déclarée dans variables.tf ;
- var.nom : utilisation d'une variable ;
- local.nom : utilisation d'une valeur calculée dans locals ;
- data : lecture seule d'une ressource AWS existante ;
- resource : création ou gestion d'une ressource ;
- module : appel d'un ensemble de code réutilisable ;
- output : valeur produite, que l'on peut afficher ou transmettre.

Terraform construit un graphe de dépendances. Par exemple, un subnet utilise l'ID du VPC :
Terraform comprend qu'il faut trouver le VPC avant de créer le subnet. Une référence comme
aws_subnet.private.id signifie « l'ID AWS du subnet private ».

### 5.1 Variables et calcul des CIDR

Les valeurs de variables.tf pour ce binôme sont :

```hcl
variable "student_x_number" {
  type    = number
  default = 21
}

variable "student_y_number" {
  type    = number
  default = 8
}

variable "student_pair" {
  type    = string
  default = "student_21_8"
}
```

Au début de main.tf, locals calcule les plages :

```hcl
locals {
  private_cidr = "192.168.${var.student_x_number}.0/24"
  public_cidrs = {
    a = "192.168.${var.student_y_number}.0/24"
    b = "192.168.${100 + var.student_y_number}.0/24"
  }
}
```

Les résultats sont privé 192.168.21.0/24, public a 192.168.8.0/24 et public b
192.168.108.0/24. var signifie « prendre la valeur de cette variable ». La notation
${...} insère le résultat d'une variable ou d'un calcul dans une chaîne. locals
ne crée rien dans AWS : il nomme les calculs pour les réutiliser.

### 5.2 Lire les ressources existantes : data.tf

```hcl
data "aws_vpc" "lab5" {
  filter {
    name   = "tag:Name"
    values = ["Lab5-6"]
  }
}
```

Cela signifie : « AWS, retrouve le VPC dont le tag Name vaut Lab5-6 ». La datasource
permet ensuite d'utiliser son ID. Elle ne crée pas de nouveau VPC.

Les autres datasources lisent les AZ disponibles et recherchent l'Internet Gateway
attachée au VPC :

```hcl
data "aws_internet_gateway" "lab5" {
  filter {
    name   = "attachment.vpc-id"
    values = [data.aws_vpc.lab5.id]
  }
}
```

data.aws_vpc.lab5.id signifie « l'ID du VPC que la datasource lab5 vient de trouver ».

### 5.3 Créer le subnet privé : main.tf

```hcl
resource "aws_subnet" "private" {
  vpc_id                  = data.aws_vpc.lab5.id
  cidr_block              = local.private_cidr
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = false
}
```

resource indique que Terraform crée ou gère un objet. aws_subnet est le type AWS ;
private est son nom local dans Terraform. Le bloc relie le subnet au VPC trouvé plus haut,
utilise le CIDR calculé, choisit la première AZ et ne donne pas d'IP publique automatique.

### 5.4 Créer les deux subnets publics avec for_each

```hcl
resource "aws_subnet" "public" {
  for_each   = local.public_cidrs
  cidr_block = each.value
}
```

local.public_cidrs contient deux entrées, a et b. for_each répète le bloc une fois par
entrée. each.key vaut a ou b ; each.value contient le CIDR correspondant. Le code complet
choisit une AZ différente selon la clé et nomme les subnets Public_a et Public_b.

### 5.5 Routes et associations

La route table publique contient cette règle :

```hcl
route {
  cidr_block = "0.0.0.0/0"
  gateway_id = data.aws_internet_gateway.lab5.id
}
```

0.0.0.0/0 signifie « toutes les destinations IPv4 qui ne sont pas locales au VPC ».
Le trafic passe par l'Internet Gateway existante.

L'association relie la table aux deux subnets publics :

```hcl
resource "aws_route_table_association" "public" {
  for_each       = aws_subnet.public
  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}
```

La route table privée est distincte et ne contient pas de route vers Internet. Une route
table choisit où le trafic est envoyé ; elle ne décide pas à elle seule si le trafic est
autorisé.

depends_on sur le module ALB demande à Terraform d'attendre que les routes publiques
soient associées avant de créer l'ALB.

### 5.6 Security Groups : autoriser le trafic

La règle entrante du SG public autorise HTTP port 80 depuis Internet :

```hcl
ingress {
  from_port   = 80
  to_port     = 80
  protocol    = "tcp"
  cidr_blocks = ["0.0.0.0/0"]
}
```

ingress signifie trafic entrant. 0.0.0.0/0 signifie toute adresse IPv4. Le SG interne
autorise le même port, mais seulement depuis le SG de l'ALB :

```hcl
ingress {
  from_port       = 80
  to_port         = 80
  protocol        = "tcp"
  security_groups = [aws_security_group.public.id]
}
```

Ainsi, Internet peut contacter l'ALB, puis l'ALB peut contacter les EC2. Internet ne
peut pas contacter directement les EC2 avec cette règle. Les blocs egress autorisent les
sorties ; ils ne créent pas de route réseau. Aucun port 443 ni listener HTTPS n'est prévu.

### 5.7 Appeler le module ALB : main.tf

```hcl
module "alb" {
  source             = "./modules/alb"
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

  depends_on = [aws_route_table_association.public]
}
```

source indique le dossier du module réutilisable. Les autres valeurs sont ses entrées :
nom, VPC, IDs des subnets publics, SG public et définition des target groups. Elles
correspondent aux variables dans modules/alb/variables.tf et sont utilisées dans le
module sous la forme var.nom.

La liste subnet_ids récupère les IDs des deux subnets publics. sort rend l'ordre
déterministe. depends_on ajoute une dépendance explicite : l'ALB attend l'association
des routes publiques.

### 5.8 Ce que le module crée

L'ALB est créé par aws_lb :

```hcl
resource "aws_lb" "this" {
  name               = var.name
  internal           = false
  load_balancer_type = "application"
  security_groups    = var.security_group_ids
  subnets            = var.subnet_ids
}
```

internal = false signifie que l'ALB est tourné vers Internet. Il reçoit les subnets et
le SG transmis par main.tf.

Le module répète ensuite ce bloc pour chaque target group :

```hcl
resource "aws_lb_target_group" "this" {
  for_each    = var.target_groups
  name        = each.value.name
  vpc_id      = var.vpc_id
  target_type = "instance"
  protocol    = "HTTP"
  port        = 80
}
```

Un target group est une liste logique de cibles EC2 ; il ne crée pas les instances. Le
health check teste la page / sur le port 80. Le userdata de Y lance un serveur HTTP
Python pour servir la page. Les noms nginx et tomcat sont des noms logiques ; ce script
n'installe pas les logiciels Nginx et Tomcat.

### 5.9 Listener, path_pattern et priorités

Le listener est la porte d'entrée de l'ALB. Ici, il écoute en HTTP port 80 :

```hcl
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"
}
```

Le listener examine les règles. path_pattern filtre le chemin de l'URL, pas un chemin
de fichier sur l'instance :

    /nginx/page  → /nginx*  → target group nginx
    /tomcat/     → /tomcat* → target group tomcat
    /inconnu     → aucune règle → réponse 404 par défaut

L'astérisque accepte la suite du chemin. La règle envoie ensuite la requête au target
group dont la clé est identique (nginx ou tomcat).

La priorité indique l'ordre des règles : le plus petit numéro est testé en premier.
C'est comme une liste de conditions ; la première qui correspond est appliquée.

    100 : teste /nginx*
    110 : teste /tomcat*
    défaut : si aucune règle ne correspond, renvoie 404

Ici les chemins diffèrent, donc cet ordre ne change pas le résultat. Les numéros doivent
être uniques. La priorité ne choisit pas le nombre d'instances. L'ordre devient important
si les règles se chevauchent : une règle précise /nginx/admin* devrait avoir un numéro
plus petit, par exemple 90, que la règle générale /nginx* en 100.

Une règle peut correspondre sans qu'aucune instance soit saine : dans ce cas, l'ALB
renvoie généralement 503. Student Y doit associer ses ASG aux ARN des bons target groups.

+La règle de routage complète relie le listener, la condition URL et le target group :

```hcl
resource "aws_lb_listener_rule" "path" {
  for_each     = var.target_groups
  listener_arn = aws_lb_listener.http.arn
  priority     = each.value.priority

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[each.key].arn
  }

  condition {
    path_pattern {
      values = [each.value.path_pattern]
    }
  }
}
```

for_each crée une règle par application. listener_arn la relie au listener HTTP.
La condition vérifie le chemin ; l'action forward transmet la requête au target group
de même clé. La priorité indique quand cette règle sera testée.

### User data de Student Y : d'où viennent les pages nginx et tomcat ?

Le script fourni au binôme peut ressembler à ceci dans le Launch Template :

```hcl
user_data = <<-EOF
  #!/bin/bash
  TOKEN=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
  ID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" http://169.254.169.254/latest/meta-data/instance-id)
  mkdir -p /srv/${each.key}
  echo "<h1>${each.key}</h1><p>served by $ID</p>" | tee /srv/index.html /srv/${each.key}/index.html
  cd /srv && nohup python3 -m http.server 80 >/dev/null 2>&1 &
EOF
```

Terraform remplace each.key par nginx ou tomcat selon l'ASG. TOKEN et ID sont ensuite
des variables du script bash. Le script demande à AWS l'ID de l'instance par le service
de métadonnées IMDSv2, crée un dossier, écrit une page avec le nom logique et l'ID de
l'EC2, puis lance un serveur HTTP Python sur le port 80. Cela permet au health check de
tester / et aux URLs /nginx/ et /tomcat/ d'afficher des pages différentes.

Ce script ne télécharge ni n'installe les logiciels Nginx ou Tomcat. Ces noms désignent
les deux applications/routes logiques du TP.

### 5.10 Outputs : transmettre les informations à Student Y

Un output publie une valeur produite ; il ne crée pas de ressource :

```hcl
output "private_subnet_id" {
  value = aws_subnet.private.id
}

output "internal_security_group_id" {
  value = aws_security_group.internal.id
}

output "target_group_arns" {
  value = module.alb.target_group_arns
}
```

Student Y a besoin du subnet privé, du SG interne et des ARN des target groups pour
placer ses EC2 et relier ses ASG aux bonnes destinations. alb_dns_name fournit le DNS
de l'ALB pour tester les routes.

## 6. Backend S3 et state Terraform

Cette configuration utilise le bucket S3 terraform-state-w9e85 et la clé :

    global/s3/student_21_8/network.tfstate

Le state est le carnet de suivi de Terraform : il mémorise les ressources gérées et
leurs IDs AWS. Student Y utilise une clé différente pour son state EC2. Le workspace
demandé est default, donc l'objet utilise directement la clé ci-dessus.

DynamoDB verrouille le state pendant une opération afin d'éviter deux modifications
simultanées. encrypt = true chiffre l'objet dans S3. Le bucket et la table
terraform-up-and-running-locks doivent déjà exister : le backend ne les crée pas.
Si terraform init propose une migration, accepter seulement si le state local appartient
bien à ce dossier, jamais celui de LAB3.5 ou LAB4. L'avertissement de dépréciation de
dynamodb_table n'est pas la même chose qu'une erreur d'authentification.

## 7. Outputs utiles

Après un terraform apply réussi, les outputs sont consultables avec terraform output :

- private_subnet_id : subnet privé où Y place les instances ;
- internal_security_group_id : SG à associer aux instances ;
- target_group_arns : ARN des groupes nginx et tomcat ;
- target_group_names : leurs noms AWS ;
- alb_dns_name : DNS public de l'ALB ;
- public_subnet_ids et public_security_group_id : autres informations réseau.

Student Y peut les lire avec terraform_remote_state, en utilisant le même bucket et
la clé global/s3/student_21_8/network.tfstate. Les outputs ne sont disponibles dans
le state qu'après un apply réussi.

## 8. Commandes à exécuter

Exécuter depuis lab5/network. Les credentials doivent être chargés dans le même terminal
que Terraform. Le fichier .env indiqué est un chemin local à cette machine ; s'il n'existe
pas chez toi, charge tes credentials AWS par ta méthode habituelle.

```bash
cd /home/micka/cloud/ima-s9-cloud-lab/lab5/network

set -a
source ../../../SOLUTIONS-CLOUDS/LAB3.5/.env
set +a

# Vérifier le compte AWS sans afficher les credentials.
aws sts get-caller-identity

# Initialiser le backend et les modules.
terraform init

# Vérifier le workspace demandé.
terraform workspace show

# Vérifier le format, la configuration, puis prévisualiser.
terraform fmt -check -recursive
terraform validate
terraform plan
```

Le workspace attendu est default. Si nécessaire, sélectionner default :

```bash
terraform workspace select default
```

Dans le plan, vérifier le VPC, le CIDR, les deux AZ publiques et toutes les créations.
Ne continue pas si Terraform prévoit des suppressions inattendues.

Pour créer les ressources après vérification :

```bash
terraform apply
```

Terraform réaffiche le plan et demande confirmation. Saisir yes seulement si le plan
est celui attendu. Aucun apply n'est lancé par la documentation.

Afficher les informations produites :

```bash
terraform output
terraform output -raw alb_dns_name
terraform output private_subnet_id
terraform output internal_security_group_id
terraform output target_group_arns
```

## 9. Tester l'ALB et comprendre les réponses

Quand Student Y a déployé les instances et que les target groups indiquent Healthy :

```bash
ALB_DNS=$(terraform output -raw alb_dns_name)
curl -i "http://$ALB_DNS/nginx/"
curl -i "http://$ALB_DNS/tomcat/"
```

- Une réponse de l'application signifie que le chemin a été routé vers une EC2 saine.
- 503 signifie souvent que le chemin correspond, mais qu'aucune cible saine n'est prête.
- 404 signifie que le chemin ne correspond à aucune règle du listener.
- Le DNS de l'ALB est généré par AWS. Un nom personnalisé nécessite un domaine et une
  configuration DNS ; HTTPS nécessite aussi un certificat et un listener HTTPS.

## 10. Ordre de déploiement et nettoyage

1. Student X applique le réseau et l'ALB.
2. Student Y lit les outputs et applique ses ASG.
3. Vérifier les cibles Healthy dans les deux target groups et tester les URL.
4. Pour nettoyer, Student Y détruit d'abord ses ASG ; Student X détruit ensuite le
   réseau et l'ALB.

Avant de détruire, vérifier le workspace et le plan :

```bash
terraform workspace show
terraform plan -destroy
terraform destroy
```

La destruction du réseau ne supprime pas le bucket S3 ni la table DynamoDB du backend.
