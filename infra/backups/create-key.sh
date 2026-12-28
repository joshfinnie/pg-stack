#!/usr/bin/env bash
# Creates the server's upload-only AWS key and saves it to pg-backup.env without showing it.
# Usage: ./create-key.sh [healthchecks-ping-url]
set -euo pipefail

cd "$(dirname "$0")"
env_file=pg-backup.env
if [[ -s $env_file ]]; then
  echo "$env_file already exists, so no key was created" >&2
  exit 1
fi

bucket=$(terraform output -raw bucket)
region=$(terraform output -raw region)
user=$(terraform output -raw uploader)
umask 077
: >"$env_file"
chmod 600 "$env_file"

key=$(aws iam create-access-key --user-name "$user" \
  --query 'AccessKey.[AccessKeyId,SecretAccessKey]' --output text)
read -r id secret <<<"$key"
cat >"$env_file" <<SETTINGS
BACKUP_BUCKET=$bucket
AWS_DEFAULT_REGION=$region
AWS_ACCESS_KEY_ID=$id
AWS_SECRET_ACCESS_KEY=$secret
HEALTHCHECK_URL=${1:-}
SETTINGS
echo "saved access key $id to infra/backups/$env_file"
