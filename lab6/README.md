# LAB 6 — Réseau privé, RDS PostgreSQL et bastion

Ce guide explique le LAB6 du binôme **student_21_8** : Student A = **21 (toi)**,
Student B = **8**. Il décrit l'architecture, les raisons des choix, le code Terraform,
les liens entre les ressources et les commandes utiles.

L'idée du TP : **créer une base de données privée et y accéder depuis une machine
autorisée, sans exposer la base directement sur Internet**.

C'est une extension des notions du [LAB5](../lab5/network/README.md), mais pas la même
application : ici, pas d'ALB, pas de règle `/nginx` ou `/tomcat`, pas d'ASG.
On apprend surtout à séparer les accès réseau, les permissions AWS et les identifiants
de la base.

## Sommaire

1. [Ce qui existe et ce qu'il reste à faire](#1-ce-qui-existe-et-ce-quil-reste-à-faire)
2. [Schéma et parcours d'une connexion](#2-schéma-et-parcours-dune-connexion)
3. [Glossaire : acronymes et vocabulaire](#3-glossaire--acronymes-et-vocabulaire)
4. [Pourquoi cette architecture ?](#4-pourquoi-cette-architecture-)
5. [Qui fait quoi et quels fichiers lire ?](#5-qui-fait-quoi-et-quels-fichiers-lire-)
6. [Lire Terraform sans se perdre](#6-lire-terraform-sans-se-perdre)
7. [Comprendre le réseau dans le code](#7-comprendre-le-réseau-dans-le-code)
8. [Comprendre les Security Groups](#8-comprendre-les-security-groups)
9. [Comprendre RDS et son mot de passe](#9-comprendre-rds-et-son-mot-de-passe)
10. [Comprendre Parameter Store et IAM](#10-comprendre-parameter-store-et-iam)
11. [Backend S3, state, workspaces et outputs](#11-backend-s3-state-workspaces-et-outputs)
12. [Commandes et relais entre étudiants](#12-commandes-et-relais-entre-étudiants)
13. [Se connecter et tester PostgreSQL](#13-se-connecter-et-tester-postgresql)
14. [Vérifier et dépanner](#14-vérifier-et-dépanner)
15. [Nettoyage coordonné](#15-nettoyage-coordonné)
16. [Liens utiles](#16-liens-utiles)

## 1. Ce qui existe et ce qu'il reste à faire

État connu d'après les sorties Terraform partagées pendant le TP, et non une vérification
AWS en temps réel :

| Élément | Situation connue |
|---|---|
| VPC et Internet Gateway | Déjà présents ; réutilisés, pas créés par ce lab. |
| Deux subnets privés et un subnet public | Créés par Student A. |
| Tables de routage et associations | Créées par Student A. |
| Security Group RDS et DB Subnet Group | Créés par Student A. |
| Instance RDS PostgreSQL et mot de passe | Créés d'après le déploiement communiqué. |
| Cinq paramètres SSM | Configuration appliquée d'après le retour du TP ; leur présence se vérifie avec la commande de la section 14. |
| SG Bastion | ID transmis par Student B : `sg-0f4746a5df9cef6b8`. |
| Autorisation Bastion → RDS | Ajoutée au code, mais l'application de cette dernière règle n'a pas encore été confirmée. |
| EC2 Bastion, rôle IAM, script de connexion | À finaliser/vérifier avec Student B. Dans le code local inspecté, seul le SG est déclaré comme ressource côté bastion. |

Le [code local du bastion](./bastion/main.tf) ne déclare pas encore d'instance EC2 ni
de rôle IAM. Sa [datasource AMI](./bastion/data.tf) cherche Amazon Linux 2023 ; la lecture
du subnet public est encore commentée. Les explications concernant la future EC2 et
son script sont donc un objectif et des exemples, pas des ressources déjà implémentées.

### Identifiants connus

Ces valeurs sont utiles pour communiquer ; elles peuvent changer après une destruction
et recréation. Les outputs et les datasources sont la référence pour retrouver les valeurs.

| Ressource | Valeur |
|---|---|
| Région | `eu-west-3` (Paris) |
| VPC | `Lab5-6` — `vpc-01542b251b56a19d2` — `192.168.0.0/16` |
| Subnet public | `subnet-047951d283d70978c` — `192.168.8.0/24` |
| Subnet privé a | `subnet-00e1f7271c8fd2b05` — `192.168.21.0/24` |
| Subnet privé b | `subnet-002b42f02b8767bd1` — `192.168.121.0/24` |
| SG RDS | `sg-06e356942c4c9fa14` |
| SG Bastion fourni par B | `sg-0f4746a5df9cef6b8` |
| DB Subnet Group | `student-21-8-lab6-db-subnets` |
| Identifiant AWS de RDS | `student-21-8-lab6-db` |
| Adresse de RDS | `student-21-8-lab6-db.c7ssywii2rpq.eu-west-3.rds.amazonaws.com` |
| Port / base / utilisateur | `5432` / `labdb` / `labadmin` |
| Préfixe Parameter Store | `/lab6/db/student_21_8` |

Ne pas mettre de mot de passe dans ce tableau, un message de binôme ou Git.

## 2. Schéma et parcours d'une connexion

### 2.1 Vue réseau

```text
Ton ordinateur
   │ SSH, TCP 22, depuis ton IP publique autorisée
   ▼
Internet
   │
   ▼
Internet Gateway existante
   │ route du subnet public
   ▼
VPC Lab5-6 : 192.168.0.0/16
│
├── Subnet public a : 192.168.8.0/24
│   └── Futur bastion EC2 — Student B
│       ├── SG Bastion : entrée SSH depuis une IP /32
│       ├── Client PostgreSQL : commande psql
│       └── Instance profile → rôle IAM → droits de lecture SSM
│              │
│              │ PostgreSQL, TCP 5432
│              │ trajet privé dans le VPC, pas via Internet
│              ▼
├── Subnet privé a : 192.168.21.0/24
├── Subnet privé b : 192.168.121.0/24
│   └── DB Subnet Group : liste ces deux subnets
│       └── Une instance RDS PostgreSQL — Student A
│           ├── AWS choisit un subnet pour cette instance simple AZ
│           ├── SG RDS : 5432 depuis le SG Bastion uniquement
│           └── Base labdb, utilisateur labadmin, stockage chiffré
│
└── Pas de NAT, pas d'ALB, pas d'ASG créés par cette stack
```

Deux subnets dans le DB Subnet Group ne signifient pas que RDS s'exécute simultanément
dans les deux : le code choisit `multi_az = false`.

### 2.2 Les services AWS ne sont pas tous « dans le VPC »

```text
Bastion EC2
   │ HTTPS 443 + identité du rôle IAM
   ▼
API AWS Systems Manager / Parameter Store
   ├── host, port, dbname, username
   └── password : SecureString, chiffré avec AWS KMS

Terraform sur ton ordinateur
   ├── API AWS → crée/modifie le réseau, RDS et SSM
   └── Backend S3 → enregistre son state
         └── DynamoDB → verrouillage du state pendant une opération
```

Parameter Store et S3 sont des services régionaux AWS, pas des machines à installer
dans nos subnets. Le bastion pourra joindre l'API SSM par HTTPS via sa sortie Internet.
Des endpoints privés seraient une autre architecture, mais ils ne sont pas créés ici.

### 2.3 Ce qui se passe quand tu te connectes

1. Tu ouvres une session SSH sur le bastion, pas sur RDS.
2. Sur le bastion, le script demande les paramètres à l'API SSM.
3. AWS vérifie les permissions du rôle IAM de l'EC2.
4. Le client `psql` contacte le DNS de RDS sur le port `5432`.
5. Le réseau fournit le chemin ; les SG vérifient que le trafic est autorisé.
6. PostgreSQL vérifie l'utilisateur et son mot de passe.
7. Si tout est correct, tu peux écrire et lire des données avec SQL.

**Trois contrôles différents :** le SG autorise une connexion réseau, IAM autorise une
action sur AWS, PostgreSQL autorise une session dans la base. Aucun ne remplace les deux autres.

## 3. Glossaire : acronymes et vocabulaire

| Terme | Signification | Explication simple |
|---|---|---|
| AWS | Amazon Web Services | Le fournisseur cloud. |
| VPC | Virtual Private Cloud | Le grand réseau isolé dans lequel on place nos ressources. |
| Subnet | Sous-réseau | Une portion d'un VPC, dans une seule AZ. |
| CIDR | Classless Inter-Domain Routing | La notation d'une plage IP, comme `192.168.21.0/24`. |
| AZ | Availability Zone | Une zone physique distincte d'une région AWS. |
| IGW | Internet Gateway | La passerelle entre le VPC et Internet. |
| Route table | Table de routage | Le panneau qui indique par où envoyer les paquets réseau. |
| SG | Security Group | Un pare-feu virtuel attaché à une interface/ressource AWS. |
| Ingress / egress | Entrée / sortie | Le sens du trafic, vu depuis la ressource protégée. |
| TCP | Transmission Control Protocol | Le transport utilisé ici par SSH et PostgreSQL. |
| SSH | Secure Shell | L'accès à un terminal distant chiffré. |
| Bastion | Machine de rebond | Une EC2 qui sert de point d'entrée contrôlé vers le réseau privé. |
| EC2 | Elastic Compute Cloud | Le service AWS des machines virtuelles. |
| AMI | Amazon Machine Image | Le modèle de système utilisé pour lancer une EC2. |
| RDS | Relational Database Service | Le service AWS de bases de données relationnelles gérées. |
| DB | Database | Base de données. |
| DB Subnet Group | Groupe de subnets RDS | La liste des subnets dans lesquels AWS peut placer RDS. |
| PostgreSQL | Moteur de base de données | Le logiciel qui stocke les tables et exécute les requêtes. |
| SQL | Structured Query Language | Le langage pour créer des tables et lire/modifier leurs données. |
| psql | Client PostgreSQL | Le programme utilisé dans le terminal pour parler à PostgreSQL. |
| SSM | Préfixe API d'AWS Systems Manager | Le service qui inclut notamment Parameter Store et Session Manager. |
| Parameter Store | Stockage de paramètres | Un annuaire de valeurs nommées pour la configuration. |
| SecureString | Type de paramètre SSM | Une valeur chiffrée avec une clé KMS. |
| KMS | Key Management Service | Le service AWS qui gère les clés de chiffrement. |
| IAM | Identity and Access Management | Les identités et permissions pour appeler les services AWS. |
| Policy / rôle / instance profile | Objets IAM | Règles d'accès / identité assumable / association du rôle à l'EC2. |
| ARN | Amazon Resource Name | L'identifiant AWS complet d'une ressource. |
| DNS | Domain Name System | Le système qui traduit un nom de service en adresse IP. |
| S3 | Simple Storage Service | Le stockage objet utilisé pour les states Terraform. |
| State / tfstate | État Terraform | Le carnet des ressources que Terraform gère. |
| Backend | Emplacement du state | Ici, S3 plutôt qu'un fichier local. |
| Provider | Connecteur Terraform | Le plugin qui permet à Terraform de piloter un service. |
| Data source | Source de données | Un bloc Terraform qui lit une ressource existante. |
| Output | Valeur de sortie | Une information calculée et conservée dans le state. |
| NACL | Network Access Control List | Un autre filtre, au niveau du subnet ; non modifié ici. |
| NAT | Network Address Translation | Un mécanisme possible de sortie pour des réseaux privés ; absent ici. |
| ALB / TG / ASG | Application Load Balancer / Target Group / Auto Scaling Group | Les éléments du LAB5, pas utilisés pour ce parcours RDS. |

## 4. Pourquoi cette architecture ?

### Pourquoi une base privée et un bastion public ?

Le bastion est comme l'accueil d'un bâtiment. Tu entres par une porte contrôlée (SSH),
puis tu accèdes à la salle des archives (RDS) par le réseau interne.
Tu ne mets pas la salle des archives directement dans la rue.

Le subnet public permet au bastion d'avoir un accès Internet avec une IP publique et
une route IGW. Cela ne signifie pas que tous ses ports sont accessibles : son SG reste
indispensable. Une route seule ou une IP publique seule ne suffit pas.

RDS n'a pas d'IP publique dans cette configuration. Il n'est pas nécessaire de lui donner
une sortie Internet/NAT pour recevoir une connexion du bastion dans le même VPC.

### Pourquoi deux subnets privés, mais un seul public ?

Le DB Subnet Group RDS doit couvrir au moins deux AZ dans cette région. Cela prépare
des emplacements utilisables par RDS, sans créer deux bases. La configuration simple AZ
réduit le périmètre du TP ; elle ne fournit pas de bascule haute disponibilité automatique.
Voir les [conditions du DB Subnet Group chez AWS](https://docs.aws.amazon.com/AmazonRDS/latest/APIReference/API_CreateDBSubnetGroup.html).

Un seul subnet public suffit pour notre unique bastion. C'est différent du LAB5 :
l'ALB y demandait plusieurs subnets publics dans des AZ distinctes.

### Pourquoi les CIDR ont-ils changé depuis le LAB5 ?

Le réseau du binôme avait été détruit. On a conservé le VPC commun et recréé uniquement
nos subnets : public `.8`, privés `.21` et `.121`.
On ne détruit ni ne récupère les subnets d'autres binômes.
Les CIDR doivent être contenus dans le VPC et ne pas se chevaucher avec ses autres subnets.

Exemple : `192.168.21.0/24` représente 256 adresses ; AWS en réserve cinq pour un subnet
IPv4 standard. Le `/32` d'une règle SSH désigne au contraire une seule adresse IP.

### Ce que « multi-tiers » veut dire ici

On sépare l'accès/administration (bastion) et les données (RDS).
Ce lab ne déploie pas à lui seul un site web complet avec frontend, backend et base.
Le bastion n'est pas un load balancer et ne remplace pas un serveur applicatif de production.

## 5. Qui fait quoi et quels fichiers lire ?

### Répartition des responsabilités

| Student A — toi | Student B — collègue |
|---|---|
| Subnets et tables de routage | SG Bastion |
| SG RDS et règle depuis le bastion | IAM et instance profile |
| DB Subnet Group et RDS | EC2 Bastion et client PostgreSQL |
| Mot de passe et paramètres SSM | Script de lecture SSM et connexion |
| State `network_rds.tfstate` | State `bastion.tfstate` |

Deux states n'empêchent pas les dépendances : B a besoin de notre subnet et nous avons
besoin de son SG. Chaque ressource reste gérée par un seul state ; une datasource ne
transfère pas sa propriété à l'autre étudiant.

### Arborescence et liens

```text
lab6/
├── README.md
├── network_rds/             Student A : réseau + RDS + SSM
│   ├── providers.tf        Providers AWS/random et backend S3
│   ├── variables.tf        Région, binôme, numéros, version PG, SG Bastion
│   ├── data.tf             Lecture VPC, AZ, IGW et SG Bastion
│   ├── main.tf             Ressources et valeurs locales
│   ├── outputs.tf          IDs, DNS, port et préfixe SSM
│   └── .terraform.lock.hcl Versions et sommes de contrôle des providers
└── bastion/                 Student B
    ├── providers.tf        Provider et backend S3 distinct
    ├── variables.tf        Paramètres de l'EC2 et de SSH
    ├── data.tf             VPC et AMI ; subnet à compléter
    ├── main.tf             SG présent ; IAM et EC2 à compléter
    ├── outputs.tf          ID du SG présent
    └── terraform.tfvars.example
```

Côté A : [providers](./network_rds/providers.tf), [variables](./network_rds/variables.tf),
[datasources](./network_rds/data.tf), [ressources](./network_rds/main.tf),
[outputs](./network_rds/outputs.tf), [verrou des providers](./network_rds/.terraform.lock.hcl).

Côté B : [providers](./bastion/providers.tf), [variables](./bastion/variables.tf),
[datasources](./bastion/data.tf), [ressources](./bastion/main.tf),
[outputs](./bastion/outputs.tf), [exemple de variables](./bastion/terraform.tfvars.example).

Terraform lit tous les fichiers `.tf` du dossier courant comme une seule configuration.
Il n'exécute pas les fichiers par ordre alphabétique et ne descend pas automatiquement
dans le dossier du collègue. Il n'y a pas de module enfant déclaré dans ce LAB6 :
les deux dossiers sont deux configurations racine indépendantes.

## 6. Lire Terraform sans se perdre

### Les mots essentiels

| Écriture | Sens | Exemple |
|---|---|---|
| `variable "nom"` | Déclarer une entrée configurable | `bastion_sg_id` |
| `var.nom` | Utiliser cette entrée | `var.aws_region` |
| `locals { ... }` | Nommer des calculs internes | `local.ssm_prefix` |
| `data "type" "nom"` | Lire un objet existant | `data.aws_vpc.lab6.id` |
| `resource "type" "nom"` | Créer/gérer un objet | `aws_db_instance.rds` |
| `objet.attribut` | Récupérer une propriété | `aws_db_instance.rds.address` |
| `output "nom"` | Exposer une valeur | `rds_address` |
| `for_each` | Répéter pour chaque entrée | Deux subnets ou quatre paramètres |
| `${...}` | Insérer une valeur dans une chaîne | Nom contenant le binôme |

Dans `aws_security_group.rds.id` : `aws_security_group` est le type,
`rds` est le nom local Terraform et `id` est l'identifiant attribué par AWS.
Le nom local `rds` n'est pas forcément le nom affiché dans la console AWS.

### Variables et tfvars

Extrait de [variables.tf](./network_rds/variables.tf) :

```hcl
variable "bastion_sg_id" {
  description = "ID du Security Group Bastion fourni par Student B."
  type        = string
  default     = "sg-0f4746a5df9cef6b8"
}
```

`default` fournit une valeur si aucune autre n'est passée.
Un fichier `terraform.tfvars` sert à choisir des valeurs sans modifier la déclaration :

```hcl
# Exemple de valeurs, pas un fichier créé par ce guide.
bastion_sg_id = "sg-0f4746a5df9cef6b8"
```

Terraform charge automatiquement `terraform.tfvars` et les fichiers `*.auto.tfvars`.
Un nom comme `fr.tfvars` nécessite `-var-file="fr.tfvars"`.
Le fichier [terraform.tfvars.example du bastion](./bastion/terraform.tfvars.example)
n'est pas chargé automatiquement ; sa clé `allowed_ssh_cidrs` est à corriger en
`allowed_ssh_cidr` pour correspondre à la variable réellement déclarée.
Ce guide ne modifie pas les fichiers de Student B.

Un fichier `.env` contient des variables du terminal, pas des variables Terraform
automatiquement chargées. Les credentials AWS vont dans l'environnement/profil AWS,
pas dans le code ni dans un tfvars versionné.

### Les références remplacent l'ordre des fichiers

```text
data.aws_vpc.lab6.id
   ├── subnets → DB Subnet Group ────────────────────┐
   └── SG RDS ← data SG Bastion                     │
            └──────────────────────────────────────┤
random_password.rds_master.result ──────────────────┤
                                                   ▼
                                            instance RDS
                                                   │
                                                   ▼
                                         paramètres SSM / outputs
```

Exemple : `db_subnet_group_name = aws_db_subnet_group.rds.name` dit à Terraform
d'utiliser ce groupe et d'attendre sa création. Pas besoin de copier son nom ni de mettre
la ressource plus haut dans le fichier pour que cela fonctionne.

## 7. Comprendre le réseau dans le code

Les extraits suivants viennent de [main.tf](./network_rds/main.tf)
et de [data.tf](./network_rds/data.tf) ; certains blocs sont raccourcis pour la lecture.

### Lire le VPC plutôt que le recréer

```hcl
data "aws_vpc" "lab6" {
  filter {
    name   = "tag:Name"
    values = [var.vpc_name]
  }
}
```

Cela demande à AWS : « trouve le VPC nommé Lab5-6 ». L'objet doit exister et la recherche
doit donner un résultat unique. Le bloc ne crée pas de VPC.

L'IGW est recherchée avec `attachment.vpc-id = data.aws_vpc.lab6.id` :
on récupère celle de ce VPC, pas celle d'un autre réseau.

### Calculer les CIDR

```hcl
locals {
  private_cidrs = {
    a = "192.168.${var.student_x_number}.0/24"
    b = "192.168.${100 + var.student_x_number}.0/24"
  }
  public_cidr = "192.168.${var.student_y_number}.0/24"
  ssm_prefix  = "/lab6/db/${var.student_pair}"
}
```

Avec A = 21 et B = 8, les résultats sont `.21`, `.121`, `.8`,
et `/lab6/db/student_21_8`. `locals` ne crée aucune ressource AWS.

### Répéter pour deux subnets privés

```hcl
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
```

`for_each` lit les deux entrées de la map :

| Tour | `each.key` | `each.value` | AZ choisie |
|---|---|---|---|
| Premier | `a` | `192.168.21.0/24` | Première AZ disponible |
| Second | `b` | `192.168.121.0/24` | Deuxième AZ disponible |

`condition ? valeur_si_vrai : valeur_si_faux` est une condition courte.
`names[0]` désigne la première entrée de la liste des AZ, `names[1]` la deuxième.
Les suffixes a/b sont des clés du code ; c'est l'attribut AWS qui confirme l'AZ réellement choisie.

`map_public_ip_on_launch = false` désactive l'attribution automatique d'IP publiques
aux EC2 lancées dans ces subnets. Ce n'est pas cette option seule qui rend le subnet privé.

### Routes : par où passent les paquets ?

La table publique contient :

```hcl
route {
  cidr_block = "0.0.0.0/0"
  gateway_id = data.aws_internet_gateway.lab6.id
}
```

`0.0.0.0/0` désigne toutes les adresses IPv4. C'est la route par défaut :
les routes plus précises, notamment la route locale du VPC, sont prioritaires.
Bastion → RDS utilise donc le routage local du VPC, pas l'IGW.

La table privée n'a pas de route vers l'IGW. La route locale du VPC existe quand même :
« privé » ne veut pas dire « incapable de parler aux autres subnets ».

L'association indique à quel subnet une table s'applique :

```hcl
resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private.id
}
```

Créer une table sans l'associer ne remplace pas automatiquement la table des subnets.

### Route table ou Security Group : quelle différence ?

| Question | Route table | Security Group |
|---|---|---|
| Son rôle | « Par quel chemin envoyer le paquet ? » | « A-t-il le droit de passer ? » |
| Attachée à quoi ici ? | Aux subnets, via une association | À RDS ou au bastion |
| Exemple | Internet → IGW ; VPC → route locale | PostgreSQL 5432 depuis le SG Bastion |
| Ce qu'elle ne fait pas | Elle n'ouvre pas le port 5432 | Il ne crée ni route ni accès Internet |

Analogie : la route est la route routière, le SG est le contrôle d'accès à l'arrivée.

## 8. Comprendre les Security Groups

### Le SG du bastion : qui peut ouvrir une session SSH ?

Le [code de Student B](./bastion/main.tf) contient cette règle :

```hcl
ingress {
  description = "SSH from allowed CIDR"
  from_port   = 22
  to_port     = 22
  protocol    = "tcp"
  cidr_blocks = [var.allowed_ssh_cidr]
}
```

La variable doit contenir l'IP publique du poste autorisé, par exemple
`203.0.113.10/32` (adresse d'illustration à remplacer par la vraie).
Le `/32` limite l'entrée à une seule adresse. Ce SG ne protège pas RDS : il protège
le bastion. Le port 5432 est ouvert sur l'autre SG, celui de RDS.

### Lire le SG créé par ton collègue

Dans [data.tf](./network_rds/data.tf) :

```hcl
data "aws_security_group" "bastion" {
  id = var.bastion_sg_id
}
```

On récupère un objet existant par son ID. Student B continue de le gérer :
ce bloc ne recrée pas le SG et ne le déplace pas dans notre state.

### Autoriser uniquement PostgreSQL depuis ce SG

Dans [main.tf](./network_rds/main.tf), à l'intérieur du SG RDS :

```hcl
ingress {
  description     = "PostgreSQL from the bastion only"
  from_port       = 5432
  to_port         = 5432
  protocol        = "tcp"
  security_groups = [data.aws_security_group.bastion.id]
}
```

Cela signifie : « accepte une connexion TCP sur le port 5432 depuis une interface réseau
portant ce SG ». C'est une référence au SG, pas une copie de ses règles.
N'importe quelle EC2 à laquelle ce SG est attaché peut bénéficier de cette autorisation ;
le SG ne désigne pas magiquement une machine unique.

`from_port` et `to_port` indiquent le début et la fin d'une plage de ports autorisés,
pas la machine source et la destination. Ici, ils valent tous deux 5432 : un seul port.

Cela n'autorise ni le port SSH 22 sur RDS, ni une connexion directe depuis ton ordinateur.
Le SG ne remplace pas l'authentification PostgreSQL.

### Vérifier qu'on ne relie pas le mauvais VPC

Le bloc comporte cette précondition :

```hcl
lifecycle {
  precondition {
    condition     = data.aws_security_group.bastion.vpc_id == data.aws_vpc.lab6.id
    error_message = "Le Security Group du bastion doit appartenir au VPC Lab5-6."
  }
}
```

Terraform lit le VPC du SG et le compare au nôtre. Si les IDs diffèrent, il arrête
l'opération avec le message prévu. Cette vérification se fait lors de l'évaluation
avec accès AWS ; `terraform validate` seul ne prouve pas que le SG existe.

### Et les sorties ?

```hcl
egress {
  from_port   = 0
  to_port     = 0
  protocol    = "-1"
  cidr_blocks = ["0.0.0.0/0"]
}
```

`protocol = "-1"` signifie tous les protocoles ; dans ce contexte les zéros ne limitent
pas la règle au port 0. Le SG autorise les sorties, mais il ne fournit pas de route Internet.

Les SG sont **stateful** : les réponses à une connexion autorisée sont admises
automatiquement. Il ne faut pas ouvrir une nouvelle entrée sur le bastion juste pour
recevoir les réponses de PostgreSQL.

## 9. Comprendre RDS et son mot de passe

### Le DB Subnet Group n'est pas un Security Group

Extrait de [main.tf](./network_rds/main.tf) :

```hcl
resource "aws_db_subnet_group" "rds" {
  name       = "student-21-8-lab6-db-subnets"
  subnet_ids = [for subnet in aws_subnet.private : subnet.id]
}
```

La boucle récupère les IDs des deux subnets privés pour fabriquer une liste.
Ce groupe dit **où placer la base**, pas **qui peut s'y connecter**.
Le SG règle les accès ; le DB Subnet Group règle les emplacements possibles.

### Le mot de passe aléatoire

```hcl
resource "random_password" "rds_master" {
  length  = 24
  special = false
}
```

Le provider `random` génère un mot de passe de 24 caractères alphanumériques.
Il ne crée pas une ressource distante dans AWS et ne régénère pas le mot de passe
à chaque `plan` : le résultat est conservé dans le state tant que cette ressource
n'est pas remplacée. C'est expliqué dans la [documentation du provider random](https://registry.terraform.io/providers/hashicorp/random/latest/docs).

### L'instance PostgreSQL

Extrait du bloc réellement utilisé :

```hcl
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
}
```

| Paramètre | Pourquoi il est là |
|---|---|
| `identifier` | Le nom de l'instance gérée dans la console AWS. |
| `engine` | Le moteur à installer : PostgreSQL. |
| `engine_version` | La version demandée ; valeur par défaut du projet : `14.25`. |
| `instance_class` | La taille de calcul de RDS ; ce n'est pas une EC2 à laquelle on se connecte en SSH. |
| `allocated_storage` | 20 Gio de stockage initial. |
| `storage_encrypted` | Chiffrement au repos du stockage RDS ; différent du chiffrement d'une connexion réseau. |
| `db_name` | Le nom de la base initiale, pas celui de l'instance AWS. |
| `username` / `password` | Les identifiants PostgreSQL. Ce ne sont pas des clés AWS. |
| `db_subnet_group_name` | Le lien vers les subnets privés utilisables. |
| `vpc_security_group_ids` | Le pare-feu à associer à la base. |
| `publicly_accessible = false` | Pas d'adresse publique pour RDS. |
| `multi_az = false` | Une instance simple AZ, pas un primaire plus un secours multi-AZ. |
| `auto_minor_version_upgrade` | Permet les mises à jour mineures automatiques selon la politique RDS. |
| `backup_retention_period = 0` | Désactive les sauvegardes automatiques pour ce lab. |
| `deletion_protection = false` | Ne bloque pas la suppression volontaire de l'instance. |
| `skip_final_snapshot = true` | Ne crée pas de snapshot final au moment de la suppression. |

Les trois derniers choix simplifient le TP, mais ce ne sont pas des paramètres de
protection des données adaptés à une base de production.

La consigne initiale mentionne PostgreSQL 14.7, désormais obsolète chez AWS.
La disponibilité d'une version dépend aussi de la région ; un `plan` ne vérifie pas
systématiquement toutes les contraintes de création. La section 14 donne une lecture API
des versions proposées. Voir les [notes de versions PostgreSQL RDS](https://docs.aws.amazon.com/AmazonRDS/latest/PostgreSQLReleaseNotes/postgresql-versions.html).

### Endpoint et adresse : à ne pas confondre

- `.address` contient le DNS seul : pratique pour le paramètre `host`.
- `.endpoint` contient le DNS et le port : `nom.rds.amazonaws.com:5432`.
- Le DNS n'est pas une URL web : ouvrir `http://...rds.amazonaws.com` dans un navigateur
  ne permet pas de consulter les tables.
- On utilise `psql` avec un hôte, un port, une base et un utilisateur.
- On ne fait pas `ssh` sur RDS : AWS gère la machine et le moteur.

## 10. Comprendre Parameter Store et IAM

### À quoi sert Parameter Store ?

Au lieu d'écrire l'adresse et le mot de passe dans le script du bastion, on range la
configuration dans un annuaire AWS. Le script connaît seulement le chemin des paramètres
et les lit au moment de la connexion.

| Nom sous `/lab6/db/student_21_8/` | Type | Origine Terraform |
|---|---|---|
| `host` | String | `aws_db_instance.rds.address` |
| `port` | String | `tostring(aws_db_instance.rds.port)` |
| `dbname` | String | `aws_db_instance.rds.db_name` |
| `username` | String | `aws_db_instance.rds.username` |
| `password` | SecureString | `random_password.rds_master.result` |

Le préfixe avec des `/` organise les noms : ce n'est pas un répertoire Linux.
Il n'est pas lié au chemin des states S3.

### Quatre paramètres avec un seul bloc

Dans [main.tf](./network_rds/main.tf) :

```hcl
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
```

Pour l'entrée `host`, `each.key` vaut `host` et `each.value` vaut le DNS de RDS.
Terraform crée donc `/lab6/db/student_21_8/host` et y écrit cette adresse.
`tostring` transforme le nombre 5432 en texte, car un paramètre SSM stocke ici une chaîne.

### Un bloc séparé pour le secret

```hcl
resource "aws_ssm_parameter" "rds_password" {
  name        = "${local.ssm_prefix}/password"
  description = "Lab 6 PostgreSQL master password"
  type        = "SecureString"
  value       = random_password.rds_master.result
}
```

C'est le **même résultat aléatoire** qui alimente RDS et SSM : les deux ne reçoivent
pas des mots de passe générés indépendamment. Terraform sait quelles valeurs écrire
grâce aux références entre ressources.

`SecureString` chiffre la valeur avec KMS. Sans `key_id` explicite, Parameter Store
utilise la clé AWS gérée `aws/ssm`. Les permissions SSM restent nécessaires ; une clé KMS
personnalisée demanderait aussi des droits de déchiffrement adaptés.
Voir la [documentation AWS sur le chiffrement Parameter Store](https://docs.aws.amazon.com/systems-manager/latest/userguide/secure-string-parameter-kms-encryption.html).

**Important :** masquer une valeur dans le terminal ne la supprime pas du state.
Le mot de passe est conservé dans le state Terraform. Le state S3 chiffré au repos et ses
droits d'accès sont donc importants. Ne pas publier un state, un plan enregistré ou
un résultat de commande qui expose le secret.

### Comment le bastion a-t-il le droit de lire les paramètres ?

Student B doit créer :

1. Un rôle IAM dont la relation de confiance permet à EC2 de l'assumer.
2. Une policy autorisant la lecture de nos paramètres.
3. Un instance profile qui attache ce rôle au bastion.

Analogie : le rôle est le badge de la machine ; la policy décrit les portes que ce
badge permet d'ouvrir ; l'instance profile attache le badge à l'EC2.

Exemple de déclaration de permission à intégrer côté B, **pas encore dans le code local** :

```json
{
  "Effect": "Allow",
  "Action": [
    "ssm:GetParameter",
    "ssm:GetParameters",
    "ssm:GetParametersByPath"
  ],
  "Resource": "arn:aws:ssm:eu-west-3:ACCOUNT_ID:parameter/lab6/db/student_21_8/*"
}
```

`ACCOUNT_ID` doit être remplacé par le compte AWS. L'ARN limite la lecture à nos paramètres.
Ce fragment est une déclaration dans une policy, pas une policy complète.
L'EC2 utilise les credentials temporaires de son rôle : pas besoin d'y copier notre `.env`.

La policy `AmazonSSMManagedInstanceCore`, utile pour Session Manager, ne doit pas être
confondue avec la permission métier de lire nos paramètres de base.
Une ouverture réseau ne donne pas une permission IAM, et inversement.

### Agent SSM, Parameter Store et Session Manager : trois notions différentes

- Parameter Store conserve les valeurs et expose une API.
- AWS CLI peut lire cette API depuis le bastion grâce au rôle IAM ; cette lecture ne
  nécessite pas à elle seule une session gérée par l'agent SSM.
- SSM Agent est un programme exécuté sur la machine pour les fonctions de gestion.
- Session Manager permet un terminal distant via SSM Agent, sans port SSH entrant.

Le bonus Session Manager exige un agent opérationnel, des permissions sur l'instance
et pour l'utilisateur, et une connectivité HTTPS vers les endpoints SSM requis.
Ajouter une policy seule ne suffit pas. Voir les [prérequis officiels](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-prerequisites.html).

## 11. Backend S3, state, workspaces et outputs

### Deux carnets Terraform séparés

Extrait de [providers.tf](./network_rds/providers.tf) :

```hcl
backend "s3" {
  bucket         = "terraform-state-w9e85"
  key            = "global/s3/student_21_8/network_rds.tfstate"
  region         = "eu-west-3"
  dynamodb_table = "terraform-up-and-running-locks"
  encrypt        = true
}
```

```text
Bucket déjà existant : terraform-state-w9e85
└── global/s3/student_21_8/
    ├── network_rds.tfstate   Student A
    └── bastion.tfstate       Student B
```

Le backend ne crée **ni bucket S3, ni table DynamoDB**.
La clé S3 est le nom de l'objet state ; les « dossiers » affichés par S3 sont des préfixes.

On utilise `default`, donc le state est directement sous la clé configurée.
Avec un autre workspace, le backend ajouterait par défaut `env:/NOM_WORKSPACE/`
devant cette clé. Ne pas changer de workspace pour « retrouver » une ressource :
on risquerait de regarder un autre state et de tenter des doublons.

DynamoDB est utilisé ici pour empêcher deux opérations simultanées sur le même state.
Son paramètre est déprécié au profit du verrouillage S3 `use_lockfile`, mais on conserve
la configuration imposée au TP. Ce warning n'est pas une erreur de credentials.
Voir le [backend S3 officiel](https://developer.hashicorp.com/terraform/language/backend/s3).

`.terraform.lock.hcl` est différent : il fixe les versions/checksums des providers,
pas les modifications simultanées du state. Ce fichier peut être versionné, contrairement
aux credentials ou au state local.

### Comment un output récupère-t-il sa valeur ?

Extrait de [outputs.tf](./network_rds/outputs.tf) :

```hcl
output "rds_address" {
  description = "Adresse DNS privée de l'instance PostgreSQL (sans identifiants)."
  value       = aws_db_instance.rds.address
}
```

Terraform ne devine pas la valeur à partir du nom `rds_address`.
Il évalue l'expression `aws_db_instance.rds.address` : le provider a récupéré cette
adresse auprès d'AWS, puis Terraform la conserve dans le state.

`known after apply` signifie que la valeur n'est pas encore connue pendant le plan.
Après un apply réussi, les outputs racine s'affichent automatiquement. Ensuite,
`terraform output` les relit dans le state ; cette commande n'est pas un test de connexion.

```bash
terraform output
terraform output -raw rds_address
terraform output rds_port
terraform output -raw rds_security_group_id
terraform output -raw ssm_parameter_prefix
```

Un output qui affiche un préfixe SSM ne prouve pas, à lui seul, que les cinq paramètres
existent ni que le bastion peut les lire. On vérifie séparément AWS et la connexion.

### Comment partager les informations entre les deux parties ?

- Les outputs donnent des valeurs utiles à copier ou à consulter.
- Les datasources retrouvent des objets par ID/nom/tags auprès d'AWS.
- Parameter Store partage la configuration à l'exécution, notamment avec le bastion.

Le LAB6 utilise surtout datasources et SSM. Les deux states ne se fusionnent pas.
Le rôle du bastion n'a pas besoin de lire le state S3 et ses secrets pour se connecter.

## 12. Commandes et relais entre étudiants

### Préparer le terminal de Student A

```bash
cd /home/micka/cloud/ima-s9-cloud-lab/lab6/network_rds

# Chemin de credentials utilisé sur cette machine, à adapter ailleurs.
set -a
source ../../../SOLUTIONS-CLOUDS/LAB3.5/.env
set +a

# Vérifie le compte utilisé sans afficher les clés.
aws sts get-caller-identity

terraform init
terraform workspace show
terraform fmt -check
terraform validate
terraform plan
```

Le workspace attendu est `default`. Si nécessaire, sélectionner `default`, puis refaire
le plan. Ne pas appliquer un plan qui prévoit des doublons ou des suppressions inattendues.

Les credentials temporaires peuvent aussi exiger `AWS_SESSION_TOKEN`.
Charger un `.env` dans un autre terminal ne charge pas celui où Terraform s'exécute.

### La prochaine action dans notre situation

Le SG Bastion est fourni et la règle est déjà dans le code :

```bash
terraform plan
```

On attend principalement **0 ajout, 1 modification, 0 suppression** :
le SG RDS est mis à jour en place avec le port 5432 depuis le SG Bastion.
Le résultat exact peut différer si d'autres modifications ont eu lieu dans AWS.
La base ne doit pas être recréée pour ce changement de règle.

Quand le plan est conforme :

```bash
terraform apply
```

Après succès, prévenir Student B : « le SG RDS autorise maintenant ton SG Bastion
sur le port PostgreSQL 5432 ; tu peux finaliser et tester la connexion ».

### Pourquoi l'ordre A → B → A → B ?

1. **A initialement** : réseau, SG RDS sans entrée, DB Subnet Group, RDS et SSM.
2. **B** : SG Bastion et préparation IAM ; il partage l'ID du SG.
3. **A** : ajoute l'entrée 5432 depuis le SG reçu.
4. **B** : finalise l'EC2 et le script ; les deux étudiants testent.

Sans cela, A attendrait un SG non créé par B, qui attendrait des ressources non créées par A.

**Attention pour un redéploiement depuis zéro :** le code actuel est au stade où le SG
Bastion existe. Il le lit sans condition. Pour refaire la séquence initiale, il faut
temporairement retirer la datasource Bastion, la précondition et l'entrée qui la
référencent côté A ; laisser le SG RDS sans entrée. On les remet une fois le SG B créé.
Changer seulement l'ID ou supprimer une valeur par défaut ne résout pas la dépendance.

### Les noms à convenir avec ton collègue

| Élément | Nom / convention |
|---|---|
| VPC | Tag `Name = Lab5-6` |
| Subnet public | Tag `Name = student_21_8_lab6_Public_a` |
| Subnets privés | Tags `student_21_8_lab6_Private_a` et `student_21_8_lab6_Private_b` |
| SG RDS | Nom `student_21_8_lab6_rds` |
| SG Bastion | Nom `student_21_8_lab6_bastion` |
| Paramètres SSM | `/lab6/db/student_21_8/{host,port,dbname,username,password}` |
| State A / B | `global/s3/student_21_8/network_rds.tfstate` / `global/s3/student_21_8/bastion.tfstate` |

Transmettre les IDs réseau, l'adresse/port RDS et le préfixe SSM.
**Pas de mot de passe, clé privée ou credentials AWS dans le message.**

## 13. Se connecter et tester PostgreSQL

Cette section devient utilisable une fois l'EC2, IAM et le script terminés par Student B.

### AMI et installation du client : respecter le système choisi

La consigne originale mentionne Amazon Linux 2, mais la datasource locale de B cherche
Amazon Linux 2023. Ce sont deux systèmes différents : un script utilisant
`amazon-linux-extras` pour AL2 ne doit pas être repris tel quel sur AL2023.

AWS indique qu'AL2 a atteint sa fin de vie le 30 juin 2026.
Coordonner avec le collègue et le professeur le système et le client retenus ;
ce guide n'impose pas de modification de son code.
Source : [notes AWS Amazon Linux 2](https://docs.aws.amazon.com/AL2/latest/relnotes/relnotes-20261021.html).

Le bastion a besoin du **client** `psql`, pas d'un deuxième serveur PostgreSQL local.
Le serveur de données est RDS.

### Accéder au bastion

Utiliser l'IP et la clé correspondant à l'EC2 réellement déployée :

```bash
# Exemple : remplacer les valeurs, pas de clé privée fournie par le guide.
chmod 400 ./ma-cle-bastion.pem
ssh -i ./ma-cle-bastion.pem ec2-user@IP_PUBLIQUE_DU_BASTION
```

La clé publique est installée côté AWS ; la clé privée reste sur ton poste.
L'avertissement de permissions SSH est corrigé par des droits restrictifs, pas en
changeant le mot de passe de RDS. Vérifier l'empreinte du bastion avant d'accepter sa clé hôte.

### Exemple de script de connexion à créer côté B

**Exemple pédagogique, pas un script déjà livré dans le dépôt.**
À exécuter sur le bastion muni du rôle IAM, d'AWS CLI et du client `psql` :

```bash
#!/usr/bin/env bash
set -euo pipefail

LAB6_REGION="eu-west-3"
LAB6_PREFIX="/lab6/db/student_21_8"

read_db_parameter() {
  aws ssm get-parameter \
    --region "$LAB6_REGION" \
    --name "$LAB6_PREFIX/$1" \
    --with-decryption \
    --query 'Parameter.Value' \
    --output text
}

DB_HOST=$(read_db_parameter host)
DB_PORT=$(read_db_parameter port)
DB_NAME=$(read_db_parameter dbname)
DB_USER=$(read_db_parameter username)
DB_PASSWORD=$(read_db_parameter password)

# Le mot de passe n'est ni affiché ni passé en argument de psql.
PGPASSWORD="$DB_PASSWORD" psql \
  "host=$DB_HOST port=$DB_PORT dbname=$DB_NAME user=$DB_USER sslmode=require connect_timeout=10"

unset DB_PASSWORD
```

Le script lit les paramètres à chaque lancement et utilise PostgreSQL via TLS.
`sslmode=require` demande une connexion chiffrée ; une vérification complète du serveur
nécessite un certificat CA RDS et `verify-full`. Les variables restent en mémoire pendant
l'exécution : ce script n'est pas un coffre-fort ni une solution de rotation automatique.

`PGPASSWORD` est une simplification pédagogique : selon le système, un autre processus
autorisé peut consulter l'environnement de `psql`. Pour un usage plus durable, PostgreSQL
documente aussi le [fichier de mots de passe et les limites des variables d'environnement](https://www.postgresql.org/docs/current/libpq-envars.html).

Ne pas ajouter `set -x` ni afficher la valeur du mot de passe : cela l'exposerait dans les logs.
Dans un `user_data` Terraform, éviter d'injecter le secret au moment du plan.
Il faut que l'EC2 le récupère à l'exécution avec son rôle, comme dans cet exemple.

### Tester SQL

Une fois connecté, exécuter dans le terminal **psql**, pas dans Bash :

```sql
SELECT current_database(), current_user;

CREATE TABLE IF NOT EXISTS lab6_test (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  message text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO lab6_test (message) VALUES ('Connexion depuis le bastion réussie');

SELECT * FROM lab6_test;
\q
```

Reconnecte-toi puis relance `SELECT * FROM lab6_test;` : la ligne doit toujours exister.
Cela montre que les données ne dépendent pas de ta session terminal.
Cela ne prouve pas qu'on dispose d'une sauvegarde : ce lab les désactive.

Pour tester le pare-feu, coordonner une suppression temporaire de l'entrée 5432, appliquer,
puis tenter une **nouvelle connexion** avec un délai court. Rétablir ensuite la règle.
Ne pas conclure sur une ancienne session déjà établie.

## 14. Vérifier et dépanner

### Vérifier RDS sans afficher de secret

Depuis ton poste authentifié AWS :

```bash
aws rds describe-db-instances \
  --region eu-west-3 \
  --db-instance-identifier student-21-8-lab6-db \
  --query 'DBInstances[0].{Status:DBInstanceStatus,Host:Endpoint.Address,Port:Endpoint.Port,Public:PubliclyAccessible,MultiAZ:MultiAZ,AZ:AvailabilityZone,Version:EngineVersion}' \
  --output table
```

Résultat attendu : `available`, port 5432, accès public faux et multi-AZ faux.
`available` signifie que RDS est prêt, pas que toutes les permissions du bastion sont bonnes.

Pour voir les versions PostgreSQL 14 réellement proposées dans la région :

```bash
aws rds describe-db-engine-versions \
  --region eu-west-3 \
  --engine postgres \
  --query "DBEngineVersions[?starts_with(EngineVersion, '14.')].EngineVersion" \
  --output table
```

### Vérifier la règle réseau

```bash
aws ec2 describe-security-groups \
  --region eu-west-3 \
  --group-ids sg-06e356942c4c9fa14 sg-0f4746a5df9cef6b8 \
  --query 'SecurityGroups[].{ID:GroupId,VPC:VpcId,Inbound:IpPermissions}' \
  --output json
```

Le SG RDS doit référencer le SG Bastion en entrée TCP 5432, dans le VPC attendu.
Vérifier aussi que le SG Bastion est réellement attaché à l'EC2 ; simplement créer
le SG ne l'attache pas à toutes les machines.

### Vérifier les cinq paramètres sans révéler leurs valeurs

```bash
aws ssm describe-parameters \
  --region eu-west-3 \
  --parameter-filters 'Key=Path,Option=Recursive,Values=/lab6/db/student_21_8' \
  --query 'Parameters[].{Name:Name,Type:Type}' \
  --output table
```

On attend les quatre `String` et le `SecureString`.
Cette commande liste les métadonnées ; elle ne prouve pas que le rôle du bastion peut lire
les valeurs. La commande de connexion sur l'EC2 teste réellement cette permission.

### Si quelque chose ne fonctionne pas

| Symptôme | Ce que cela signifie souvent | Où regarder |
|---|---|---|
| `No valid credential sources` / erreur IMDS sur ton poste | Terraform ne trouve pas de credentials exploitables et tente le rôle EC2 | Credentials chargés dans ce terminal, expiration, session token. |
| Warning `dynamodb_table deprecated` | Ancien mécanisme de verrouillage | Pas bloquant à lui seul ; ne pas confondre avec l'erreur suivante. |
| SG introuvable / précondition échouée | Mauvais ID, région ou VPC | ID partagé par B et datasource SG. |
| `InvalidGroup.Duplicate` | Le nom existe mais ce state ne le gère peut-être pas | Compte, workspace, clé de backend ; ne pas importer ni supprimer à l'aveugle. |
| Version RDS indisponible | La version demandée n'est pas proposée | Liste des versions API ; mise à jour coordonnée de la variable. |
| SSH `bad permissions` | Clé privée trop accessible | `chmod 400` sur la bonne clé. |
| SSH `Permission denied (publickey)` | Mauvaise clé ou mauvais utilisateur | Key Pair EC2, utilisateur de l'AMI, clé privée correspondante. |
| Timeout SSH | Chemin réseau ou filtre SSH bloqué | IP publique, route IGW, port 22, IP source autorisée. |
| SSM `AccessDenied` | Le rôle ne peut pas lire/déchiffrer le paramètre | Instance profile, policy, chemin exact et éventuelle clé KMS personnalisée. |
| `ParameterNotFound` | Mauvais nom/région ou paramètre absent | Les cinq chemins et `eu-west-3`. |
| Timeout PostgreSQL | La connexion n'atteint pas le serveur | Règle RDS 5432, SG réellement attaché, routes, NACL, statut RDS. |
| `password authentication failed` | Le serveur est joignable, mais les identifiants ne conviennent pas | Utilisateur, mot de passe lu dans SSM, modifications manuelles. |
| Session Manager indisponible | Un prérequis SSM manque | Agent, instance profile, droits utilisateur et connectivité HTTPS. |

Sur le bastion, un test TCP peut aider si `nc` est installé :

```bash
nc -vz -w 5 student-21-8-lab6-db.c7ssywii2rpq.eu-west-3.rds.amazonaws.com 5432
```

Un succès TCP ne valide ni le mot de passe ni les requêtes SQL.
Ne pas utiliser seulement `ping` : l'absence de réponse ICMP ne prouve pas que PostgreSQL
est inaccessible.

## 15. Nettoyage coordonné

**À faire seulement à la fin du TP.** Les commandes de cette section suppriment
des ressources ; avec les réglages actuels, les données RDS ne sont pas conservées
dans un snapshot final et les sauvegardes automatiques sont désactivées.

Il existe deux dépendances croisées :

- L'EC2 de B occupe un subnet créé par A.
- Le SG RDS de A référence le SG Bastion créé par B.

Un simple « B détruit tout puis A détruit tout » peut donc être bloqué par la référence SG.
La procédure suivante prépare la suppression des dépendances avant les destroy.

### 1. A retire les dépendances au SG de B

Dans [main.tf](./network_rds/main.tf), retirer l'entrée PostgreSQL du SG RDS **et**
la précondition qui utilise la datasource Bastion.
Dans [data.tf](./network_rds/data.tf), retirer le bloc `data "aws_security_group" "bastion"`.
Il ne faut pas garder cette lecture lorsque B supprimera son SG.
La variable peut être retirée si elle n'a plus d'usage.

```bash
cd /home/micka/cloud/ima-s9-cloud-lab/lab6/network_rds
terraform validate
terraform plan
terraform apply
```

Le plan doit retirer l'entrée sans remplacer RDS ni détruire le réseau.
Le subnet public et les paramètres SSM restent disponibles pour le destroy de B.

### 2. B détruit sa stack

Depuis [le dossier bastion](./bastion/), vérifier puis détruire son state :

```bash
terraform workspace show
terraform plan -destroy
terraform destroy
```

Le SG Bastion n'est plus référencé par A. Après suppression du bastion et de ses autres
ressources, B confirme que le subnet public est libre.

### 3. A détruit sa stack

```bash
cd /home/micka/cloud/ima-s9-cloud-lab/lab6/network_rds
terraform workspace show
terraform plan -destroy
terraform destroy
```

Terraform détruit RDS, ses paramètres SSM, le mot de passe dans son state, son SG,
le DB Subnet Group et nos subnets/routes.
Les données ne sont pas récupérables par ce guide après destruction.

Le VPC commun, son IGW, les réseaux des autres binômes, le bucket S3 et la table DynamoDB
ne sont pas gérés comme ressources par cette stack et ne sont donc pas détruits par elle.
Ne pas contourner une erreur de dépendance avec `terraform state rm` :
cette commande oublie une ressource, elle ne la supprime pas dans AWS.

## 16. Liens utiles

### Dans le dépôt

- [Guide LAB5 pour comparer ALB, SG, ASG et réseau](../lab5/network/README.md).
- [Code réseau, RDS et SSM de Student A](./network_rds/main.tf).
- [Datasources de Student A](./network_rds/data.tf).
- [Variables de Student A](./network_rds/variables.tf).
- [Outputs de Student A](./network_rds/outputs.tf).
- [Backend et providers de Student A](./network_rds/providers.tf).
- [Code bastion de Student B](./bastion/main.tf).

### Consoles AWS — compte du TP et région eu-west-3

- [VPC, subnets, tables de routage](https://eu-west-3.console.aws.amazon.com/vpc/home?region=eu-west-3).
- [RDS : bases, état, endpoint, réseau](https://eu-west-3.console.aws.amazon.com/rds/home?region=eu-west-3).
- [EC2 : bastion et Security Groups](https://eu-west-3.console.aws.amazon.com/ec2/home?region=eu-west-3).
- [Parameter Store : noms et types](https://eu-west-3.console.aws.amazon.com/systems-manager/parameters?region=eu-west-3).
- [IAM : rôles, policies et instance profiles](https://console.aws.amazon.com/iam/).
- [S3 : states du binôme](https://eu-west-3.console.aws.amazon.com/s3/buckets/terraform-state-w9e85?region=eu-west-3&prefix=global/s3/student_21_8/).

### Documentation officielle

- [DB Subnet Groups et couverture des AZ — AWS](https://docs.aws.amazon.com/AmazonRDS/latest/APIReference/API_CreateDBSubnetGroup.html).
- [RDS dans un VPC — AWS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_VPC.WorkingWithRDSInstanceinaVPC.html).
- [Versions PostgreSQL RDS — AWS](https://docs.aws.amazon.com/AmazonRDS/latest/PostgreSQLReleaseNotes/postgresql-versions.html).
- [SecureString et KMS — AWS](https://docs.aws.amazon.com/systems-manager/latest/userguide/secure-string-parameter-kms-encryption.html).
- [Restrictions de déchiffrement et clé aws/ssm — AWS](https://docs.aws.amazon.com/systems-manager/latest/userguide/ps-restrict-decryption.html).
- [Prérequis Session Manager — AWS](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-prerequisites.html).
- [Backend S3 et verrouillage — HashiCorp](https://developer.hashicorp.com/terraform/language/backend/s3).
- [Provider random — HashiCorp](https://registry.terraform.io/providers/hashicorp/random/latest/docs).

À retenir : **routes = chemin ; SG = accès réseau ; IAM = droits AWS ;
identifiants PostgreSQL = accès à la base ; state = mémoire de Terraform.**
