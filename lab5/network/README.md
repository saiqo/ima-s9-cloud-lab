# LAB 5 — Réseau et Application Load Balancer (Student X : 21)

Ce dossier contient la partie réseau du binôme student_21_8 dans le VPC fourni
par le cours, nommé Lab5-6.

<<<<<<< HEAD
Les fichiers Terraform de Student X (21) seront placés ici : configuration du
backend `network.tfstate`, découverte du VPC `Lab5-6`, création des subnets et
security groups, puis déploiement du module ALB.

Le dossier `../ec2/` reste réservé à la partie instances de Student Y (8).
=======
## Architecture générale

    Internet
       │ HTTP port 80
       ▼
    ALB public (dans les subnets publics a et b)
       ├── chemin /nginx*  → target group nginx  → instances de Student Y
       └── chemin /tomcat* → target group tomcat → instances de Student Y

    Security group public   : autorise HTTP depuis Internet vers l'ALB
    Security group internal : autorise HTTP vers les instances depuis l'ALB

Le navigateur contacte le DNS public de l'ALB. Le listener HTTP examine le chemin :
/nginx* est envoyé au target group nginx et /tomcat* au target group tomcat.
Chaque target group transmet ensuite la requête à une instance enregistrée et saine.

Student X crée l'ALB et les target groups ; Student Y créera les ASG et y enregistrera
les instances. Tant qu'aucune instance saine n'est enregistrée, les chemins reconnus
peuvent répondre 503. Un chemin non reconnu reçoit une réponse 404. La configuration
utilise HTTP uniquement, sans listener HTTPS.

## Réseau créé par Student X

Le VPC n'est pas créé par ce projet : il est recherché par son tag Name = Lab5-6.
La configuration attend le CIDR 192.168.0.0/16. Elle recherche également une Internet
Gateway déjà attachée ; elle ne crée ni le VPC ni l'Internet Gateway.

| Élément | CIDR / port | Placement / fonction |
|---|---|---|
| Subnet privé student_21_8_Private | 192.168.21.0/24 | Première AZ disponible |
| Subnet public student_21_8_Public_a | 192.168.8.0/24 | Première AZ disponible |
| Subnet public student_21_8_Public_b | 192.168.108.0/24 | Deuxième AZ disponible |
| SG student_21_8_public | HTTP 80 depuis Internet | Attaché à l'ALB |
| SG student_21_8_internal | HTTP 80 depuis le SG public | Attaché aux instances de Y |

Les lettres a et b distinguent les deux premières AZ disponibles dans eu-west-3.
Les CIDR doivent être libres et inclus dans le CIDR réel du VPC. Le plan Terraform
permet de vérifier le VPC, les plages et les ressources prévues avant leur création.

Les deux subnets publics ont une route par défaut vers l'Internet Gateway. Le subnet
privé a sa propre table de routage, sans route Internet directe ni NAT. Le TP ne
prévoit qu'un subnet privé : les ASG de Y seront donc dans une seule AZ, même avec
plusieurs instances. Le userdata doit fonctionner sans télécharger de paquets.

## Rôle des fichiers

- providers.tf configure le provider AWS et le backend S3.
- data.tf lit le VPC Lab5-6, les zones de disponibilité et l'Internet Gateway existante.
- variables.tf contient la région et les numéros du binôme utilisés dans les CIDR/noms.
- main.tf crée les subnets, les tables de routage, les associations, les security groups
  et appelle le module ALB.
- modules/alb/ crée l'ALB, ses target groups, son listener HTTP et les règles de chemin.
- outputs.tf expose les identifiants et adresses utiles à Student Y.
- .gitignore exclut les données Terraform locales comme .terraform/ et les states locaux.

## État distant S3

L'état de cette configuration est stocké dans le bucket terraform-state-w9e85, à la clé :

    global/s3/student_21_8/network.tfstate

Student Y utilisera une autre clé pour son état EC2. Les deux configurations utilisent
le workspace default. DynamoDB verrouille l'état pendant une opération Terraform ;
encrypt = true chiffre l'objet enregistré dans S3.

Le bucket S3 et la table terraform-up-and-running-locks doivent déjà exister. Le backend
ne les crée pas. Si terraform init propose de migrer un état local, vérifier qu'il
provient bien de ce dossier réseau ; ne pas migrer par erreur l'état de LAB3.5 ou LAB4.

## Outputs à transmettre à Student Y

Après le déploiement, consulter les valeurs avec terraform output :

- private_subnet_id : subnet privé où placer les instances ;
- internal_security_group_id : security group à associer aux instances ;
- target_group_arns : ARN des target groups nginx et tomcat ;
- target_group_names : noms de ces target groups ;
- alb_dns_name : DNS public de l'ALB ;
- public_subnet_ids et public_security_group_id : informations complémentaires.

Student Y peut lire ces valeurs avec la datasource terraform_remote_state, en utilisant
le bucket terraform-state-w9e85 et la clé
global/s3/student_21_8/network.tfstate. Les outputs sont ceux du workspace default.

## Commandes

Exécuter les commandes depuis lab5/network. Les credentials doivent rester chargés dans
le même terminal que Terraform. Les recharger dans chaque nouveau terminal :

    cd /home/micka/cloud/ima-s9-cloud-lab/lab5/network

    set -a
    source ../../../SOLUTIONS-CLOUDS/LAB3.5/.env
    set +a

    # Confirmer le compte AWS utilisé, sans afficher les credentials.
    aws sts get-caller-identity

    # Initialiser le backend et les modules.
    terraform init

    # Le TP demande le workspace default.
    terraform workspace show

    # Vérifier le format et la configuration.
    terraform fmt -check -recursive
    terraform validate

    # Prévisualiser les changements, sans créer de ressources.
    terraform plan

Si le workspace affiché n'est pas default, sélectionner le bon workspace avec :

    terraform workspace select default

Avant apply, vérifier dans le plan le VPC, les CIDR, les deux AZ publiques et les
ressources à créer. Ne pas continuer si des suppressions inattendues apparaissent.

Après vérification, créer les ressources :

    terraform apply

Terraform réaffiche le plan et demande confirmation. Saisir yes pour autoriser
la création.

Afficher tous les outputs ou une valeur précise :

    terraform output
    terraform output -raw alb_dns_name
    terraform output private_subnet_id
    terraform output internal_security_group_id
    terraform output target_group_arns

## Tester l'ALB

Quand Student Y a déployé les instances et que les target groups les indiquent Healthy,
tester les deux routes avec le DNS donné par Terraform :

    ALB_DNS=$(terraform output -raw alb_dns_name)
    curl -i "http://$ALB_DNS/nginx/"
    curl -i "http://$ALB_DNS/tomcat/"

Le DNS de l'ALB est attribué par AWS et n'est pas librement choisi. Les chemins sont
définis dans main.tf. Un nom de domaine personnalisé nécessite un domaine et un
enregistrement DNS vers l'ALB ; HTTPS demande également un certificat et un listener
HTTPS.

## Ordre de déploiement et nettoyage

1. Student X applique la partie réseau et l'ALB.
2. Student Y lit les outputs réseau et déploie ses ASG.
3. Vérifier que les instances sont Healthy dans les deux target groups, puis tester les URL.
4. Pour nettoyer, Student Y détruit d'abord ses ASG ; Student X détruit ensuite le réseau
   et l'ALB.

Avant le nettoyage, vérifier le workspace et le plan de destruction :

    terraform workspace show
    terraform plan -destroy
    terraform destroy

La destruction du réseau ne supprime pas le bucket S3 ni la table DynamoDB utilisés par
le backend.
>>>>>>> b50a149 (Network)
