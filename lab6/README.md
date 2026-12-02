# LAB 6 — Comprendre l'architecture réseau, RDS et bastion

Ce document explique **comment l'architecture fonctionne et comment le code la décrit** :
le rôle de chaque composant, les liens entre les fichiers et le parcours d'une connexion.
Ce n'est pas une procédure à suivre étape par étape ni un suivi de déploiement.

Le projet du binôme `student_21_8` sépare deux configurations Terraform :
[network_rds/](./network_rds/) pour Student A (21) et [bastion/](./bastion/)
pour Student B (8). Les extraits expliquent le code présent dans ces dossiers.
Un fichier Terraform décrit ce qui est souhaité ; sa présence ne prouve pas qu'une
ressource est déjà déployée ou opérationnelle dans AWS.

Le fil conducteur : **accéder à une base PostgreSQL privée depuis un bastion autorisé,
sans recopier son mot de passe dans le code de l'EC2**.

## Sommaire

1. [Vue d'ensemble](#1-vue-densemble)
2. [Architecture et parcours des connexions](#2-architecture-et-parcours-des-connexions)
3. [Glossaire : acronymes et vocabulaire](#3-glossaire--acronymes-et-vocabulaire)
4. [Pourquoi cette architecture ?](#4-pourquoi-cette-architecture-)
5. [Organisation du code et liens entre fichiers](#5-organisation-du-code-et-liens-entre-fichiers)
6. [Lire Terraform sans se perdre](#6-lire-terraform-sans-se-perdre)
7. [Comprendre le réseau dans le code](#7-comprendre-le-réseau-dans-le-code)
8. [Comprendre les Security Groups](#8-comprendre-les-security-groups)
9. [Comprendre RDS et son mot de passe](#9-comprendre-rds-et-son-mot-de-passe)
10. [Parameter Store, IAM et Session Manager](#10-parameter-store-iam-et-session-manager)
11. [Le bastion : datasources, clé SSH et instance EC2](#11-le-bastion--datasources-clé-ssh-et-instance-ec2)
12. [Les deux scripts : démarrage et connexion à la base](#12-les-deux-scripts--démarrage-et-connexion-à-la-base)
13. [State, backend S3 et outputs](#13-state-backend-s3-et-outputs)
14. [Commandes de lecture, connexion et diagnostic](#14-commandes-de-lecture-connexion-et-diagnostic)
15. [Dépendances et limites de la configuration](#15-dépendances-et-limites-de-la-configuration)
16. [Liens utiles](#16-liens-utiles)

## 1. Vue d'ensemble

Imagine un bâtiment : le VPC est le bâtiment, les subnets sont ses zones,
le bastion est le poste d'accès contrôlé et RDS est la salle des archives.
Parameter Store conserve les informations nécessaires pour ouvrir les archives ;
IAM détermine quelles machines ont le droit de les demander.

| Composant | Rôle | Décrit dans |
|---|---|---|
| VPC `Lab5-6` | Réseau existant, retrouvé par son tag | Les datasources des deux configurations |
| Deux subnets privés | Emplacements possibles pour RDS | [main réseau](./network_rds/main.tf) |
| Subnet public | Emplacement du bastion | [main réseau](./network_rds/main.tf) |
| Route tables | Chemins réseau, dont la sortie Internet du public | [main réseau](./network_rds/main.tf) |
| SG RDS | Autorise PostgreSQL depuis le SG Bastion | [main réseau](./network_rds/main.tf) |
| DB Subnet Group | Liste les deux subnets utilisables par RDS | [main réseau](./network_rds/main.tf) |
| Instance RDS | Héberge le serveur PostgreSQL et la base `labdb` | [main réseau](./network_rds/main.tf) |
| Paramètres SSM | Adresse, port, nom de base, utilisateur et mot de passe | [main réseau](./network_rds/main.tf) |
| SG Bastion | Contrôle l'entrée SSH et les sorties de l'EC2 | [main bastion](./bastion/main.tf) |
| Rôle IAM, policies et instance profile | Donnent à l'EC2 une identité AWS et des permissions | [main bastion](./bastion/main.tf) |
| Key Pair | Enregistre la clé publique utilisée pour SSH | [main bastion](./bastion/main.tf) |
| EC2 Bastion | Machine de rebond sous Amazon Linux 2023 | [main bastion](./bastion/main.tf) |
| Template de user data | Installe le client PostgreSQL et crée le script de connexion | [user_data.sh.tftpl](./bastion/user_data.sh.tftpl) |

Le code actuel décrit donc **la partie réseau/RDS et les composants du bastion** :
EC2, IAM, SG, clé publique et script. La suite du document explique leurs liens plutôt
qu'un état d'avancement de leur déploiement.

Il n'y a pas d'ALB, de target group, d'ASG ou de routage par URL dans cette architecture.
Le [LAB5](../lab5/network/README.md) utilisait HTTP ; ici, le flux métier est PostgreSQL
sur le port TCP `5432`.

## 2. Architecture et parcours des connexions

### 2.1 Vue réseau

```text
Poste de l'utilisateur
   │ SSH, TCP 22, depuis la plage allowed_ssh_cidr
   ▼
Internet → Internet Gateway existante
   │
   ▼
VPC Lab5-6 : 192.168.0.0/16
│
├── Subnet public a : 192.168.8.0/24
│   └── EC2 Bastion — Student B
│       ├── Amazon Linux 2023, t3.micro par défaut
│       ├── IP publique + SG Bastion + Key Pair
│       ├── Instance profile → rôle IAM → permissions AWS
│       └── Client psql 15 + /home/ec2-user/connect-db.sh
│              │
│              │ PostgreSQL, TCP 5432
│              │ chemin privé local au VPC, pas via Internet
│              ▼
├── Subnet privé a : 192.168.21.0/24 ──┐
├── Subnet privé b : 192.168.121.0/24 ─┤ DB Subnet Group
│                                    └── Une instance RDS PostgreSQL
│                                        ├── Placée dans l'un des subnets
│                                        ├── multi_az = false
│                                        ├── SG RDS : depuis le SG Bastion
│                                        └── Base labdb, utilisateur labadmin
│
└── Pas de NAT, d'ALB ni d'ASG créés par ces configurations
```

Le bastion n'utilise pas sa sortie Internet pour joindre RDS : les deux se parlent
par leurs adresses privées. Les deux subnets privés fournissent les emplacements du
DB Subnet Group ; ils ne représentent pas deux instances de base de données.

### 2.2 Les appels aux services AWS

```text
Terraform sur le poste
   ├── API AWS : crée ou lit les ressources avec l'identité du poste
   └── S3 : conserve le state de chaque configuration
         └── DynamoDB : verrouille le state pendant les opérations

Bastion EC2
   │ AWS CLI + credentials temporaires du rôle IAM de l'EC2
   │ HTTPS, port 443, via la sortie du subnet public
   ▼
API Systems Manager / Parameter Store
   ├── host, port, dbname, username : String
   └── password : SecureString → chiffrement/déchiffrement via KMS
```

S3 et Parameter Store ne sont pas des serveurs à placer dans les subnets du projet.
Ce sont des services AWS. Aucun endpoint privé SSM n'est créé ici.

### 2.3 Une connexion de bout en bout

1. L'utilisateur ouvre SSH sur l'EC2 ou une session via Session Manager.
2. Sur cette machine, il lance `/home/ec2-user/connect-db.sh`.
3. Le script appelle Parameter Store avec le rôle IAM de l'EC2.
4. Il récupère la configuration et le mot de passe, sans l'afficher.
5. Il lance `psql`, le client qui contacte RDS sur le port `5432`.
6. Les routes fournissent le chemin ; les SG autorisent le trafic.
7. PostgreSQL vérifie l'utilisateur et le mot de passe, puis traite les requêtes SQL.

SSH ne relaie pas automatiquement PostgreSQL : on exécute ici le client **sur le bastion**.
Il n'y a pas de tunnel SSH local configuré dans le code.

### 2.4 Trois droits différents

| Contrôle | Question posée | Exemple |
|---|---|---|
| Réseau / SG | Cette machine peut-elle joindre ce port ? | SG Bastion → SG RDS sur 5432 |
| IAM | Cette identité peut-elle appeler ce service AWS ? | Le rôle EC2 peut lire un paramètre SSM |
| PostgreSQL | Cet utilisateur peut-il entrer dans cette base ? | `labadmin` avec le bon mot de passe |

Avoir l'un ne donne pas les autres. Une session SSH réussie ne prouve pas que RDS est
accessible ; une lecture SSM réussie ne prouve pas que le port PostgreSQL est ouvert.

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
| CLI | Command Line Interface | L'outil en terminal, par exemple AWS CLI et ses commandes `aws ...`. |
| TLS | Transport Layer Security | Le chiffrement d'une connexion réseau ; distinct du chiffrement du stockage. |
| User data | Configuration initiale EC2 | Les données/script transmis à la machine pour sa préparation au démarrage. |
| cloud-init | Programme de configuration Linux | Interprète notamment le user data sur l'instance. |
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
garde une seule instance de base ; elle ne fournit pas de bascule haute disponibilité automatique.
Voir les [conditions du DB Subnet Group chez AWS](https://docs.aws.amazon.com/AmazonRDS/latest/APIReference/API_CreateDBSubnetGroup.html).

Un seul subnet public suffit pour notre unique bastion. C'est différent du LAB5 :
l'ALB y demandait plusieurs subnets publics dans des AZ distinctes.

### Comment les CIDR sont-ils organisés ?

Le VPC commun est réutilisé. Nos subnets sont séparés de ceux des autres binômes :
public `.8`, privés `.21` et `.121`.
Les CIDR doivent être contenus dans le VPC et ne pas se chevaucher avec ses autres subnets.

Exemple : `192.168.21.0/24` représente 256 adresses ; AWS en réserve cinq pour un subnet
IPv4 standard. Le `/32` d'une règle SSH désigne au contraire une seule adresse IP.

### Ce que « multi-tiers » veut dire ici

On sépare l'accès/administration (bastion) et les données (RDS).
Ce lab ne déploie pas à lui seul un site web complet avec frontend, backend et base.
Le bastion n'est pas un load balancer et ne remplace pas un serveur applicatif de production.

## 5. Organisation du code et liens entre fichiers

### Deux configurations indépendantes

```text
lab6/
├── README.md
├── network_rds/               Student A : réseau, RDS et paramètres SSM
│   ├── providers.tf          Providers AWS/random et backend réseau
│   ├── variables.tf          Région, binôme, numéros, version PG, SG Bastion
│   ├── data.tf               VPC, AZ, IGW et SG Bastion existants
│   ├── main.tf               Subnets, routes, SG, RDS, mot de passe, SSM
│   └── outputs.tf            IDs réseau, adresse/port RDS, préfixe SSM
└── bastion/                   Student B : accès à la base
    ├── providers.tf          Provider AWS et backend bastion
    ├── variables.tf          Région, VPC, binôme, taille EC2 et accès SSH
    ├── data.tf               AMI, VPC, subnet, SG RDS, paramètres non secrets
    ├── main.tf               SG, IAM, instance profile, Key Pair et EC2
    ├── user_data.sh.tftpl     Préparation EC2 et création de connect-db.sh
    ├── outputs.tf            SG, IP publique et commande SSH
    └── terraform.tfvars.example
```

Les fichiers d'un même dossier racine sont chargés **ensemble**, pas exécutés dans
l'ordre de leurs noms. Un `main.tf` ne « lance » pas `data.tf` :
ce sont les références entre blocs qui relient les objets.

Les deux dossiers ne sont pas chargés ensemble. Chacun a son backend et son state.
Il n'y a pas de module enfant déclaré dans ces configurations.
Le mot `path.module` utilisé côté bastion désigne quand même le dossier du module
courant, ici cette configuration racine.

### Où lire chaque sujet ?

| Sujet | Côté réseau/RDS | Côté bastion |
|---|---|---|
| Backend et providers | [providers.tf](./network_rds/providers.tf) | [providers.tf](./bastion/providers.tf) |
| Entrées configurables | [variables.tf](./network_rds/variables.tf) | [variables.tf](./bastion/variables.tf) |
| Lectures AWS | [data.tf](./network_rds/data.tf) | [data.tf](./bastion/data.tf) |
| Ressources gérées | [main.tf](./network_rds/main.tf) | [main.tf](./bastion/main.tf) |
| Valeurs publiées | [outputs.tf](./network_rds/outputs.tf) | [outputs.tf](./bastion/outputs.tf) |
| Script de démarrage | Sans objet | [user_data.sh.tftpl](./bastion/user_data.sh.tftpl) |

### Les liens entre les deux configurations

```text
Réseau/RDS crée                         Bastion lit ou utilise
──────────────────────────────────────────────────────────────
VPC existant lu par A et B ───────────► même VPC
Subnet tagué ..._lab6_Public_a ───────► data.aws_subnet.public.id → EC2
SG nommé ..._lab6_rds ────────────────► data.aws_security_group.rds
Paramètres /lab6/db/student_21_8/* ───► datasources non secrètes et script

Bastion crée                           Réseau/RDS lit ou utilise
──────────────────────────────────────────────────────────────
SG Bastion ─────────────────────────► var.bastion_sg_id → data SG
                                       └── règle entrante RDS sur 5432
```

Les deux states ne s'appellent pas directement : ils consultent AWS.
Le SG RDS lu côté bastion vérifie son existence ; cette datasource ne le crée pas,
ne le modifie pas et n'attache pas ce SG à l'EC2.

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
Le [fichier d'exemple du bastion](./bastion/terraform.tfvars.example) n'est pas chargé
automatiquement. Il contient `allowed_ssh_cidrs` au pluriel, alors que le code attend
`allowed_ssh_cidr` au singulier : cette différence de nom explique pourquoi le copier
tel quel ne renseigne pas la variable attendue. Le fichier est laissé inchangé.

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

La variable `allowed_ssh_cidr` définit la plage autorisée. Une valeur comme
`203.0.113.10/32` illustre une seule IP publique autorisée ; une plage plus large
autorise davantage d'adresses. Le code n'impose pas lui-même un `/32`. Ce SG ne protège pas RDS : il protège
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

Les trois derniers choix simplifient la suppression, mais ce ne sont pas des paramètres de
protection des données adaptés à une base de production.

La version est configurable et peut évoluer avec les mises à jour mineures automatiques.
La disponibilité dépend de la région ; un `plan` ne vérifie pas toutes les contraintes
côté service. Le client PostgreSQL du bastion et le moteur RDS ont des versions
indépendantes : installer `psql` 15 sur l'EC2 ne met pas RDS à jour.

### Endpoint et adresse : à ne pas confondre

- `.address` contient le DNS seul : pratique pour le paramètre `host`.
- `.endpoint` contient le DNS et le port : `nom.rds.amazonaws.com:5432`.
- Le DNS n'est pas une URL web : ouvrir `http://...rds.amazonaws.com` dans un navigateur
  ne permet pas de consulter les tables.
- On utilise `psql` avec un hôte, un port, une base et un utilisateur.
- On ne fait pas `ssh` sur RDS : AWS gère la machine et le moteur.

## 10. Parameter Store, IAM et Session Manager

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
### Une identité différente pour Terraform et pour l'EC2

Terraform lit AWS avec les credentials du poste qui exécute la commande.
Le bastion utilise **son propre rôle IAM** pour appeler SSM une fois démarré.
La permission de Student B à lire les paramètres depuis son terminal ne prouve donc pas
que le rôle de l'instance possède les mêmes droits.

Le [code IAM du bastion](./bastion/main.tf) associe quatre objets :

```text
EC2 Bastion
   └── iam_instance_profile
         └── rôle bastion
              ├── trust policy : EC2 peut assumer le rôle
              ├── policy ssm_read : accès à notre chemin Parameter Store
              └── policy managée AmazonSSMManagedInstanceCore
                    └── fonctions SSM / Session Manager, plus certains accès SSM
```

### Rôle et trust policy : qui peut utiliser l'identité ?

Extrait de la ressource `aws_iam_role.bastion` :

```hcl
assume_role_policy = jsonencode({
  Version = "2012-10-17"
  Statement = [{
    Action    = "sts:AssumeRole"
    Effect    = "Allow"
    Sid       = ""
    Principal = { Service = "ec2.amazonaws.com" }
  }, ]
})
```

`jsonencode` transforme l'objet Terraform en JSON, format attendu par IAM.
Cette trust policy dit : « le service EC2 peut utiliser ce rôle ».
Elle ne dit pas encore quelles actions ce rôle peut effectuer.

`sts:AssumeRole` correspond à l'utilisation d'une identité temporaire, pas à une clé
AWS permanente copiée sur le disque de l'instance.

### Policy de permissions : ce que le rôle peut faire

Extrait de `aws_iam_role_policy.ssm_read` :

```hcl
role = aws_iam_role.bastion.name

policy = jsonencode({
  Version = "2012-10-17"
  Statement = [{
    Effect   = "Allow"
    Action   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
    Resource = "arn:aws:ssm:${var.aws_region}:*:parameter/lab6/db/${var.student_pair}/*"
  }, ]
})
```

- `role` attache la policy au rôle créé juste avant.
- `Action` autorise les lectures d'un paramètre, de plusieurs paramètres ou d'un chemin.
- `Resource` sélectionne le préfixe `/lab6/db/student_21_8/` dans la région choisie.
- L'étoile à la place du compte ne donne pas à elle seule accès aux paramètres de
  n'importe quel compte ; elle rend cette déclaration moins précise qu'un ARN avec
  un compte fixé. Les autres contrôles AWS restent applicables.
- L'étoile finale accepte les paramètres sous ce préfixe.

Une autorisation `Allow` ajoute un droit ; elle ne retire pas les droits d'autres policies.

### Instance profile : comment le rôle arrive sur la machine

```hcl
resource "aws_iam_instance_profile" "bastion" {
  name = "${var.student_pair}_lab6_bastion_profile"
  role = aws_iam_role.bastion.name
}
```

L'EC2 référence ensuite :

```hcl
iam_instance_profile = aws_iam_instance_profile.bastion.name
```

Analogie : le rôle est le badge, la policy décrit ses droits, l'instance profile
accroche ce badge à l'EC2. AWS CLI peut alors obtenir les credentials temporaires de
ce rôle sans que le script contienne une access key.

### La policy managée et Session Manager

Le code attache aussi une policy AWS :

```hcl
resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.bastion.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}
```

Elle fournit des permissions nécessaires aux fonctions de gestion SSM.
**Nuance du code actuel :** cette policy autorise aussi `ssm:GetParameter` et
`ssm:GetParameters` sur `Resource = "*"`. La policy personnalisée limitée à notre
préfixe ne restreint donc pas, à elle seule, tous les droits de lecture du rôle.
Les permissions effectives se cumulent, sous réserve des limites et refus applicables.
Source : [contenu officiel d'AmazonSSMManagedInstanceCore](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AmazonSSMManagedInstanceCore.html).

Le README décrit ce comportement ; il ne modifie pas les policies côté bastion.

### Parameter Store, agent SSM et Session Manager

| Élément | Rôle |
|---|---|
| Parameter Store | Conserve les valeurs et expose une API. |
| AWS CLI | Le programme qui appelle cette API dans le script de connexion. |
| SSM Agent | Le service exécuté sur l'EC2 pour les fonctions de gestion. |
| Session Manager | L'accès à un terminal via l'agent, sans clé SSH ni entrée TCP 22. |

Lire un paramètre avec AWS CLI ne nécessite pas d'ouvrir une session Session Manager.
Et activer l'agent ne suffit pas à lui seul : il faut une identité autorisée, des droits
pour l'utilisateur et une sortie HTTPS vers les endpoints SSM requis.
Voir les [prérequis officiels](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-prerequisites.html).

Le code conserve **les deux accès** : la clé SSH et le port 22 existent même si
Session Manager est prévu. L'attachement de la policy ne ferme pas SSH automatiquement.

## 11. Le bastion : datasources, clé SSH et instance EC2

Le bastion est une EC2 normale, mais on lui donne un rôle précis : accéder à la base privée.
Il ne stocke pas la base et ne joue pas le rôle d'un serveur PostgreSQL.

### Choisir le système avec une datasource AMI

Dans [data.tf](./bastion/data.tf), le code recherche une AMI Amazon Linux 2023 :

```hcl
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}
```

Une AMI est le modèle du système : ici, Amazon Linux 2023 en architecture x86_64.
La datasource choisit l'image Amazon la plus récente qui correspond aux filtres,
dans la région du provider. Elle n'installe pas encore de machine.

`data.aws_ami.al2023.id` est ensuite passé à l'EC2. Comme le filtre prend l'image la
plus récente, une actualisation ultérieure peut sélectionner une nouvelle AMI et
produire un changement dans le plan.

### Retrouver le subnet créé côté réseau

```hcl
data "aws_subnet" "public" {
  vpc_id = data.aws_vpc.lab.id

  filter {
    name   = "tag:Name"
    values = ["${var.student_pair}_lab6_Public_a"]
  }
}
```

La recherche combine le VPC et le tag exact du subnet. Le nom partagé entre les deux
configurations constitue donc un contrat : s'il change côté réseau sans adaptation
de la recherche, la datasource ne trouve plus le subnet.

### Lire les objets de RDS sans les gérer

Toujours dans [data.tf](./bastion/data.tf) :

```hcl
data "aws_security_group" "rds" {
  vpc_id = data.aws_vpc.lab.id
  name   = "${var.student_pair}_lab6_rds"
}

data "aws_ssm_parameter" "db" {
  for_each = toset(["host", "port", "dbname", "username"])
  name     = "/lab6/db/${var.student_pair}/${each.key}"
}
```

`toset` transforme la liste en ensemble ; `for_each` crée quatre lectures.
Pour un ensemble de chaînes, `each.key` correspond à la chaîne courante.
Ces datasources vérifient que le SG et les quatre paramètres sont accessibles
**à l'identité qui exécute Terraform**.

Le mot de passe n'est pas lu par Terraform côté bastion. Le script le demandera à SSM
plus tard. Les quatre valeurs non secrètes sont bien lues par les datasources, même si
le code EC2 ne les injecte pas dans le template.

Ces lectures ne créent pas un accès automatique à PostgreSQL et ne vérifient pas les
permissions effectives de l'EC2. Le SG RDS lu ici n'est pas attaché au bastion :
celui-ci reçoit son propre SG.

### La Key Pair : enregistrer la clé publique

Dans [main.tf](./bastion/main.tf) :

```hcl
resource "aws_key_pair" "bastion" {
  key_name   = "${var.student_pair}_lab6_bastion_key"
  public_key = file(pathexpand(var.ssh_public_key_path))
}
```

- `pathexpand` transforme le `~` du chemin en dossier personnel.
- `file` lit le contenu du fichier local.
- AWS reçoit la **clé publique**, pas la clé privée.
- La clé privée correspondante reste sur le poste et sert à l'authentification SSH.

La variable [ssh_public_key_path](./bastion/variables.tf) vaut par défaut
`~/.ssh/aws-lab6.pub`. Sa validation `fileexists(pathexpand(...))` contrôle que ce
fichier existe. Déclarer une Key Pair ne génère pas une paire de clés privée/publique.

### L'EC2 et ses connexions

Bloc de [main.tf](./bastion/main.tf), sans les tags :

```hcl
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
}
```

| Attribut | Lien créé |
|---|---|
| `ami` | Le modèle de système choisi par la datasource |
| `instance_type` | La taille EC2 ; `t3.micro` par défaut |
| `subnet_id` | Le subnet public créé côté réseau |
| `vpc_security_group_ids` | Le pare-feu Bastion, pas celui de RDS |
| `associate_public_ip_address` | Demande une IP publique pour l'instance |
| `key_name` | Associe la Key Pair destinée à SSH |
| `iam_instance_profile` | Associe l'identité AWS et ses permissions |
| `user_data` | Transmet le script initial au système de l'EC2 |

L'IP publique est attribuée par AWS ; le code ne crée pas d'Elastic IP.
Elle n'est donc pas réservée comme adresse fixe.

Ces références forment les dépendances Terraform : EC2 attend notamment les objets
qu'elle référence. Elles ne garantissent pas que le script de démarrage a terminé
ni que la connexion PostgreSQL fonctionne.

## 12. Les deux scripts : démarrage et connexion à la base

La distinction importante : **Terraform prépare un script, le système de l'EC2 l'exécute,
puis l'utilisateur lance un autre script pour se connecter à RDS**.

### 12.1 Trois moments différents

```text
Sur le poste, Terraform
   │ templatefile() remplace région et binôme
   ▼
Script user_data transmis à EC2
   │ au démarrage : installation + activation agent + création d'un fichier
   ▼
/home/ec2-user/connect-db.sh existe sur l'EC2
   │ quand l'utilisateur le lance : lecture SSM + exécution psql
   ▼
Session PostgreSQL vers RDS
```

Créer le fichier de connexion ne signifie pas ouvrir immédiatement une connexion
à RDS pendant le démarrage.

### 12.2 templatefile : préparer le texte avant de l'envoyer

L'appel de [main.tf](./bastion/main.tf) lit
[user_data.sh.tftpl](./bastion/user_data.sh.tftpl) :

```hcl
user_data = templatefile("${path.module}/user_data.sh.tftpl", {
  aws_region   = var.aws_region
  student_pair = var.student_pair
})
```

`path.module` pointe sur le dossier bastion. Le deuxième argument fournit les deux
variables accessibles dans le template : `aws_region` et `student_pair`.
Elles donnent, après rendu :

```bash
REGION="eu-west-3"
PREFIX="/lab6/db/student_21_8"
```

`templatefile` produit du texte. Il n'exécute pas Bash et n'appelle pas SSM.
Le suffixe `.tftpl` identifie un template, pas un script lancé directement par Terraform.
Voir [templatefile chez HashiCorp](https://developer.hashicorp.com/terraform/language/functions/templatefile).

### 12.3 Ce qui s'exécute au démarrage

Le début du [template réel](./bastion/user_data.sh.tftpl) contient :

```bash
#!/bin/bash
set -euo pipefail

dnf install -y postgresql15
systemctl enable --now amazon-ssm-agent
```

| Ligne | Explication |
|---|---|
| `#!/bin/bash` | Le script doit être interprété par Bash. |
| `set -e` | Arrête le script sur une erreur non gérée. |
| `set -u` | Signale l'utilisation d'une variable non définie. |
| `pipefail` | Signale aussi les erreurs à l'intérieur d'un pipeline. |
| `dnf install -y postgresql15` | Installe le client PostgreSQL 15 sans confirmation interactive. |
| `systemctl enable --now ...` | Active l'agent SSM au démarrage et le lance immédiatement. |

Le système est Amazon Linux 2023, donc le code utilise `dnf`, pas les instructions
`amazon-linux-extras` d'Amazon Linux 2.

Le client `psql` 15 n'est pas une deuxième base : il parle au serveur RDS 14.
Ce type d'usage, avec un client plus récent que le serveur, est prévu par
[la documentation psql](https://www.postgresql.org/docs/15/app-psql.html).

Le user data Linux est généralement exécuté avec les droits root lors du premier
démarrage. Le système peut encore finir sa préparation alors que Terraform a déjà
renvoyé l'IP. Modifier le template dans Git ne réexécute pas automatiquement le script
sur une machine déjà lancée.
Source : [fonctionnement du user data EC2](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html).

### 12.4 Le heredoc : écrire un script sans le lancer

Le template utilise :

```bash
cat <<'SCRIPT' > /home/ec2-user/connect-db.sh
# Corps du script de connexion présent dans le template
SCRIPT

chmod +x /home/ec2-user/connect-db.sh
chown ec2-user:ec2-user /home/ec2-user/connect-db.sh
```

Le texte entre `SCRIPT` et `SCRIPT` est écrit dans le fichier indiqué par `>`.
Le délimiteur est entre apostrophes dans `<<'SCRIPT'` :
**Bash ne remplace pas immédiatement** les `$DB_HOST`, `$PREFIX` ou `$(aws ...)`
du script écrit. Ces expressions seront interprétées quand le fichier sera lancé.

Cela ne bloque pas le rendu Terraform : Terraform a déjà remplacé ses variables
de template avant l'arrivée du texte sur l'EC2.

`chmod +x` rend le fichier exécutable. `chown` le donne à l'utilisateur `ec2-user`.
Ces commandes ne changent pas les permissions IAM ni les droits dans PostgreSQL.

### 12.5 Le script réellement créé sur l'EC2

Voici le contenu de connexion issu du template, **après remplacement** des deux valeurs
Terraform pour notre binôme :

```bash
#!/bin/bash
set -euo pipefail

REGION="eu-west-3"
PREFIX="/lab6/db/student_21_8"

DB_HOST=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/host" --query "Parameter.Value" --output text)
DB_PORT=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/port" --query "Parameter.Value" --output text)
DB_NAME=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/dbname" --query "Parameter.Value" --output text)
DB_USER=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/username" --query "Parameter.Value" --output text)
DB_PASS=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/password" --with-decryption --query "Parameter.Value" --output text)

PGPASSWORD="$DB_PASS" psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME"
```

Chaque lancement récupère les valeurs actuelles dans SSM.
Le mot de passe n'est donc ni inscrit dans le template, ni stocké en clair dans le
fichier généré ; il est lu en mémoire pendant l'exécution.

### 12.6 Décomposer une commande de lecture

```bash
DB_HOST=$(aws ssm get-parameter --region "$REGION" --name "$PREFIX/host" --query "Parameter.Value" --output text)
```

| Élément | Signification |
|---|---|
| `$(...)` | Exécute la commande et récupère sa sortie. |
| `aws ssm get-parameter` | Demande un paramètre à l'API AWS. |
| `--region "$REGION"` | Choisit la région contenant le paramètre. |
| `--name "$PREFIX/host"` | Construit le nom complet du paramètre. |
| `--query "Parameter.Value"` | Ne garde que le champ contenant la valeur. |
| `--output text` | Renvoie une chaîne plutôt qu'un document JSON. |
| `DB_HOST=...` | Conserve cette chaîne dans une variable Bash. |

Pour le mot de passe, `--with-decryption` demande la valeur déchiffrée, si l'identité
AWS en a le droit. La capturer dans une variable évite de l'afficher à l'écran.

### 12.7 Comment psql utilise ces valeurs

```bash
PGPASSWORD="$DB_PASS" psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME"
```

- `-h` : hôte, le DNS de RDS.
- `-p` : port, ici 5432.
- `-U` : utilisateur PostgreSQL.
- `-d` : base à ouvrir.
- `PGPASSWORD=...` : variable d'environnement fournie à cette commande `psql`.

Il ne s'agit pas de variables Terraform : elles sont évaluées par Bash sur l'EC2.
Le mot de passe ne figure pas comme argument explicite de la commande, mais il existe
dans l'environnement du processus. Ce n'est pas une disparition du secret ; PostgreSQL
explique les [limites de PGPASSWORD](https://www.postgresql.org/docs/current/libpq-envars.html).

Le script actuel n'indique pas explicitement `sslmode=require` ou `verify-full`.
Le comportement TLS dépend donc des réglages du client et du serveur ; il ne faut pas
attribuer au code une vérification de certificat qu'il n'exprime pas.
La commande psql `\conninfo` permet de voir la connexion réellement établie.

### 12.8 Qui remplace quelle variable ?

| Forme | Interprétée par | Moment | Exemple |
|---|---|---|---|
| `var.student_pair` | Terraform | Préparation de la configuration | Entrée déclarée dans les variables |
| `${student_pair}` dans le template | `templatefile` | Rendu du user data | Devient `student_21_8` |
| `$PREFIX` | Bash | Exécution du script de connexion | Chemin SSM |
| `$(aws ...)` | Bash / AWS CLI | Même exécution | Lit la valeur dans AWS |
| `DB_PASS` | Bash | Pendant la connexion | Contient temporairement le secret |

Si l'on écrit une expression Bash de type `${NOM}` dans un template Terraform,
elle entre en concurrence avec l'interpolation Terraform. L'écriture `$NOM`
utilisée ici évite ce conflit. Pour produire littéralement `${NOM}` dans le script
rendu, la syntaxe de template est `$${NOM}`. Le code courant ne nécessite pas cette forme.

## 13. State, backend S3 et outputs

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
la configuration du projet. Ce warning n'est pas une erreur de credentials.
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

### Les outputs du bastion

Dans [outputs.tf](./bastion/outputs.tf), deux valeurs viennent directement de l'EC2 :

```hcl
output "bastion_public_ip" {
  description = "Affiche l'IP publique du bastion"
  value       = aws_instance.bastion.public_ip
}

output "ssh_command" {
  description = "Commande SSH pour se connecter au bastion"
  value       = "ssh -i ${trimsuffix(var.ssh_public_key_path, ".pub")} ec2-user@${aws_instance.bastion.public_ip}"
}
```

`trimsuffix(..., ".pub")` enlève le suffixe de la clé publique pour déduire le chemin
de la clé privée. C'est une convention de nommage : cela ne crée ni ne vérifie la clé
privée, et suppose que les deux fichiers portent le même nom de base.

L'output `bastion_sg_id` expose l'ID utilisé côté réseau/RDS.
L'output `ssh_command` ne lance pas SSH : il fabrique une chaîne utile à l'utilisateur.

Ces outputs se lisent depuis [le dossier bastion](./bastion/), tandis que les outputs RDS
se lisent depuis [le dossier réseau](./network_rds/). Un `terraform output` lancé au
mauvais endroit consulte le mauvais state.

### Le state ne remplace pas un test de fonctionnement

Le state conserve ce que Terraform connaît des ressources.
Il n'est ni une sauvegarde SQL, ni la preuve que cloud-init a réussi.
`Apply complete` signifie que les opérations Terraform ont abouti ; le client PostgreSQL,
les permissions effectives et la session à RDS restent des comportements à observer.

## 14. Commandes de lecture, connexion et diagnostic

Les commandes ci-dessous sont une référence pour observer le système.
Elles ne constituent pas une suite obligatoire de déploiement.
Aucune n'est exécutée simplement parce qu'elle figure dans ce document.

### Où exécuter quoi ?

| Outil / commande | Emplacement | Ce qu'elle explique |
|---|---|---|
| `terraform output` | Dans l'un des dossiers racine Terraform | Les valeurs du state de ce dossier |
| `terraform validate` | Même dossier, après initialisation des providers | La cohérence de la configuration, pas la santé du service |
| `terraform plan` | Même dossier, credentials disponibles | Les différences entre le code, le state et les ressources lues |
| `aws sts get-caller-identity` | Poste ou bastion avec AWS CLI | L'identité AWS qui exécute les appels |
| `ssh ...` | Poste de l'utilisateur | Une session sur l'EC2 publique |
| `connect-db.sh` | Sur le bastion | Lit SSM avec son rôle puis lance psql |
| SQL / commandes psql | Dans la session PostgreSQL | Les tables, données et informations de connexion |

Le rôle IAM du bastion ne fournit pas les credentials au terminal local.
Inversement, le fichier `.env` local n'est pas chargé automatiquement sur l'EC2.

### Lire les outputs

Depuis [network_rds/](./network_rds/) :

```bash
terraform output -raw rds_address
terraform output rds_port
terraform output -raw rds_security_group_id
terraform output -raw ssm_parameter_prefix
```

Depuis [bastion/](./bastion/) :

```bash
terraform output bastion_sg_id
terraform output -raw bastion_public_ip
terraform output -raw ssh_command
```

Le workspace de référence est `default`. Les valeurs dépendent du state sélectionné ;
les outputs ne permettent pas de conclure que la dernière version du code a été appliquée.

### Utiliser le script déjà créé par le user data

Une fois connecté à l'EC2, la commande suivante lance le script décrit en section 12 :

```bash
/home/ec2-user/connect-db.sh
```

Le chemin absolu reste valable même si Session Manager ouvre une session avec un autre
utilisateur que `ec2-user`, sous réserve des permissions locales et AWS applicables.
L'accès à Session Manager ne remplace pas les identifiants PostgreSQL.

### Comprendre la session SQL

Dans psql, ces commandes montrent la connexion et les données, sans modifier la base :

```sql
SELECT current_database(), current_user;
SELECT version();
\conninfo
\dt
```

`SELECT` est une instruction SQL. Les commandes commençant par une barre oblique inverse,
comme `\dt`, sont interprétées par le client psql :
`\dt` liste les tables, `\conninfo` décrit la connexion et `\q` ferme la session.

Un exemple de manipulation de données, qui crée effectivement une table s'il est exécuté :

```sql
CREATE TABLE IF NOT EXISTS architecture_demo (
  id integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  message text NOT NULL
);

INSERT INTO architecture_demo (message) VALUES ('Donnée enregistrée dans RDS');
SELECT * FROM architecture_demo;
```

La table et ses lignes sont stockées côté RDS, pas dans la mémoire du bastion.
Fermer SSH ou psql ne les supprime pas. Supprimer la base RDS peut les supprimer :
la persistance entre deux sessions n'est pas une sauvegarde.

### Voir l'état de RDS sans exposer de secret

Depuis une identité AWS disposant des droits de lecture :

```bash
aws rds describe-db-instances \
  --region eu-west-3 \
  --db-instance-identifier student-21-8-lab6-db \
  --query 'DBInstances[0].{Status:DBInstanceStatus,Host:Endpoint.Address,Port:Endpoint.Port,Public:PubliclyAccessible,MultiAZ:MultiAZ,Version:EngineVersion}' \
  --output table
```

`available` indique l'état du service RDS. Ce n'est pas une validation des permissions
réseau ou SQL du bastion.

### Voir les noms et types SSM, pas leurs valeurs

```bash
aws ssm describe-parameters \
  --region eu-west-3 \
  --parameter-filters 'Key=Path,Option=Recursive,Values=/lab6/db/student_21_8' \
  --query 'Parameters[].{Name:Name,Type:Type}' \
  --output table
```

Cette commande liste les métadonnées. Le rôle du bastion est surtout prévu pour les
appels de lecture `GetParameter`, pas nécessairement pour `DescribeParameters` :
un refus sur cette commande de diagnostic ne prouve pas que le script ne peut pas lire
les paramètres nommés.

### Vérifier le démarrage du bastion

Sur l'EC2 :

```bash
cloud-init status
sudo tail -n 80 /var/log/cloud-init-output.log
systemctl status amazon-ssm-agent --no-pager
psql --version
```

Le journal explique une installation de client échouée ou un agent qui ne démarre pas.
L'existence de l'IP publique ne prouve pas la réussite de ces commandes initiales.

### Interpréter une erreur

| Symptôme | Niveau à examiner | Explication |
|---|---|---|
| Erreur credentials / IMDS sur le poste | Identité AWS locale | Terraform ou AWS CLI ne trouve pas de credentials exploitables. |
| Variable SSH demandée malgré un fichier de valeurs | Entrées Terraform | Le code attend `allowed_ssh_cidr`, au singulier. |
| SG / subnet introuvable | Datasources | Le nom, l'ID, le VPC ou la région ne correspond pas. |
| Warning DynamoDB déprécié | Backend | Avertissement de configuration, pas la cause automatique d'une erreur réseau. |
| SSH refuse la clé privée | Authentification SSH | Droits du fichier, clé correspondante ou utilisateur de l'AMI. |
| Timeout SSH | Réseau public | IP publique, route IGW, plage source, SG ou NACL. |
| `connect-db.sh` absent | Démarrage Linux | User data non terminé, en échec ou pas réexécuté après un changement. |
| SSM `AccessDenied` | IAM / KMS | Identité utilisée, rôle attaché et droits de lecture/déchiffrement. |
| `ParameterNotFound` | Configuration SSM | Nom exact du chemin ou région incorrecte. |
| Timeout PostgreSQL | Réseau privé / état RDS | Port 5432, source SG, SG attaché à l'EC2, routes ou NACL. |
| `password authentication failed` | Authentification PostgreSQL | Le serveur est joignable, mais l'utilisateur ou le mot de passe ne convient pas. |
| Session Manager indisponible | Gestion SSM | Agent, permissions de l'utilisateur/instance ou sortie HTTPS manquante. |

Une règle SG modifiée ne coupe pas nécessairement une connexion déjà suivie.
Une **nouvelle connexion** est plus utile pour comprendre l'effet d'un changement d'accès.
Un test TCP réussi ne prouve pas que le mot de passe est bon ; un ping sans réponse
ne prouve pas que PostgreSQL est bloqué.

## 15. Dépendances et limites de la configuration

### Le code souhaité et la réalité AWS sont deux choses distinctes

Ce guide décrit les fichiers du dépôt. La présence d'un bloc `resource` ne prouve
ni sa création, ni l'application de la dernière règle, ni la santé de l'application.
Les commandes de lecture, le plan et les journaux permettent d'observer ces différences.

Les derniers outputs réseau transmis pendant le projet contenaient notamment :

| Élément | Dernière valeur communiquée |
|---|---|
| VPC | `vpc-01542b251b56a19d2` |
| Subnet public | `subnet-047951d283d70978c` |
| Subnet privé a | `subnet-00e1f7271c8fd2b05` |
| Subnet privé b | `subnet-002b42f02b8767bd1` |
| SG RDS | `sg-06e356942c4c9fa14` |
| SG Bastion reçu | `sg-0f4746a5df9cef6b8` |
| Adresse RDS | `student-21-8-lab6-db.c7ssywii2rpq.eu-west-3.rds.amazonaws.com` |

Ces valeurs sont un repère, pas un inventaire AWS en temps réel.
La datasource, le state et les ressources actuelles sont les références après une recréation.

### Deux states, mais des dépendances croisées

```text
Configuration réseau/RDS
   ├── crée le subnet utilisé par l'EC2 Bastion
   ├── crée le SG RDS et les paramètres lus côté Bastion
   └── lit le SG Bastion pour autoriser PostgreSQL

Configuration bastion
   ├── crée le SG référencé côté RDS
   └── lit les ressources du réseau/RDS
```

Terraform ne calcule pas un graphe global entre ces deux states.
Le verrou de l'un ne verrouille pas l'autre.

Cela explique le besoin de coordination initiale : le SG RDS peut être créé sans entrée,
puis complété quand le SG Bastion existe. Le code courant décrit la situation reliée :
la datasource SG Bastion est inconditionnelle et attend cet objet existant.
Les datasources RDS et SSM côté bastion attendent elles aussi leurs objets existants.

### Pourquoi la suppression dépend de l'ordre

L'EC2 et ses interfaces occupent le subnet de A ; la référence entrante du SG RDS utilise
le SG de B. AWS empêche donc certaines suppressions tant que ces dépendances existent.

Conceptuellement, retirer les références croisées côté RDS permet ensuite de supprimer
le bastion, puis le réseau/RDS. Les lectures de datasources doivent également rester
cohérentes : un bloc qui recherche un objet déjà supprimé peut bloquer l'évaluation.

Ce n'est pas seulement une question de « quel dossier lancer en premier » :
il faut tenir compte des dépendances actuellement décrites dans les deux codes.
Supprimer une ressource du state avec `terraform state rm` ne la supprime pas dans AWS.

### Ce que cette architecture ne garantit pas

| Choix du code | Conséquence |
|---|---|
| Une EC2 Bastion, pas d'ASG | Pas de remplacement automatique du bastion par un groupe d'auto-scaling. |
| RDS simple AZ | Deux subnets disponibles, mais pas de secours multi-AZ activé. |
| Sauvegardes automatiques désactivées et pas de snapshot final | La suppression de RDS ne fournit pas de sauvegarde finale via ce code. |
| IP publique EC2 non réservée | Une adresse qui peut changer au cours de la vie de la machine. |
| AMI `most_recent` | La sélection peut évoluer lors d'un plan ultérieur. |
| Mot de passe Terraform | Présent dans le state réseau/RDS et temporairement en mémoire pendant la connexion. |
| Pas de rotation configurée | Lire SSM dynamiquement ne renouvelle pas automatiquement le mot de passe PostgreSQL. |
| Policy AWS SSM attachée en plus de la policy ciblée | Droits effectifs à analyser sur l'ensemble des policies, pas une seule. |
| Sorties bastion autorisées largement | Possibilité de joindre les services via Internet ; ce n'est pas un filtrage sortant fin. |
| Installation au démarrage | Nécessite les dépôts accessibles ; un user data en échec peut laisser une EC2 présente mais non prête. |

Ces points expliquent le fonctionnement réel des choix du projet ; ils ne changent
aucun des fichiers Terraform.

## 16. Liens utiles

### Dans le dépôt

- [Guide LAB5 pour comparer ALB, SG, ASG et réseau](../lab5/network/README.md).
- [Code réseau, RDS et SSM de Student A](./network_rds/main.tf).
- [Datasources de Student A](./network_rds/data.tf).
- [Variables de Student A](./network_rds/variables.tf).
- [Outputs de Student A](./network_rds/outputs.tf).
- [Backend et providers de Student A](./network_rds/providers.tf).
- [Code bastion de Student B](./bastion/main.tf).
- [Datasources du bastion](./bastion/data.tf).
- [Script de démarrage et modèle du script de connexion](./bastion/user_data.sh.tftpl).
- [Outputs du bastion](./bastion/outputs.tf).

### Consoles AWS — compte du projet et région eu-west-3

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
- [Rendu de templatefile — HashiCorp](https://developer.hashicorp.com/terraform/language/functions/templatefile).
- [User data Linux EC2 — AWS](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/user-data.html).
- [Policy AmazonSSMManagedInstanceCore — AWS](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AmazonSSMManagedInstanceCore.html).
- [Client psql 15 — PostgreSQL](https://www.postgresql.org/docs/15/app-psql.html).

À retenir : **routes = chemin ; SG = accès réseau ; IAM = droits AWS ;
identifiants PostgreSQL = accès à la base ; state = mémoire de Terraform.**
