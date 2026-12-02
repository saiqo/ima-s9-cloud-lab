resource "random_id" "bucket_suffix" {
  byte_length = 4
}

# Custom S3 bucket for storing files
resource "aws_s3_bucket" "storage" {
  bucket        = "${var.bucket_prefix}-${random_id.bucket_suffix.hex}"
  force_destroy = true

  tags = {
    Name = "${var.bucket_prefix}-${random_id.bucket_suffix.hex}"
    Pair = var.student_pair
    Lab  = "Lab7"
  }
}

# Create a public access block for the S3 bucket
resource "aws_s3_bucket_public_access_block" "storage" {
  bucket = aws_s3_bucket.storage.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Disable ACLs for the S3 bucket (recommanded by AWS)
# Each file uploaded to the bucket will be owned by the bucket owner, regardless of who uploaded it.
# Acess will be managed by IAM policies and bucket policies.
resource "aws_s3_bucket_ownership_controls" "storage" {
  bucket = aws_s3_bucket.storage.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Default server-side encryption using S3-managed keys (SSE-S3)
resource "aws_s3_bucket_server_side_encryption_configuration" "storage" {
  bucket = aws_s3_bucket.storage.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Enable versioning to keep previous versions and delete markers
resource "aws_s3_bucket_versioning" "storage" {
  bucket = aws_s3_bucket.storage.id
  versioning_configuration {
    status = "Enabled"
  }
}

# Lifecycle rules: expire noncurrent versions (7d), abort multipart (1d), remove expired delete markers
resource "aws_s3_bucket_lifecycle_configuration" "storage" {
  bucket = aws_s3_bucket.storage.id
  rule {
    id     = "expire-noncurrent-and-abort-multipart"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 7
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
  rule {
    id     = "remove-expired-delete-markers"
    status = "Enabled"
    filter {}
    expiration {
      expired_object_delete_marker = true
    }
  }
  depends_on = [aws_s3_bucket_versioning.storage]
}
