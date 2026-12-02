# Lab 6 — Database Integration & Multi-Tier Architecture (`student_21_8`)

Architecture multi-tiers déployée en binôme sur AWS (`eu-west-3`, VPC `Lab5-6`) avec deux states Terraform séparés sur S3 :

- **Student A (Student 21)** : couche réseau, base de données RDS PostgreSQL (en subnets privés) et stockage des identifiants dans **AWS Systems Manager Parameter Store** (`lab6/network_rds/`).
- **Student B (Student 8)** : hôte **Bastion EC2** (en subnet public), rôle IAM de lecture SSM, Security Group dédié et client PostgreSQL (`lab6/bastion/`).

---

## 1. Architecture globale

```text
Poste client (IP publique /32)
   │  SSH (TCP 22)  [ou Bonus : SSM Session Manager sans clé SSH ni port 22]
   ▼
┌─────────────────────────────────────────────────────────────────────────┐
│  VPC existant "Lab5-6" (vpc-01542b251b56a19d2 — 192.168.0.0/16)         │
│                                                                         │
│  SUBNET PUBLIC (student_21_8_lab6_Public_a : 192.168.8.0/24, AZ a)  ← A │
│  ┌───────────────────────────────────────────────────────────┐          │
│  │  Bastion EC2 (Amazon Linux 2, t3.micro)                   │  ← B     │
│  │  • SG "student_21_8_lab6_bastion" (22 ← IP publique /32)  │          │
│  │  • IAM Role + Instance Profile (lecture SSM)              │          │
│  │  • Client postgresql14 + script connect-db.sh             │          │
│  └───────────────┬──────────────────────────┬────────────────┘          │
│                  │ Lecture secrets (HTTPS)  │ PostgreSQL (TCP 5432)     │
│                  ▼                          ▼                           │
│     [ SSM Parameter Store ]      SUBNETS PRIVÉS (2 AZ)              ← A │
│     /lab6/db/student_21_8/*      • Private_a : 192.168.21.0/24 (AZ a)   │
│     • host, port, dbname,        • Private_b : 192.168.121.0/24 (AZ b)  │
│       username, password         ┌───────────────────────────────┐      │
│                                  │ RDS PostgreSQL (db.t3.micro)  │  ← A │
│                                  │ 20 Go, DB "labdb", "labadmin" │      │
│                                  │ SG "student_21_8_lab6_rds"    │      │
│                                  │ (5432 ← SG Bastion uniquement)│      │
│                                  └───────────────────────────────┘      │
└─────────────────────────────────────────────────────────────────────────┘
```

> **Note après le destroy du LAB 5 :** le VPC `Lab5-6` existe toujours (`vpc-01542b251b56a19d2`), mais les subnets `student_21_8` créés par le LAB 5 ont été supprimés. L'inventaire AWS montre d'autres subnets portant les tags d'autres binômes ; ils ne sont ni réutilisés ni supprimés par ce projet. Les CIDR `192.168.8.0/24`, `192.168.21.0/24` et `192.168.121.0/24` étaient libres lors de l'inventaire. Student A recrée deux subnets privés (AZ `a` et `b`) pour le DB Subnet Group RDS, plus un subnet public (AZ `a`) pour le bastion. Le VPC et son Internet Gateway sont réutilisés.

> **État du déploiement Student A :** le socle réseau est créé et appliqué : deux subnets privés (`192.168.21.0/24` en AZ `a`, `192.168.121.0/24` en AZ `b`), un subnet public (`192.168.8.0/24` en AZ `a`), leurs route tables et associations. Le state est dans `network_rds.tfstate`. La partie RDS, ses Security Groups et les paramètres SSM reste à réaliser ; aucune base de données n'a encore été créée par cette stack.

---

## 2. Backend S3 & convention de nommage

### Configuration commune

