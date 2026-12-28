#!/bin/bash
# Backs up every database and role to ~/backups, then to S3 if ~/.config/pg-backup.env exists.
set -euo pipefail
umask 077

backup_dir=$HOME/backups
settings=$HOME/.config/pg-backup.env
HEALTHCHECK_URL=
partial=

finish() {
	status=$?
	[[ -z $partial ]] || rm -f "$partial"
	if [[ $status -ne 0 ]]; then
		echo "Backup FAILED: $(date -Is)" >&2
	fi
	if [[ -n $HEALTHCHECK_URL ]]; then
		curl -fsS -m 10 --retry 3 -o /dev/null "$HEALTHCHECK_URL/$status" ||
			echo "Could not report to the health check" >&2
	fi
}
trap finish EXIT

if [[ -f $settings ]]; then
	set -a
	# shellcheck source=/dev/null
	. "$settings"
	set +a
fi

mkdir -p "$backup_dir"
today=$(date +%F)
backup=$backup_dir/all-$today.sql.gz
partial=$(mktemp "$backup_dir/.partial.XXXXXX")

docker exec pg-core pg_dumpall -U postgres | gzip >"$partial"
ending=$(gunzip -c "$partial" | tail -n 5)
if [[ $ending != *'PostgreSQL database cluster dump complete'* ]]; then
	echo "The dump is incomplete" >&2
	exit 1
fi
mv "$partial" "$backup"
partial=
echo "Backup complete: $backup"

find "$backup_dir" -name 'all-*.sql.gz' -mtime +30 -delete

if [[ -f $settings ]]; then
	aws s3 cp --only-show-errors "$backup" "s3://$BACKUP_BUCKET/daily/all-$today.sql.gz"
	# Replaced every night, so it ends up as the last backup of the month.
	aws s3 cp --only-show-errors "$backup" "s3://$BACKUP_BUCKET/monthly/all-${today%-*}.sql.gz"
	echo "Uploaded to $BACKUP_BUCKET"
fi
