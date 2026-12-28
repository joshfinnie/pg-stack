output "bucket" {
  description = "Name of the backup bucket"
  value       = aws_s3_bucket.backups.id
}

output "region" {
  description = "Region of the backup bucket"
  value       = var.region
}

output "uploader" {
  description = "IAM user that uploads backups"
  value       = aws_iam_user.uploader.name
}