- **Binôme :** `student_21_8` (Student A = `21`, Student B = `8`)
- **Workspace Terraform :** `default`
- **Région AWS :** `eu-west-3`
- **Backend S3 :**
  - `bucket = "terraform-state-w9e85"`
  - `dynamodb_table = "terraform-up-and-running-locks"`
  - `region = "eu-west-3"`
  - `encrypt = true`
  - **Key Student A :** `global/s3/student_21_8/network_rds.tfstate`
  - **Key Student B :** `global/s3/student_21_8/bastion.tfstate`

### Contrat de nommage entre les deux stacks

| Ressource | Créée par | Lue par | Nom / Tag / Chemin exact |
|---|---|---|---|
| VPC existant | Préexistant | A & B (`data`) | Tag `Name = "Lab5-6"` |
| Subnet public (AZ `a`) | **Student A** | **Student B** (`data`) | Tag `Name = "student_21_8_lab6_Public_a"` (`192.168.8.0/24`, route IGW) |
| Subnet privé 1 (AZ `a`) | **Student A** | Student A (RDS) | Tag `Name = "student_21_8_lab6_Private_a"` (`192.168.21.0/24`) |
| Subnet privé 2 (AZ `b`) | **Student A** | Student A (RDS) | Tag `Name = "student_21_8_lab6_Private_b"` (`192.168.121.0/24`) |
| DB Subnet Group | **Student A** | — | `name = "student-21-8-lab6-db-subnets"` |
| Instance RDS PostgreSQL | **Student A** | — | `identifier = "student-21-8-lab6-db"` (`db_name = "labdb"`, `username = "labadmin"`) |
| Security Group RDS | **Student A** | **Student B** (`data`) | `name = "student_21_8_lab6_rds"` (+ tag `Name` identique) |
| Security Group Bastion | **Student B** | **Student A** (`data` ou var) | `name = "student_21_8_lab6_bastion"` (+ tag `Name` identique) |
| SSM — Host RDS | **Student A** | **Student B** (`data` + EC2) | `/lab6/db/student_21_8/host` (`String` → `aws_db_instance.*.address`) |
| SSM — Port RDS | **Student A** | **Student B** (`data` + EC2) | `/lab6/db/student_21_8/port` (`String` → `"5432"`) |
| SSM — Nom BDD | **Student A** | **Student B** (`data` + EC2) | `/lab6/db/student_21_8/dbname` (`String` → `"labdb"`) |
| SSM — Utilisateur BDD | **Student A** | **Student B** (`data` + EC2) | `/lab6/db/student_21_8/username` (`String` → `"labadmin"`) |
| SSM — Mot de passe BDD | **Student A** | **Student B** (`data` + EC2) | `/lab6/db/student_21_8/password` (**`SecureString`**) |
| IAM Role / Profile | **Student B** | — | `student_21_8_lab6_bastion_role` / `student_21_8_lab6_bastion_profile` |

---

## 3. Arborescence du projet

Chaque stack ne déploie qu'une instance unique de ses ressources (1 RDS côté A, 1 Bastion côté B) et suit un déploiement séquentiel par étapes : les ressources sont donc organisées directement dans les fichiers racine sans sous-module intermédiaire.

```text
lab6/
├── README.md
├── network_rds/        ← Student A (21) — state: network_rds.tfstate
│   ├── providers.tf    # Backend S3 + provider AWS
│   ├── variables.tf    # aws_region, vpc_name, student_pair, bastion_sg_id (défaut "")
│   ├── data.tf         # VPC "Lab5-6", AZs, Internet Gateway (+ SG bastion à l'étape 3)
│   ├── main.tf         # subnets + routes (présents), puis SG RDS, DB Subnet Group, RDS, SSM
│   └── outputs.tf      # IDs réseau (présents), puis rds_sg_id, rds_address, ssm_prefix
│
└── bastion/            ← Student B (8)  — state: bastion.tfstate
    ├── providers.tf    # Backend S3 + provider aws
    ├── variables.tf    # aws_region, vpc_name, student_pair, my_ip_cidr, ssh_public_key_path
    ├── data.tf         # AMI AL2, VPC "Lab5-6", subnet public, SG RDS, paramètres SSM
    ├── main.tf         # SG Bastion, IAM Role/Policy/Profile, Key Pair, EC2 Bastion
    └── outputs.tf      # bastion_public_ip, ssh_command, bastion_sg_id
```

