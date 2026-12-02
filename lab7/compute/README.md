# LAB7 — Ma partie : EC2 et accès S3 (Student Y, étudiant 21)

Ce guide explique ma partie : les informations reçues du collègue, les fichiers Terraform,
les datasources du réseau et de l'image système, puis le rôle IAM, ses permissions S3/SSM
et leur association à l'EC2 avec son Security Group.
Le [README général](../README.md) décrit le projet complet du binôme.

Le rôle IAM et sa policy S3 ont été déployés d'après ton retour.
L'attachement des permissions SSM et l'instance profile ont également été appliqués d'après ton retour.
Le Security Group et l'EC2 sont maintenant déclarés ; leur déploiement reste à effectuer.
Cette configuration ne crée toujours aucun bucket ni aucun réseau.

## 1. Le but de ma partie

Mon collègue, étudiant 8, crée le bucket de fichiers du LAB7.
Ma future EC2 devra pouvoir lire et écrire dans `shared/`, sans pouvoir supprimer de
fichiers ni accéder à `restricted/`. La connexion à la machine utilisera Session Manager.

```text
Préparé dans ce dossier
├── Backend Terraform séparé
├── Variables de configuration
├── Recherche de l'AMI Amazon Linux 2023
├── Lecture du VPC par défaut, d'un subnet et de sa table de routage
├── Rôle IAM de la future EC2 et sa trust policy
├── Policy S3 limitée à shared/
├── Attachement des permissions SSM
├── Instance profile contenant le rôle
├── Security Group sans entrée (à appliquer)
└── EC2 avec IP publique et agent SSM (à appliquer)

Après déploiement
└── Connexion et tests S3 à vérifier depuis la machine
```

Le LAB6 n'est pas utilisé : ni son bastion, ni ses subnets, ni son rôle IAM.
L'objectif est de pouvoir le supprimer sans casser cette configuration.

## 2. Les informations reçues : le bucket de fichiers

Mon collègue transmet les outputs `bucket_name` et `bucket_arn` de sa configuration S3.

| Information | Valeur transmise par Student X | Pourquoi je la garde |
|---|---|---|
| `bucket_name` | `student-21-8-lab7-storage-63d3aa65` | Pour identifier le stockage et construire les commandes S3 |
| `bucket_arn` | `arn:aws:s3:::student-21-8-lab7-storage-63d3aa65` | Pour cibler précisément les permissions IAM |

Un **ARN** est l'identifiant complet d'une ressource AWS.
Ces valeurs sont renseignées dans [terraform.tfvars](./terraform.tfvars), chargé
automatiquement par Terraform et ignoré par Git. Leur enregistrement ne vérifie pas
à lui seul l'existence ni les permissions du bucket dans AWS.

**Deux buckets à ne pas confondre :**

- `terraform-state-w9e85` : stockage déjà existant des states Terraform ; ce n'est pas
  le bucket auquel on donnera accès à l'EC2.
- Le nouveau bucket LAB7 du collègue : stockage des fichiers `shared/` et `restricted/`.

Dans [variables.tf](./variables.tf), les entrées sont déclarées ainsi :

```hcl
variable "bucket_name" {
  description = "Nom du bucket LAB7 fourni par Student X, pas le bucket du backend."
  type        = string
  nullable    = false
}
```

`bucket_arn` suit le même principe. Sans valeur par défaut, ces deux entrées sont
obligatoires ; `nullable = false` interdit une valeur nulle. Le fichier
[terraform.tfvars](./terraform.tfvars) fournit les informations reçues.
La policy IAM utilise l'ARN pour viser le bon bucket.

## 3. Les fichiers et leur rôle

```text
compute/
├── README.md                   Explications de ma partie
├── providers.tf                Provider AWS et backend S3
├── variables.tf                Région, binôme, bucket et taille future de l'EC2
├── data.tf                     Lectures AMI, VPC, subnets et table de routage
├── main.tf                     IAM, permissions, profil, Security Group et EC2
├── outputs.tf                  IDs, IP publique et commande Session Manager
├── terraform.tfvars.example    Exemple de valeurs à personnaliser
└── terraform.tfvars            Valeurs réelles locales, ignorées par Git
```

Terraform charge ensemble tous les fichiers `.tf` du dossier courant.
Le nom du fichier organise le code : il ne décide pas de son ordre d'exécution.

