# Lab 7 — Stockage S3 sécurisé, Versioning, Lifecycle & Accès EC2 par Rôle IAM (`student_21_8`)

Architecture déployée en binôme sur AWS (`eu-west-3`) avec deux states Terraform séparés sur le backend S3 existant (`workspace default`) :

- **Student X (Student 8)** : couche stockage S3 (`lab7/storage/`) — bucket privé, chiffrement SSE-S3, versioning, règles de lifecycle et démonstration de restauration de versions.
- **Student Y (Student 21)** : couche accès & compute (`lab7/compute/`) — instance EC2 dédiée, rôle IAM moindre privilège limité au préfixe `shared/` (lecture/écriture/listage uniquement, sans suppression) et accès via SSM Session Manager sans clés AWS statiques.

Le [guide de la partie Student Y](./compute/README.md) explique le backend, les variables,
les datasources AMI/réseau, le rôle IAM, sa policy S3 limitée à `shared/`, les permissions
Session Manager et l'instance profile, avec les extraits de code correspondants.

> Le Lab 7 est conçu pour être **totalement indépendant du Lab 6** : la destruction du Lab 6 n'affecte ni le bucket S3 ni l'instance EC2 du Lab 7.

---

## 1. Architecture globale

```text
Poste de Student X (identité IAM personnelle)
   │  AWS CLI : upload v1/v2, delete marker, restauration de version
   ▼
┌────────────────────────────────────────────────────────────────────────────┐
│  Amazon S3 — Bucket privé & versionné  ← Student X (storage.tfstate)       │
│  Nom : student-21-8-lab7-storage-<suffix>  (globalement unique, sans PII)  │
│  • Block Public Access : 4/4 activés   • Ownership : BucketOwnerEnforced   │
│  • Chiffrement : SSE-S3 (AES256)       • Versioning : Enabled              │
│  • Lifecycle : noncurrent 7j | expired delete markers | multipart 1j       │
│                                                                            │
│     ├── shared/       ◄── List + GetObject + PutObject (rôle EC2 ✅)       │
│     └── restricted/   ◄── Accès refusé au rôle EC2 (AccessDenied ❌)       │
└───────────────────────────────▲────────────────────────────────────────────┘
                                │ HTTPS (443) + credentials temporaires IMDS
                                │ (zéro clé AWS statique sur la machine)
┌───────────────────────────────┴────────────────────────────────────────────┐
│  EC2 dédiée (t3.micro, Amazon Linux 2023)  ← Student Y (compute.tfstate)   │
│  • Réseau : VPC par défaut (subnet public existant, indépendant du Lab 6)  │
│  • Connexion : SSM Session Manager (aucun port entrant requis)             │
│  • IAM Role + Instance Profile :                                           │
│      - s3:ListBucket sur <bucket_arn> SI s3:prefix ∈ ["shared/", "shared/*"]│
│      - s3:GetObject, s3:PutObject sur <bucket_arn>/shared/*                │
│      - Aucun s3:DeleteObject, aucun accès hors shared/ ni autre bucket     │
│      - AmazonSSMManagedInstanceCore (Session Manager, aucun droit S3)      │
└────────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Contrat de coordination & Conventions

| Élément | Valeur convenue | Responsable |
|---|---|---|
| Binôme *(continuité Labs 5 & 6)* | `student_21_8` | X & Y |
| Rôles Lab 7 | **Student X = 8** (`storage`), **Student Y = 21** (`compute`) | X & Y |
| Région AWS | `eu-west-3` | X & Y |
| Workspace Terraform | `default` | X & Y |
| Backend S3 *(ne jamais modifier)* | `terraform-state-w9e85` (lock `terraform-up-and-running-locks`, `encrypt = true`) | Existant |
| State Student X | `global/s3/student_21_8/storage.tfstate` | Student X |
| State Student Y | `global/s3/student_21_8/compute.tfstate` | Student Y |
| Préfixe ressources | `student-21-8-lab7-...` *(tirets obligatoires pour les noms de buckets S3)* | X & Y |
| Préfixe S3 autorisé / refusé | Autorisé : `shared/` — Refusé (test) : `restricted/` | X & Y |
| Tags communs | `Pair = "student_21_8"`, `Lab = "lab7"` | X & Y |

### Arborescence

Deux configurations racines indépendantes, sans sous-module superflu (une seule instance de chaque ressource par couche) :

```text
lab7/
├── README.md
├── storage/                     # Student X (Student 8) — storage.tfstate
│   ├── providers.tf             # Providers aws + random, backend S3
│   ├── variables.tf             # aws_region, student_pair, bucket_prefix
│   ├── main.tf                  # Bucket S3, Public Access Block, Ownership, SSE-S3, Versioning, Lifecycle
│   └── outputs.tf               # bucket_name, bucket_arn
└── compute/                     # Student Y (Student 21) — compute.tfstate
    ├── providers.tf             # Provider aws, backend S3
    ├── variables.tf             # aws_region, student_pair, bucket_name, bucket_arn, instance_type
    ├── data.tf                  # AMI Amazon Linux 2023, VPC par défaut, subnet public
    ├── main.tf                  # IAM Role, inline S3 policy, SSM policy, Instance Profile, SG, EC2
    └── outputs.tf               # instance_id, iam_role_arn
