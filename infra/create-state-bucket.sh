#!/usr/bin/env bash
# Creates the private S3 bucket for Terraform state and saves its name to state.hcl.
# Usage: ./create-state-bucket.sh BUCKET [REGION]
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 BUCKET [REGION]" >&2
  exit 2
fi

cd "$(dirname "$0")"
bucket=$1
region=${2:-us-east-1}
settings=state.hcl
if [[ -s $settings ]]; then
  echo "infra/$settings already exists, so nothing was changed" >&2
  exit 1
fi

export AWS_DEFAULT_REGION=$region
account=$(aws sts get-caller-identity --query Account --output text)
owned=(--bucket "$bucket" --expected-bucket-owner "$account")

if ! aws s3api head-bucket "${owned[@]}" >/dev/null 2>&1; then
  location=()
  if [[ $region != us-east-1 ]]; then
    location=(--create-bucket-configuration "LocationConstraint=$region")
  fi
  aws s3api create-bucket --bucket "$bucket" ${location[@]+"${location[@]}"} >/dev/null
fi

aws s3api put-public-access-block "${owned[@]}" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-versioning "${owned[@]}" --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption "${owned[@]}" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-bucket-policy "${owned[@]}" --policy "$(
  cat <<POLICY
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Deny",
    "Principal": "*",
    "Action": "s3:*",
    "Resource": ["arn:aws:s3:::$bucket", "arn:aws:s3:::$bucket/*"],
    "Condition": {"Bool": {"aws:SecureTransport": "false"}}
  }]
}
POLICY
)"

cat >"$settings" <<SETTINGS
bucket = "$bucket"
region = "$region"
SETTINGS
echo "Created $bucket and saved its name to infra/$settings"