---

## 4. Plan de déploiement (4 étapes : A → B → A → B)

La mise en place suit une séquence en 4 étapes afin de résoudre proprement la dépendance croisée entre les Security Groups des deux states.

### Étape 1 — Student A (`lab6/network_rds/`) : déploiement initial

1. **Couche réseau dans `Lab5-6`** :
   - Récupérer en `data` le VPC `Lab5-6`, les `aws_availability_zones` disponibles et l'`aws_internet_gateway` attachée.
   - Créer **2 subnets privés** (`student_21_8_lab6_Private_a` en AZ `a` et `student_21_8_lab6_Private_b` en AZ `b`) associés à une route table privée (sans route Internet).
   - Créer **1 subnet public** (`student_21_8_lab6_Public_a` en AZ `a`, `map_public_ip_on_launch = true`) associé à une route table publique avec route `0.0.0.0/0` vers l'IGW.
2. **Security Group RDS (partiel)** :
   - Créer `student_21_8_lab6_rds` sans règle d'entrée `5432` au premier déploiement (ou avec une règle séparée `aws_vpc_security_group_ingress_rule` conditionnée par `bastion_sg_id != ""`).
3. **RDS PostgreSQL** :
   - Créer le `aws_db_subnet_group` sur les 2 subnets privés.
   - Générer le mot de passe avec `random_password` (sans `/`, `@`, `"` ni espace, interdits par AWS RDS — par ex. `special = false`).
   - Créer `aws_db_instance` : `engine = "postgres"`, `engine_version = "14.7"`, `instance_class = "db.t3.micro"`, `allocated_storage = 20`, `db_name = "labdb"`, `username = "labadmin"`, `publicly_accessible = false`, `skip_final_snapshot = true`, `vpc_security_group_ids = [aws_security_group.rds.id]`.
4. **SSM Parameter Store** :
   - Créer les 5 ressources `aws_ssm_parameter` sous `/lab6/db/student_21_8/` (`host`, `port`, `dbname`, `username` en `String`, `password` en `SecureString`).
5. **Déployer & transmettre à Student B** :
   - Lancer `terraform init && terraform apply` *(prévoir 5 à 10 minutes pour la création RDS)*.
   - Partager `rds_sg_id` et confirmer la disponibilité du subnet public et des paramètres SSM.

### Étape 2 — Student B (`lab6/bastion/`) : SG Bastion & IAM

1. **Sources de données (`data.tf`)** :
   - AMI **Amazon Linux 2** (`owners = ["amazon"]`, `amzn2-ami-hvm-*-x86_64-gp2`).
   - VPC `Lab5-6`, subnet public `student_21_8_lab6_Public_a`, SG RDS `student_21_8_lab6_rds` et paramètres SSM `/lab6/db/student_21_8/*`.
2. **Security Group Bastion** :
   - Créer `student_21_8_lab6_bastion` : entrée TCP `22` depuis `<IP_publique>/32`, sortie `0.0.0.0/0`.
3. **IAM Role & Instance Profile** :
   - Rôle IAM avec *trust policy* `ec2.amazonaws.com`.
   - Policy inline autorisant `ssm:GetParameter`, `ssm:GetParameters` et `ssm:GetParametersByPath` sur `arn:aws:ssm:eu-west-3:*:parameter/lab6/db/student_21_8/*`.
   - *(Bonus Session Manager)* : attachement de la policy AWS managée `arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore`.
   - Création de l'`aws_iam_instance_profile` associé.
4. **Déployer & transmettre à Student A** :
   - Déployer le SG Bastion et l'IAM, puis partager `bastion_sg_id` à Student A.

### Étape 3 — Student A (`lab6/network_rds/`) : mise à jour du SG RDS