```

### Découplage avec le Lab 6 (choix de l'EC2 Student Y)

Le Lab 6 devant être détruit à court terme, Student Y déploie une petite instance **`t3.micro` dédiée** dans `lab7/compute/` placée dans un **subnet public du VPC par défaut** (`data "aws_vpc" "default" { default = true }`) :

- Aucun partage d'EC2 ni de rôle IAM entre deux states Terraform (`bastion.tfstate` et `compute.tfstate`).
- Aucune dépendance aux subnets du VPC `Lab5-6` créés par le Lab 6.
- Isolation stricte des permissions IAM (aucun mélange entre les droits Parameter Store du Lab 6 et les droits S3 du Lab 7).
- Connexion via **SSM Session Manager** : aucun port entrant (22) ni clé SSH requis.

---

## 3. Plan d'exécution étape par étape

### Étape 1 — Student X déploie la couche S3 (`lab7/storage/`)

Ressources Terraform à déclarer dans `lab7/storage/main.tf` :

1. **`random_id`** *(ou suffixe aléatoire court)* : garantit un nom de bucket globalement unique sans information personnelle (ex. `student-21-8-lab7-storage-<hex>`).
2. **`aws_s3_bucket`** :
   - `bucket = "student-21-8-lab7-storage-${random_id.bucket_suffix.hex}"`
   - `force_destroy = true` *(en contexte de lab, permet à `terraform destroy` de supprimer le bucket même s'il contient des versions et des delete markers)*
   - `tags = { Name = "...", Pair = "student_21_8", Lab = "lab7" }`
3. **`aws_s3_bucket_public_access_block`** :
   - `block_public_acls = true`
   - `block_public_policy = true`
   - `ignore_public_acls = true`
   - `restrict_public_buckets = true`
4. **`aws_s3_bucket_ownership_controls`** :
   - `rule { object_ownership = "BucketOwnerEnforced" }` *(désactive les ACLs)*
5. **`aws_s3_bucket_server_side_encryption_configuration`** :
   - `rule { apply_server_side_encryption_by_default { sse_algorithm = "AES256" } }` *(chiffrement par défaut SSE-S3)*
6. **`aws_s3_bucket_versioning`** :
   - `versioning_configuration { status = "Enabled" }`
7. **`aws_s3_bucket_lifecycle_configuration`** *(avec `depends_on = [aws_s3_bucket_versioning.<nom>]` et **sans aucune** transition de classe de stockage)* :
   - Règle 1 (`filter {}`) :
     - `noncurrent_version_expiration { noncurrent_days = 7 }`
     - `abort_incomplete_multipart_upload { days_after_initiation = 1 }`
   - Règle 2 (`filter {}`) :
     - `expiration { expired_object_delete_marker = true }` *(sans `days` ni `date`)*
8. **Outputs (`lab7/storage/outputs.tf`)** :
   - `bucket_name` (`aws_s3_bucket.<nom>.bucket`)
   - `bucket_arn` (`aws_s3_bucket.<nom>.arn`)

Une fois déployé, Student X transmet **`bucket_name`** et **`bucket_arn`** à Student Y.

---

### Étape 2 — Student X démontre le versioning et la récupération (AWS CLI)

Depuis le poste de Student X (avec `<BUCKET>` = valeur de `bucket_name`) :

1. **Uploader une v1 puis écraser avec une v2 sur la même clé `shared/demo.txt`** :
   ```bash
   echo "Version 1 - contenu initial" > demo.txt
   aws s3 cp demo.txt s3://<BUCKET>/shared/demo.txt

   echo "Version 2 - contenu modifie" > demo.txt
   aws s3 cp demo.txt s3://<BUCKET>/shared/demo.txt
   ```
2. **Lister les versions et récupérer la version d'origine (v1)** :
   ```bash
   aws s3api list-object-versions --bucket <BUCKET> --prefix shared/demo.txt
   aws s3api get-object --bucket <BUCKET> --key shared/demo.txt --version-id <V1_VERSION_ID> recovered-v1.txt
   cat recovered-v1.txt
   ```
3. **Supprimer l'objet sans spécifier de `VersionId` et identifier le delete marker** :
   ```bash
   aws s3api delete-object --bucket <BUCKET> --key shared/demo.txt
   aws s3 ls s3://<BUCKET>/shared/
   aws s3api list-object-versions --bucket <BUCKET> --prefix shared/demo.txt
   ```
   L'objet disparaît de `aws s3 ls`, mais `list-object-versions` affiche une entrée dans `DeleteMarkers` (`IsLatest: true`) avec son propre `<DELETE_MARKER_VERSION_ID>`.
4. **Restaurer l'objet en supprimant le delete marker** :
   ```bash
   aws s3api delete-object --bucket <BUCKET> --key shared/demo.txt --version-id <DELETE_MARKER_VERSION_ID>
   aws s3 cp s3://<BUCKET>/shared/demo.txt -
   ```
5. **Restaurer l'ancienne version (v1) comme version courante** *(sans suffixe de version dans `--key`)* :
   ```bash
   aws s3api copy-object \
     --bucket <BUCKET> \
     --copy-source "<BUCKET>/shared/demo.txt?versionId=<V1_VERSION_ID>" \
     --key shared/demo.txt

   aws s3 cp s3://<BUCKET>/shared/demo.txt -
   ```
   Une nouvelle version courante (v3) est créée avec le contenu de la v1, tout en conservant l'historique complet.

---

### Étape 3 — Student Y déploie l'EC2 et le rôle IAM (`lab7/compute/`)

À l'aide de `bucket_name` et `bucket_arn` fournis par Student X :

1. **Rôle IAM (`aws_iam_role`)** : trust policy autorisant `ec2.amazonaws.com` (`sts:AssumeRole`).
2. **Policy inline S3 moindre privilège (`aws_iam_role_policy`)** *(ne jamais attacher `AmazonS3FullAccess`)* :
   - **Listage restreint à `shared/`** :
     - `Action = ["s3:ListBucket"]`
     - `Resource = var.bucket_arn` *(ARN du bucket, sans `/*`)*
     - `Condition = { StringLike = { "s3:prefix" = ["shared/", "shared/*"] } }`
   - **Lecture et écriture restreintes à `shared/*`** *(sans `s3:DeleteObject`)* :
     - `Action = ["s3:GetObject", "s3:PutObject"]`
     - `Resource = "${var.bucket_arn}/shared/*"`
3. **Accès Session Manager (`aws_iam_role_policy_attachment`)** :
   - `policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"` *(ne confère aucune permission S3)*.
4. **Instance Profile (`aws_iam_instance_profile`)** : associe le rôle IAM à l'EC2.
5. **Security Group (`aws_security_group`)** : aucune règle entrante nécessaire (Session Manager fonctionne en HTTPS sortant), `egress` ouvert (`0.0.0.0/0`) pour contacter S3 et SSM.
6. **Instance EC2 (`aws_instance`)** : `t3.micro`, AMI Amazon Linux 2023 (`data.aws_ami`), placée dans un subnet public du VPC par défaut avec `associate_public_ip_address = true` et `iam_instance_profile` attaché.

---

### Étape 4 — Tests depuis l'EC2 par Student Y (sans clés AWS statiques)

Se connecter à l'instance via **EC2 → Instances → Se connecter → Session Manager** (ou SSH restreint si activé), vérifier l'absence de clés statiques (`env | grep AWS` vide, aucun `~/.aws/credentials`), puis exécuter :

| Test | Commande sur l'EC2 | Résultat attendu |
|---|---|---|
| a/ Identité active | `aws sts get-caller-identity` | `arn:aws:sts::...:assumed-role/<role>/<instance-id>` ✅ |
| b/ Lister `shared/` | `aws s3 ls s3://<BUCKET>/shared/` | Affiche `demo.txt` ✅ |
| c/ Télécharger le fichier de X | `aws s3 cp s3://<BUCKET>/shared/demo.txt ./demo.txt && cat demo.txt` | Téléchargement réussi ✅ |
| d/ Uploader dans `shared/` | `echo "from EC2 role" > ec2.txt && aws s3 cp ec2.txt s3://<BUCKET>/shared/ec2.txt` | Upload réussi ✅ |
| e/ Uploader dans `restricted/` | `aws s3 cp ec2.txt s3://<BUCKET>/restricted/ec2.txt` | `AccessDenied` ❌ *(attendu)* |
| e bis/ Lister hors `shared/` | `aws s3 ls s3://<BUCKET>/` et `aws s3 ls s3://<BUCKET>/restricted/` | `AccessDenied` ❌ *(attendu)* |
| f/ Supprimer un objet | `aws s3 rm s3://<BUCKET>/shared/ec2.txt` | `AccessDenied` ❌ *(attendu)* |

---

## 4. Validation commune & Notions clés

### Vérifications techniques à réaliser ensemble

```bash
# 1. Accès public bloqué + ACLs désactivées (BucketOwnerEnforced)
aws s3api get-public-access-block --bucket <BUCKET>
aws s3api get-bucket-ownership-controls --bucket <BUCKET>
curl -I "https://<BUCKET>.s3.eu-west-3.amazonaws.com/shared/demo.txt"  # HTTP 403 Forbidden

# 2. Chiffrement SSE-S3 (AES256) et versioning actif
aws s3api get-bucket-encryption --bucket <BUCKET>
aws s3api get-bucket-versioning --bucket <BUCKET>
aws s3api head-object --bucket <BUCKET> --key shared/demo.txt          # ServerSideEncryption: AES256 + VersionId

# 3. Inspection des règles de lifecycle (exécution asynchrone par AWS, ne pas attendre l'expiration)
aws s3api get-bucket-lifecycle-configuration --bucket <BUCKET>
```

### Concepts à distinguer

- **Suppression simple vs Delete Marker vs Suppression définitive d'une version** :
  - *Supprimer un objet sans `VersionId`* sur un bucket versionné n'efface aucune donnée : S3 ajoute un **delete marker** en tête de l'historique, ce qui masque l'objet aux lectures standards (`GetObject` / `ListObjects`).
  - *Un delete marker* est un marqueur vide possédant son propre `VersionId` ; le supprimer restaure immédiatement l'objet tel qu'il était avant suppression.
  - *Supprimer une version précise (`--version-id <ID>`)* détruit définitivement et irréversiblement cette version (ou retire le delete marker si l'ID correspond au marqueur).
- **Pourquoi restreindre le rôle EC2 ne restreint pas les identités des étudiants** :
  - La policy S3 est une **identity-based policy** attachée uniquement au rôle IAM de l'EC2 (aucune *Bucket Policy* restrictive avec `Deny` n'est posée sur le bucket).
  - Les commandes exécutées depuis les postes des étudiants utilisent leurs identités IAM personnelles, évaluées indépendamment du rôle assumé par l'EC2 via IMDS.

---

## 5. Nettoyage en fin de TP

1. **Student Y (Student 21)** détruit la couche compute :
   ```bash
   cd lab7/compute
   terraform destroy
   ```
2. **Student X (Student 8)** détruit la couche stockage *(grâce à `force_destroy = true`, Terraform purge automatiquement les versions et delete markers avant de supprimer le bucket)* :
   ```bash
   cd lab7/storage
   terraform destroy
   ```
3. **Ne jamais modifier ni détruire** le bucket backend `terraform-state-w9e85` ni la table DynamoDB `terraform-up-and-running-locks`.

---

## 6. Points de vigilance techniques

- **Nommage S3** : uniquement minuscules, chiffres et tirets (`-`), aucun underscore (`_`), nom globalement unique et exempt d'informations personnelles.
- **Portée ARN dans la policy IAM** : `s3:ListBucket` s'applique à l'ARN du **bucket** (`arn:aws:s3:::<bucket>`), alors que `s3:GetObject` et `s3:PutObject` s'appliquent aux **objets** (`arn:aws:s3:::<bucket>/shared/*`).
- **Condition `s3:prefix`** : utiliser `["shared/", "shared/*"]` (avec le slash final) plutôt que `["shared*"]`, pour empêcher le listage d'un éventuel préfixe voisin comme `shared-private/`.
- **Dépendance Lifecycle → Versioning** : ajouter `depends_on = [aws_s3_bucket_versioning.<nom>]` sur `aws_s3_bucket_lifecycle_configuration` afin d'éviter un échec d'application si le versioning n'est pas encore actif côté AWS.
- **Copie de restauration** : le paramètre `?versionId=<V1_ID>` se place uniquement dans `--copy-source`, jamais dans `--key`.