- [providers.tf](./providers.tf) explique à Terraform comment utiliser AWS et conserver son state.
- [variables.tf](./variables.tf) définit les entrées configurables.
- [data.tf](./data.tf) lit ce qui existe dans AWS, sans le créer.
- [main.tf](./main.tf) déclare IAM, le Security Group et l'EC2 associée au profil.
- [outputs.tf](./outputs.tf) expose les résultats des lectures.
- [terraform.tfvars.example](./terraform.tfvars.example) montre comment fournir les valeurs.

## 4. Le provider et le backend : deux rôles différents

### Le provider AWS

Extrait de [providers.tf](./providers.tf) :

```hcl
required_providers {
  aws = {
    source  = "hashicorp/aws"
    version = "~> 6.0"
  }
}
```

Le provider est le **connecteur** entre Terraform et l'API AWS.
La contrainte accepte les versions 6.x du provider, sans passer automatiquement à 7.x.
Ce n'est pas la version de Linux ni celle d'une instance EC2.

```hcl
provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Pair = var.student_pair
      Lab  = "lab7"
    }
  }
}
```

La région par défaut est `eu-west-3`. Les tags permettront d'identifier les futures
ressources qui prennent en charge ces tags. Déclarer ces tags ne modifie pas les objets
lus par les datasources.

### Le backend S3

```hcl
backend "s3" {
  bucket         = "terraform-state-w9e85"
  key            = "global/s3/student_21_8/compute.tfstate"
  region         = "eu-west-3"
  dynamodb_table = "terraform-up-and-running-locks"
  encrypt        = true
}
```

Le **state** est le carnet de Terraform : il mémorise les objets gérés et leurs valeurs.
Le backend indique où conserver ce carnet.

- `bucket` : bucket existant où conserver le state.
- `key` : chemin de mon state, différent de `storage.tfstate` du collègue.
- `region` : région du backend, fixée conformément au projet.
- `dynamodb_table` : table existante utilisée pour le verrouillage.
- `encrypt` : demande le chiffrement du state dans S3.

**Cette déclaration ne crée pas de bucket ni de table DynamoDB.**
Les opérations Terraform peuvent en revanche écrire le state et un verrou dans ce backend.

Le workspace demandé est `default` : la clé est utilisée directement, sans préfixe
de workspace supplémentaire.
Le warning de dépréciation de `dynamodb_table` est connu ; on conserve ici la configuration
du projet. Ce warning n'est pas une erreur de credentials.

## 5. Variables et fichier de valeurs

Extrait de [variables.tf](./variables.tf) :

```hcl
variable "aws_region" {
  description = "Région dans laquelle rechercher le réseau et l'AMI."
  type        = string
  default     = "eu-west-3"
}
```

- `variable` déclare une entrée.
- `type = string` indique qu'elle contient du texte.
- `default` est la valeur utilisée si aucune autre n'est fournie.
- `var.aws_region` permet d'utiliser cette valeur dans le code.

Les autres valeurs sont le binôme `student_21_8`, la taille future `t3.micro`,
et les deux informations du bucket.
**Une variable `instance_type` ne crée pas une instance à elle seule.**