1. Ajouter la règle d'entrée sur `student_21_8_lab6_rds` autorisant **TCP `5432` uniquement depuis `student_21_8_lab6_bastion`** (référencé via `data "aws_security_group" "bastion"` ou `var.bastion_sg_id`).
2. Lancer `terraform apply` *(mise à jour immédiate sans recréation de l'instance RDS)*.

### Étape 4 — Student B (`lab6/bastion/`) : déploiement du Bastion & outputs

1. Créer l'`aws_key_pair` (clé publique locale `~/.ssh/...pub`) et l'`aws_instance` Bastion :
   - AMI Amazon Linux 2, `t3.micro`, subnet public `student_21_8_lab6_Public_a`, `associate_public_ip_address = true`, SG Bastion, `iam_instance_profile`.
   - Script `user_data` qui :
     - installe `postgresql14` (`amazon-linux-extras enable postgresql14 && yum install -y postgresql`) ;
     - génère le script `/home/ec2-user/connect-db.sh` récupérant les identifiants depuis SSM Parameter Store via le rôle IAM de l'instance et lançant `psql`.
2. Exposer en outputs : `bastion_public_ip`, `ssh_command` et `bastion_sg_id`.
3. Lancer `terraform apply`.

---

## 5. Tests de validation

1. **Accès au Bastion :**
   - Connexion SSH via l'output `ssh_command`.
   - *(Bonus)* Connexion sans clé SSH via **AWS Console → EC2 → Connect → Session Manager** (agent SSM préinstallé sur Amazon Linux 2 + policy `AmazonSSMManagedInstanceCore`).
2. **Connexion à RDS :**
   - Exécution de `/home/ec2-user/connect-db.sh` → ouverture du prompt PostgreSQL `labdb=>`.
3. **Commandes SQL & persistance :**
   - Création d'une table et insertion de données (`CREATE TABLE ...`, `INSERT INTO ...`).
   - Déconnexion (`\q`), reconnexion et vérification avec `SELECT * FROM ...`.
4. **Validation de l'isolation réseau (Security Groups) :**
   - Retirer temporairement la règle d'entrée `5432` sur le SG RDS côté Student A → vérifier que la connexion PostgreSQL échoue (timeout), puis rétablir la règle.

---

## 6. Procédure de nettoyage

L'instance Bastion (Student B) résidant dans le subnet public créé par Student A, tandis que le SG RDS (Student A) référence le SG Bastion (Student B), la destruction doit s'effectuer en 3 temps pour éviter toute erreur `DependencyViolation` :

1. **Student B** détruit d'abord l'instance EC2 Bastion *(libère le subnet public de Student A)* :
   ```bash
   cd lab6/bastion
   terraform destroy -target=aws_instance.bastion
   ```
2. **Student A** détruit l'ensemble de sa stack *(supprime RDS, SSM, SG RDS — libérant le SG Bastion — et les 3 subnets)* :
   ```bash
   cd lab6/network_rds
   terraform destroy
   ```
3. **Student B** supprime le reste de sa stack *(SG Bastion, Key Pair et IAM, sans relire les `data` sources de Student A déjà supprimées)* :
   ```bash
   cd lab6/bastion
   terraform destroy -refresh=false
   ```

---

## 7. Points de vigilance techniques

- **Version PostgreSQL `14.7`** : si cette version mineure n'est plus proposée par AWS RDS en `eu-west-3`, utiliser la version `14.x` disponible (ou `engine_version = "14"`).
- **`skip_final_snapshot = true`** : indispensable sur `aws_db_instance` en environnement de lab pour permettre `terraform destroy`.
- **`.address` vs `.endpoint`** : enregistrer `aws_db_instance.<nom>.address` dans `/lab6/db/student_21_8/host` (sans le suffixe `:5432`) afin de le passer directement à `psql -h`.
- **Amazon Linux 2** : requis par la consigne pour installer le client `postgresql14` via `amazon-linux-extras`.
- **Gestion des secrets** : aucun mot de passe, clé privée SSH ou fichier `*.tfvars` n'est versionné dans Git.
