# Lab 7 — Couche Stockage S3 (`lab7/storage` — Student X)

Documentation technique et conceptuelle de la partie **Student X (Student 8)** du binôme `student_21_8` pour le Lab 7 : déploiement d'un bucket **Amazon S3** privé, chiffré, versionné et gouverné par des règles de cycle de vie, en interaction avec l'instance EC2 de **Student Y (Student 21)**.

*(Pour la vue globale du binôme et le plan de coordination complet, voir [lab7/README.md](../README.md).)*

---

## 1. Amazon S3 : stockage objet

Contrairement à un volume **EBS** (disque virtuel attaché à une EC2) ou à un système de fichiers Linux classique, **Amazon S3** (*Simple Storage Service*) est un service régional de **stockage objet** accessible via API HTTPS :

- **Bucket** : conteneur racine hébergeant les objets. Son nom doit être **unique à l'échelle mondiale** (tous comptes AWS confondus), en minuscules, chiffres et tirets uniquement (`-`), sans information personnelle.
- **Objet** : couple *(données + métadonnées)* identifié par une **clé (*key*)** unique dans le bucket.
- **Préfixes** : S3 ne crée pas de véritables répertoires ; une clé comme `shared/demo.txt` contient simplement le préfixe `shared/`. Ce sont ces préfixes qui permettent de cloisonner finement les permissions IAM (`shared/` autorisé, `restricted/` refusé).

---

## 2. Les 4 piliers configurés en Terraform (`lab7/storage/`)

En Terraform, la configuration d'un bucket S3 est découpée en ressources dédiées attachées au bucket principal (`aws_s3_bucket`) :

### a) Blocage public et propriété des objets
- **`aws_s3_bucket_public_access_block`** : active les 4 garde-fous (`block_public_acls`, `block_public_policy`, `ignore_public_acls`, `restrict_public_buckets`) afin d'empêcher toute exposition publique du bucket ou de ses objets.
- **`aws_s3_bucket_ownership_controls`** (`BucketOwnerEnforced`) : désactive complètement les **ACLs** (*Access Control Lists*), mécanisme historique source d'erreurs de configuration. Tous les contrôles d'accès reposent alors exclusivement sur **IAM**, et le compte propriétaire du bucket détient automatiquement tous les objets qui y sont déposés.

### b) Chiffrement au repos par défaut : SSE-S3 (`AES256`)
- **`aws_s3_bucket_server_side_encryption_configuration`** : active le chiffrement **SSE-S3** (*Server-Side Encryption with S3-managed keys*, algorithme `AES256`).
- Chaque objet déposé est chiffré automatiquement lors de l'écriture sur disque et déchiffré à la volée lors de la lecture par une identité autorisée.
- Contrairement à **SSE-KMS**, SSE-S3 est entièrement géré par S3 et ne nécessite aucune permission KMS supplémentaire sur le rôle IAM de l'EC2.

### c) Versioning et mécanisme de restauration
- **`aws_s3_bucket_versioning`** (`status = "Enabled"`) : conserve l'historique complet des modifications en attribuant un `VersionId` unique à chaque écriture.

```text
Historique d'une clé versionnée (ex. shared/demo.txt), du plus récent au plus ancien :
  [ Delete Marker  ]  ← ajouté lors d'une suppression sans VersionId (masque l'objet)
  [ Version v2     ]  ← version précédente (conservée)
  [ Version v1     ]  ← version initiale (conservée)
```

Il convient de distinguer trois opérations :
1. **Écrasement d'une clé** (`v1` → `v2`) : la nouvelle version devient courante (*current*), l'ancienne devient non courante (*noncurrent*) et reste récupérable via son `VersionId`.
2. **Suppression simple (sans `--version-id`)** : aucune donnée n'est effacée ; S3 empile un **Delete Marker** (marqueur vide doté de son propre `VersionId`) qui masque l'objet aux commandes standards (`ls`, `get-object`). Supprimer ce Delete Marker restaure immédiatement l'objet.
3. **Suppression définitive d'une version (`--version-id <ID>`)** : détruit définitivement et irréversiblement la version ciblée (ou retire le Delete Marker si l'ID désigne le marqueur).