Le [fichier d'exemple](./terraform.tfvars.example) n'est pas chargé automatiquement.
Le fichier [terraform.tfvars](./terraform.tfvars) de ce dossier est chargé automatiquement ; un autre nom nécessite
`terraform plan -var-file="nom.tfvars"`.

Valeurs actuellement renseignées :

```hcl
aws_region    = "eu-west-3"
student_pair  = "student_21_8"
instance_type = "t3.micro"
bucket_name   = "student-21-8-lab7-storage-63d3aa65"
bucket_arn    = "arn:aws:s3:::student-21-8-lab7-storage-63d3aa65"
```

Ces variables configurent le projet, pas l'authentification AWS.
Les clés AWS restent dans le profil ou l'environnement du terminal, pas dans ces fichiers.

## 6. Les datasources : lire plutôt que créer

Tous les blocs de [data.tf](./data.tf) commencent par `data`, et non `resource`.

> Une datasource demande à AWS de retrouver un objet existant et d'en donner les propriétés.

### 6.1 Retrouver l'image Amazon Linux 2023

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

  filter {
    name   = "state"
    values = ["available"]
  }
}
```

Une **AMI** est un modèle de système utilisé pour lancer une EC2.
Cette recherche sélectionne une image Amazon Linux 2023, publiée par Amazon,
en architecture x86_64 et disponible dans la région choisie.

`most_recent = true` prend la plus récente parmi les correspondances.
Son ID sera accessible avec `data.aws_ami.al2023.id`.
**Lire une AMI ne lance pas d'EC2.**
La sélection pourra évoluer si Amazon publie une nouvelle image.

### 6.2 Retrouver le VPC par défaut

```hcl
data "aws_vpc" "default" {
  default = true
}
```

Cela signifie : « retrouve le VPC par défaut de ce compte dans cette région ».
Ce n'est pas le VPC `Lab5-6` recherché par son nom dans le LAB6.

Un **VPC** est le grand réseau dans lequel l'EC2 sera placée.
S'il n'existe plus de VPC par défaut, Terraform échoue : il n'en crée pas silencieusement
un autre et ne réutilise pas celui du LAB6.

### 6.3 Retrouver ses subnets par défaut

```hcl
data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }

  lifecycle {
    postcondition {
      condition     = length(self.ids) > 0
      error_message = "Aucun subnet par défaut trouvé dans ce VPC. Aucun réseau ne sera créé automatiquement."
    }
  }
}
```

Un **subnet** est une portion du VPC située dans une zone de disponibilité (**AZ**).
Le premier filtre limite la recherche à notre VPC ; le second sélectionne les subnets
désignés comme subnets par défaut de leurs AZ.

La `postcondition` est une vérification **après la lecture AWS** :
`self.ids` est la liste trouvée, et `length(...) > 0` vérifie qu'elle n'est pas vide.
Si elle est vide, le message explique ce qui manque. Ce bloc ne répare pas le réseau.

### 6.4 Choisir un subnet de manière stable

```hcl
data "aws_subnet" "public" {
  id = sort(data.aws_subnets.default.ids)[0]
}
```

- `aws_subnets` a donné une liste d'IDs.
- `sort(...)` trie les IDs pour que le choix ne dépende pas de l'ordre renvoyé par AWS.
- `[0]` prend le premier ID de cette liste triée.
- `aws_subnet` lit ensuite les détails de ce subnet, dont son AZ.

**Le nom Terraform `public` ne rend pas le subnet public.** Il faut examiner sa route.
Le code vérifie le premier subnet sélectionné ; il ne teste pas successivement tous les
subnets pour en choisir un autre si le premier a été modifié.

### 6.5 Vérifier sa sortie Internet

Un subnet par défaut est normalement public, mais sa configuration peut avoir été modifiée.
On lit donc sa table de routage effective. Il existe deux cas :

- **Association explicite** : une table est directement associée au subnet.
- **Association implicite** : sans association explicite, le subnet utilise la table
  principale du VPC.

Le filtre `subnet_id` de la datasource `aws_route_table` recherche une association
explicite ; il ne revient pas automatiquement à la table principale. Cela expliquait
l'erreur `no matching Route Table found` avec le code initial.
La configuration traite maintenant les deux cas :

```hcl
data "aws_route_tables" "subnet" {
  vpc_id = data.aws_vpc.default.id

  filter {
    name   = "association.subnet-id"
    values = [data.aws_subnet.public.id]
  }
}

