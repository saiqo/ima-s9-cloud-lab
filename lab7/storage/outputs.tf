output "bucket_name" {
  description = "Nom du bucket S3 créé pour le Lab 7"
  value       = aws_s3_bucket.storage.bucket
}

output "bucket_arn" {
  description = "ARN du bucket S3 créé pour le Lab 7"
  value       = aws_s3_bucket.storage.arn
}