Pour promouvoir une ancienne version (`v1`) comme version courante sans altérer l'historique, on la copie sur la même clé avec `copy-object` en précisant `?versionId=<V1_ID>` uniquement dans `--copy-source` (jamais dans `--key`).

### d) Règles de cycle de vie (Lifecycle)
- **`aws_s3_bucket_lifecycle_configuration`** *(avec `depends_on = [aws_s3_bucket_versioning.<nom>]`)* : automatise le nettoyage en arrière-plan afin de maîtriser le volume stocké sans intervention manuelle :
  - **Expiration des versions non courantes après 7 jours** (`noncurrent_days = 7`) : purge définitive des anciennes versions remplacées.
  - **Nettoyage des delete markers expirés** (`expired_object_delete_marker = true`) : supprime les delete markers devenus orphelins lorsque plus aucune version n'existe en dessous.
  - **Annulation des uploads multipart incomplets après 1 jour** (`days_after_initiation = 1`) : supprime les fragments issus de transferts interrompus.
  - **Aucune transition de classe de stockage** n'est configurée dans le cadre de ce lab.

> Les règles de lifecycle sont exécutées **de manière asynchrone** par AWS (traitement en arrière-plan). On vérifie leur présence via la configuration du bucket sans attendre l'expiration effective.

---

## 3. Interaction avec la couche Compute (Student Y) et modèle IAM

L'accès de l'instance EC2 de Student Y au bucket repose sur un **rôle IAM** attaché via un **Instance Profile** : l'instance obtient des identifiants temporaires automatiquement via les métadonnées EC2 (IMDS), sans aucune clé AWS statique (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`) sur la machine.

La policy IAM du rôle applique le **principe du moindre privilège** sur deux niveaux d'ARN distincts :
- **Niveau bucket** (`arn:aws:s3:::<bucket>`) : `s3:ListBucket` autorisé uniquement avec la condition `s3:prefix` restreinte à `["shared/", "shared/*"]`.
- **Niveau objets** (`arn:aws:s3:::<bucket>/shared/*`) : `s3:GetObject` et `s3:PutObject` uniquement (aucun droit `s3:DeleteObject`, aucun accès à `restricted/` ni aux autres buckets).

**Portée des restrictions IAM :** cette policy est une *identity-based policy* attachée au rôle de l'EC2, et non une *Bucket Policy* restrictive sur le bucket lui-même. Elle n'affecte donc pas les identités IAM personnelles des étudiants exécutant l'AWS CLI depuis leur poste de travail.

---

## 4. Organisation du workflow Student X

```text
1. Déploiement Terraform (lab7/storage/ → global/s3/student_21_8/storage.tfstate)
   ├── Bucket S3 privé (nom globalement unique, tags Pair/Lab, force_destroy = true)
   ├── Public Access Block (4/4) + Ownership Controls (BucketOwnerEnforced)
   ├── Chiffrement SSE-S3 (AES256) + Versioning (Enabled) + Lifecycle
   └── Outputs : bucket_name et bucket_arn transmis à Student Y
          │
          ▼
2. Démonstration versioning & récupération (AWS CLI depuis le poste Student X)
   ├── Upload v1 puis v2 sous shared/
   ├── Liste des versions et récupération de v1
   ├── Suppression simple (création d'un Delete Marker) puis restauration
   └── Copie de v1 comme nouvelle version courante
          │
          ▼
3. Validation conjointe avec Student Y (tests EC2 autorisés / refusés + inspection S3)
          │
          ▼
4. Nettoyage en fin de lab (terraform destroy après Student Y ; ne jamais toucher au bucket backend)
```

---

## 5. Fichiers prévus dans `lab7/storage/`

| Fichier | Rôle |
|---|---|
| `providers.tf` | Providers `hashicorp/aws` (`~> 6.0`) et `hashicorp/random`, backend S3 `global/s3/student_21_8/storage.tfstate` (workspace `default`). |
| `variables.tf` | Paramètres configurables (`aws_region`, `student_pair`, préfixe du bucket, durées de lifecycle). |
| `main.tf` | Ressources S3 (bucket, public access block, ownership, chiffrement SSE-S3, versioning, lifecycle). |
| `outputs.tf` | Exposition de `bucket_name` et `bucket_arn` à transmettre à Student Y. |