data "aws_route_table" "public" {
  route_table_id = length(data.aws_route_tables.subnet.ids) > 0 ? one(data.aws_route_tables.subnet.ids) : data.aws_vpc.default.main_route_table_id

  lifecycle {
    postcondition {
      condition = anytrue([
        for route in self.routes :
        route.cidr_block == "0.0.0.0/0" && can(regex("^igw-", route.gateway_id))
      ])
      error_message = "Le subnet sélectionné n'a pas de route IPv4 par défaut vers une Internet Gateway. Il ne convient pas à l'architecture publique prévue."
    }
  }
}
```

`aws_route_tables` renvoie une liste, qui peut être vide. La condition se lit :
« si une table est explicitement associée, prendre son ID ; sinon, prendre l'ID de
la table principale du VPC ». `one(...)` récupère l'unique ID d'une liste contenant
un seul élément. Le bloc suivant lit les routes de la table choisie.

La vérification cherche une route de cette forme :

```text
Destination 0.0.0.0/0 → Internet Gateway igw-...
```

- `self.routes` : routes de la table lue.
- `for route in ...` : examine chacune d'elles.
- `&&` : les deux conditions doivent être vraies pour une même route.
- `0.0.0.0/0` : destination IPv4 par défaut.
- `regex("^igw-", ...)` : vérifie que la cible commence par `igw-`, préfixe des IGW.
- `can(...)` : renvoie faux au lieu d'échouer si la cible n'est pas une IGW ou est absente.
- `anytrue(...)` : au moins une route doit correspondre.

Une **Internet Gateway** est la passerelle reliant le VPC à Internet.
Une **route table** indique par où envoyer les paquets réseau.
La sélection explicite ou principale permet de contrôler la table réellement applicable
au subnet, sans changer l'association du subnet.

Si la route manque, Terraform s'arrête avec un message. Il ne crée ni ne modifie de route.
Ce contrôle vérifie un prérequis, pas toute la connectivité future : les SG, les NACL,
l'IP publique de l'EC2 et d'éventuelles restrictions du compte jouent aussi un rôle.

Voir les [explications AWS sur les subnets par défaut](https://docs.aws.amazon.com/vpc/latest/userguide/default-subnet.html).

## 7. Outputs : voir ce que Terraform a trouvé

Extrait de [outputs.tf](./outputs.tf) :

```hcl
output "public_subnet_id" {
  description = "Subnet existant sélectionné pour la future EC2."
  value       = data.aws_subnet.public.id
}
```

L'output récupère une propriété de la datasource. Il ne crée pas le subnet.

| Output | Résultat exposé |
|---|---|
| `iam_role_arn` | ARN du rôle IAM, connu après sa création |
| `ami_id` | ID de l'image Linux sélectionnée |
| `vpc_id` | ID du VPC par défaut |
| `public_subnet_id` | ID du subnet choisi |
| `public_subnet_az` | Sa zone de disponibilité |
| `public_route_table_id` | ID de sa table de routage |

Le `plan` montre les valeurs prévues. Elles sont consultables avec `terraform output`
après leur enregistrement dans le state par un `apply` réussi.

## 8. Le rôle IAM : l'identité de la future EC2

Un **rôle IAM** est une identité AWS qu'un service peut utiliser. L'EC2 utilisera ce rôle
pour obtenir des credentials temporaires, plutôt que des clés permanentes copiées sur son disque.

Le [code de main.tf](./main.tf) est :

```hcl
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
```

### Décomposer le bloc

| Élément | Explication simple |
|---|---|
| `resource "aws_iam_role" "ec2"` | Terraform doit gérer un rôle ; `ec2` est son nom local dans le code. |
| `name` | Nom du rôle dans AWS, distinct du nom local Terraform. |
| `assume_role_policy` | Relation de confiance : qui est autorisé à utiliser cette identité ? |
| `jsonencode(...)` | Transforme l'objet Terraform en JSON, le format attendu par IAM. |
| `Version = "2012-10-17"` | Version du langage de policy IAM ; ce n'est pas une date d'expiration. |
| `Statement = [...]` | Liste des déclarations de la policy ; ici, une seule. |
| `Effect = "Allow"` | La déclaration autorise l'action indiquée. |
| `Action = "sts:AssumeRole"` | Autorise l'utilisation du rôle, dite « assumer le rôle ». |
| `Principal.Service = "ec2.amazonaws.com"` | Le service EC2 est l'acteur auquel on fait confiance. |
| `tags` | Étiquette lisible, complétée par les tags Pair et Lab du provider. |

Cette trust policy dit : **« EC2 peut utiliser ce rôle »**.
Elle ne dit pas : « EC2 peut lire mon bucket ».
La déclaration de confiance ne garantit pas non plus qu'un utilisateur AWS puisse
attacher ce rôle à n'importe quelle EC2 : les permissions de déploiement restent distinctes.

### Identité et permissions ne sont pas la même chose

```text
Rôle IAM
└── Trust policy : EC2 est autorisé à utiliser ce rôle

Ajouté au code
├── Policy S3 : ce que le rôle peut faire dans shared/
├── Policy SSM : les fonctions de gestion Session Manager
└── Instance profile : conteneur du rôle pour EC2

