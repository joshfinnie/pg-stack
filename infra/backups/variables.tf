variable "bucket_name" {
  description = "Name of the S3 bucket for database backups. Bucket names are shared by all of AWS."
  type        = string
}

variable "region" {
  description = "AWS region for the bucket"
  type        = string
  default     = "us-east-1"
}