Également déclaré dans le code
└── EC2 : machine associée au profil, à déployer
```

Analogie : on prépare un badge et on précise qu'il peut être porté par EC2.
La policy S3 ci-dessous ajoute au badge les droits d'ouvrir certaines portes S3.

**Créer le rôle seul ne crée pas d'EC2 et ne l'associe à aucune machine.** C'est le bloc
`aws_instance.ec2`, expliqué plus bas, qui référence l'instance profile.
La trust policy ne donne pas les permissions S3 : c'est une autre policy, expliquée ci-dessous.

L'output `iam_role_arn` affiche son identifiant complet après un apply réussi :

```hcl
output "iam_role_arn" {
  description = "ARN du rôle de la future EC2, auquel est attachée la policy S3 shared."
  value       = aws_iam_role.ec2.arn
}
```

L'ARN n'est pas une clé secrète : c'est un identifiant. Le connaître ne donne pas
automatiquement le droit d'utiliser le rôle.

## 9. La policy S3 : quelles portes le badge peut-il ouvrir ?

Dans [main.tf](./main.tf), `aws_iam_role_policy.s3_shared` attache des permissions
directement au rôle. C'est une **policy inline**, propre à ce rôle.

```hcl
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
}
```

### Premier bloc : lister les fichiers, mais seulement sous shared/

`ListBucket` demande au bucket la liste de ses objets. Il vise donc **l'ARN du bucket**,
sans `/shared/*`. La condition `s3:prefix` limite les demandes autorisées : elles doivent
porter sur `shared/` ou un préfixe commençant par `shared/`.
`StringLike` compare du texte avec un joker ; `*` signifie « n'importe quelle suite ».
Le `/` évite notamment d'autoriser un préfixe comme `shared-secret/`.

Exemple depuis la future EC2 : `aws s3 ls s3://NOM_DU_BUCKET/shared/` sera autorisé
par cette policy, mais le listage de la racine du bucket ne le sera pas.
`Sid` est simplement le nom lisible de la déclaration, pas une permission.

### Deuxième bloc : lire et écrire les objets

- `GetObject` : télécharger ou lire un fichier.
- `PutObject` : déposer un fichier, ou réécrire un fichier existant.
- `Resource = "${var.bucket_arn}/shared/*"` : ces actions ne concernent que les objets
  dont la clé commence par `shared/` dans ce bucket précis.

S3 n'a pas de vrais dossiers : `shared/test.txt` est une clé d'objet, dont `shared/`
est le préfixe. L'interface l'affiche comme un dossier pour faciliter la navigation.

**Pourquoi deux déclarations ?** Lister concerne le bucket ; lire et écrire concernent
ses objets. Ce ne sont pas les mêmes ARN ni les mêmes actions.
Voir l'[exemple officiel AWS de permissions par préfixe](https://docs.aws.amazon.com/AmazonS3/latest/userguide/walkthrough1.html).

### Ce que cette policy n'autorise pas

Elle n'accorde ni `DeleteObject`, ni `DeleteObjectVersion`, ni accès à `restricted/`.
Sans autre autorisation, ces demandes sont refusées : c'est le refus implicite.
Ce n'est pas un `Deny` explicite : si d'autres policies accordaient ces droits plus tard,
il faudrait réexaminer l'ensemble des permissions. Un refus explicite applicable reste prioritaire.

Attention : **pas de suppression ne veut pas dire pas de modification**.
`PutObject` permet de remplacer le contenu d'une clé ; avec le versioning activé par
le collègue, cela crée normalement une nouvelle version. Ce n'est pas un accès « ajout seulement ».

### Les liens entre les blocs

```text
bucket_arn dans terraform.tfvars
   └── var.bucket_arn → ressources S3 visées par la policy

aws_iam_role.ec2.name
   └── role = ... → policy attachée à notre rôle
                     └── instance profile → EC2 (déclarée, à déployer)
```

Terraform comprend la dépendance grâce à `role = aws_iam_role.ec2.name` : le rôle doit
exister avant l'attachement. Aucune clé AWS n'est copiée dans une machine.
Ces permissions ne changent pas celles de ton utilisateur personnel.

Le code ajoute aussi cette sécurité de configuration :

```hcl
lifecycle {
  precondition {
    condition     = var.bucket_arn == "arn:aws:s3:::${var.bucket_name}"
    error_message = "bucket_arn doit être l'ARN du bucket indiqué par bucket_name, sans préfixe ni chemin supplémentaire."
  }
}
```

Elle vérifie que le nom et l'ARN désignent le même bucket. Elle ne contacte pas S3 pour
vérifier son existence. La policy **ne crée aucun bucket, ne transfère aucun fichier et
ne modifie pas la bucket policy du collègue**. Les tests effectifs attendront l'EC2.

## 10. Session Manager et instance profile : préparer l'accès à la future EC2

### Pourquoi Session Manager ?

**SSM** est l'abréviation historique de Systems Manager, le service de gestion AWS.
**Session Manager** est sa fonction de connexion à une machine : on obtient un terminal
sans clé SSH et sans ouvrir de port SSH entrant. **IAM** signifie Identity and Access
Management : c'est le système de gestion des identités et permissions AWS.

Dans la future EC2, un programme appelé **SSM Agent** initiera une connexion sortante
vers AWS. Ce n'est pas AWS qui entrera par le port 22 de la machine.

### Premier ajout : autoriser l'agent à communiquer avec AWS

Code de [main.tf](./main.tf) :

```hcl
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}
```

- `aws_iam_role_policy_attachment` attache une policy existante à un rôle.
- `role` référence le même rôle que la policy S3 : on n'en crée pas un deuxième.
- `policy_arn` identifie une policy gérée par AWS, déjà existante. Terraform crée
  **l'attachement**, pas cette policy. AWS peut mettre à jour son contenu.
- `AmazonSSMManagedInstanceCore` donne les permissions de base de gestion Systems Manager,
  dont celles nécessaires à l'agent pour Session Manager. Ce n'est pas une policy S3
  et ce n'est pas la policy administrateur `AmazonSSMFullAccess`.

La [documentation AWS sur les permissions de l'instance](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-getting-started-instance-profile.html)
décrit ce rôle de `AmazonSSMManagedInstanceCore`.

**Attention à distinguer deux identités :** le rôle de l'EC2 permet à son agent de
communiquer avec AWS. Ton utilisateur AWS doit, séparément, avoir l'autorisation
d'ouvrir une session. Cet ajout ne modifie pas les permissions de ton utilisateur.

### Deuxième ajout : le conteneur du rôle pour EC2

```hcl
resource "aws_iam_instance_profile" "ec2" {
  name = "student-21-8-lab7-ec2-profile"
  role = aws_iam_role.ec2.name
}
```

Un **instance profile** est le conteneur qui permet de présenter le rôle IAM à une EC2.
Analogie : le rôle est le badge, ses policies sont les portes autorisées, et le profil
est le porte-badge prévu pour la machine.

`name` nomme le profil ; `role` indique quel rôle il contient. La référence au rôle
crée automatiquement la dépendance Terraform : le rôle doit exister avant le profil.
Il n'est pas nécessaire que les policies soient attachées pour créer le profil ;
avant de lancer et tester la future EC2, on vérifiera que tous les attachements sont prêts.

```text
EC2 (déclarée, à déployer)
   └── Instance profile : student-21-8-lab7-ec2-profile
         └── Rôle : student-21-8-lab7-ec2-role
               ├── Trust policy : EC2 peut utiliser le rôle
               ├── Policy inline S3 : accès limité à shared/
               └── Policy AWS SSM : communication de l'agent avec Systems Manager
```

Le profil ne contient pas de clés personnelles à copier. Une EC2 correctement associée
au rôle pourra recevoir des credentials temporaires, renouvelés automatiquement.
**Créer le profil ne crée aucune EC2 et ne l'associe pas automatiquement à une machine.**

Le nouvel output dans [outputs.tf](./outputs.tf) expose son nom :

```hcl
output "instance_profile_name" {
  description = "Nom du profil IAM à associer à la future EC2."
  value       = aws_iam_instance_profile.ec2.name
}
```

### Ce qu'il faudra encore pour se connecter

Ces deux ressources préparent l'identité ; elles ne suffisent pas à ouvrir un terminal.
Il faudra créer l'EC2 avec ce profil, vérifier que SSM Agent fonctionne et que la machine
peut joindre les services SSM en HTTPS sortant (port 443), avec une résolution DNS fonctionnelle.
Dans notre architecture publique prévue, cela nécessitera notamment une IP publique,
une route vers l'Internet Gateway et des règles réseau adaptées. Aucun port entrant SSH
n'est nécessaire pour Session Manager. Ces éléments sont déclarés dans la section suivante,
mais la connexion réelle ne pourra être vérifiée qu'après déploiement.

## 11. Le Security Group et l'EC2 : la machine qui utilisera le rôle

### Architecture et trajet d'une connexion

```text
Ton navigateur / AWS CLI (identité personnelle autorisée)
        │ ouverture de session
        ▼
AWS Systems Manager ◄──── connexion HTTPS sortante de SSM Agent
                                         │
VPC par défaut existant                   │
└── Subnet public existant                │
    └── EC2 t3.micro + IP publique ────────┘
        ├── SG : aucune entrée, sorties IPv4 autorisées
        ├── Disque système chiffré de 8 Gio
        └── Instance profile → rôle IAM
             ├── SSM : communication de l'agent
             └── S3 : lister / lire / écrire dans shared/
                       │ HTTPS sortant via l'Internet Gateway
                       ▼
                 Bucket LAB7 du collègue
```

Le bucket S3 est un service AWS, pas une machine installée dans notre subnet.
L'IP publique sert ici à joindre les services AWS via Internet. Elle ne signifie pas
que quelqu'un peut entrer dans la machine : le Security Group bloque les connexions
entrantes non sollicitées. Une IP publique AWS et une EC2 peuvent générer des frais.

### Le Security Group : un pare-feu autour de la machine

Code de [main.tf](./main.tf), hors tags :

```hcl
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
}
```

- `vpc_id` place le SG dans le même VPC que le subnet sélectionné.
- `ingress = []` impose une liste vide de règles entrantes : pas de port 22, 80 ou 443 ouvert.
- `egress` décrit les sorties ; `protocol = "-1"` signifie tous les protocoles.
  Avec ce protocole, les deux valeurs de ports `0` ne limitent pas les sorties au port zéro.
- `0.0.0.0/0` représente toutes les destinations IPv4. C'est le choix simple du lab
  pour joindre SSM, S3 et les dépôts de paquets ; ce n'est pas une restriction aux seuls services AWS.

Un SG est **stateful** : les réponses à une connexion sortante autorisée peuvent revenir
sans ajouter une règle entrante. Une route indique où aller ; le SG indique quel trafic
est autorisé. Il faut les deux, ainsi que des ACL réseau compatibles.

### L'EC2 : relier les éléments déjà préparés

Extrait de [main.tf](./main.tf) :

```hcl
resource "aws_instance" "ec2" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnet.public.id
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.ec2.id]
  iam_instance_profile        = aws_iam_instance_profile.ec2.name
  # Suite du bloc expliquée ci-dessous.
}
```

| Attribut | À quoi il sert |
|---|---|
| `ami` | Utilise l'image Amazon Linux 2023 trouvée par la datasource. |
| `instance_type` | Utilise la variable, par défaut `t3.micro`. |
| `subnet_id` | Place la machine dans le subnet existant, sans recréer de réseau. |
| `associate_public_ip_address` | Demande une IP publique pour sortir via l'Internet Gateway. Ce n'est pas une Elastic IP fixe. |
| `vpc_security_group_ids` | Associe notre nouveau pare-feu à l'EC2. |
| `iam_instance_profile` | Associe le profil contenant notre rôle IAM à la machine. |

Il n'y a pas de `key_name` : aucune clé SSH n'est associée, car on utilise Session Manager.
Une référence `data...` lit l'existant ; une référence `aws_security_group...` ou
`aws_iam_instance_profile...` relie une ressource gérée dans notre state.

### Métadonnées et disque

```hcl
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
```

**IMDS** signifie Instance Metadata Service : un service local de l'EC2 qui fournit
notamment les credentials temporaires du rôle. `http_tokens = "required"` impose
la version IMDSv2, avec jeton, plutôt que l'ancienne méthode sans jeton.
Les outils AWS compatibles gèrent cette récupération automatiquement : pas d'`aws configure`
avec des clés personnelles sur la machine.

Le disque système est un volume **EBS** (Elastic Block Store) `gp3`, de 8 Gio, chiffré.
Il sera supprimé avec la machine : ne pas y conserver l'unique copie de données importantes.
Cela ne supprime pas les fichiers du bucket du collègue.

### User data : préparer les outils au premier démarrage

```hcl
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

user_data_replace_on_change = true
```

`<<-EOF ... EOF` est une chaîne multiligne Terraform, transmise comme script de démarrage.
Cloud-init l'exécute en tant que root au premier démarrage ; on n'a pas besoin de `sudo`.
`set -euo pipefail` arrête le script en cas d'erreur, notamment si un paquet ne peut pas être installé.
`rpm -q` vérifie la présence de l'agent ; `dnf install -y` installe sans confirmation
seulement si nécessaire. `systemctl enable --now` démarre l'agent et active son lancement
aux prochains démarrages. `command -v aws` vérifie la présence de l'AWS CLI.

L'agent est généralement préinstallé dans les images Amazon Linux fournies par AWS ;
le script prévoit tout de même son absence. Voir la
[documentation AWS sur l'agent Amazon Linux](https://docs.aws.amazon.com/systems-manager/latest/userguide/agent-install-al2.html).
Le script ne copie aucun secret et ne transfère aucun fichier dans S3.

**Attention :** `user_data_replace_on_change = true` demande de remplacer l'EC2 si le script
change. Terraform affichera alors une destruction/recréation, à vérifier avant de confirmer.
De même, `most_recent = true` dans la datasource AMI peut sélectionner une nouvelle image
à un prochain plan et conduire au remplacement de l'EC2.

### Pourquoi depends_on ?

```hcl
depends_on = [
  aws_iam_role_policy.s3_shared,
  aws_iam_role_policy_attachment.ssm,
  data.aws_route_table.public
]
```

Les références du bloc EC2 suffisent pour attendre le SG et le profil. Elles ne disent
pas d'attendre les policies attachées au rôle : on ajoute ces dépendances explicitement,
ainsi que la vérification de la route Internet. Cela ordonne Terraform, mais n'élimine
pas les délais de propagation IAM ni le temps d'enregistrement de l'agent dans SSM.

### Les nouveaux outputs

[outputs.tf](./outputs.tf) expose l'ID de l'EC2, son IP publique, l'ID du SG et une commande
`aws ssm start-session`. Ces valeurs seront enregistrées après l'apply. La commande affichée
ne s'exécute pas toute seule et sa présence ne prouve pas encore que SSM est prêt.
Pour l'utiliser localement, il faut AWS CLI, le plugin Session Manager et les permissions
utilisateur adéquates ; la console AWS propose aussi un accès par navigateur.

## 12. Commandes pour vérifier la préparation

Depuis ton terminal avec des credentials AWS valides :

```bash
cd /home/micka/cloud/ima-s9-cloud-lab/lab7/compute

# Vérifier l'identité utilisée, sans afficher de clé AWS.
aws sts get-caller-identity

# Préparer le backend et le provider.
terraform init

# Le workspace attendu est default.
terraform workspace show

# Contrôles locaux, puis lectures réelles dans AWS.
terraform fmt -check
terraform validate
terraform plan
```

Terraform ne charge pas automatiquement un `.env`. Si tu utilises toujours le fichier
de credentials local des précédents labs, charge-le dans ce même terminal :

```bash
set -a
source ../../../SOLUTIONS-CLOUDS/LAB3.5/.env
set +a
```

Ce chemin est propre à cette machine ; ailleurs, utiliser son profil ou sa méthode AWS
habituelle. Un fichier à sourcer doit être un fichier de confiance : son contenu est exécuté
par le shell. Ne jamais afficher ni envoyer ses clés.

**Résultat attendu après l'application de toute la partie IAM : 2 ressources à ajouter,
0 à modifier, 0 à supprimer** :

- `aws_security_group.ec2` : pare-feu sans règle entrante.
- `aws_instance.ec2` : EC2 dédiée avec profil IAM et agent SSM.

Les nouveaux outputs ne sont pas des ressources AWS supplémentaires.
Si ces deux ressources ont déjà été appliquées et que
rien n'a changé, aucun ajout n'est attendu.
Une erreur de VPC, de subnet ou de route est un prérequis manquant, pas une invitation
à recréer automatiquement le réseau.

Il n'est pas nécessaire de lancer `apply` pour examiner le résultat du `plan`.
Après vérification du plan, `terraform apply` créera le Security Group et l'EC2.
Aucun `apply` n'a été exécuté par l'assistant pour cet ajout.
Un apply réussi ne garantit pas que le script a terminé : cloud-init et SSM peuvent
encore travailler après la création AWS. On vérifiera ensuite la connexion et les accès S3.

`terraform validate` vérifie la structure et les types du code. Seul un `plan` avec
accès AWS permet de vérifier que le VPC, les subnets et la route existent réellement.

## 13. Où s'arrête cette préparation ?

| Élément | Situation |
|---|---|
| Informations du bucket de Student X | Reçues et renseignées dans le fichier local terraform.tfvars |
| Dossier, backend et variables | Préparés |
| Datasources AMI et réseau | Lectures réussies dans le plan transmis |
| Outputs de diagnostic | Préparés |
| Rôle IAM et sa trust policy | Appliqués d'après ton retour |
| Policy S3 | Appliquée d'après ton retour |
| Instance profile | Appliqué d'après les outputs transmis |
| Attachement de la policy SSM | Appliqué d'après ton retour |
| Security Group et EC2 | Déclarés ; application à effectuer |
| Tests depuis l'EC2 | Pour plus tard, une fois la machine créée |

La prochaine partie sera la **connexion Session Manager**, puis les **tests S3 depuis
l'EC2** : accès à `shared/`, refus de `restricted/` et de la suppression. On attend d'abord
la validation du plan et le déploiement de la machine.
