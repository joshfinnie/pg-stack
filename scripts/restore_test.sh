#!/bin/bash
# Restores a backup into a temporary PostgreSQL container to prove that it works.
# Run it on your own computer. It never touches the real server.
# Usage: ./restore_test.sh backup.sql.gz
#        ./restore_test.sh s3://bucket     (newest daily backup, needs AWS read access)
set -euo pipefail
umask 077

if [[ $# -ne 1 ]]; then
	echo "Usage: $0 backup.sql.gz | s3://bucket" >&2
	exit 2
fi

work=$(mktemp -d)
container=
cleanup() {
	[[ -z $container ]] || docker rm -f "$container" >/dev/null
	rm -rf "$work"
}
trap cleanup EXIT

backup=$1
if [[ $1 == s3://* ]]; then
	bucket=${1#s3://}
	bucket=${bucket%%/*}
	key=$(aws s3api list-objects-v2 --bucket "$bucket" --prefix daily/ \
		--query 'sort_by(Contents, &LastModified)[-1].Key' --output text)
	backup=$work/backup.sql.gz
	aws s3 cp --only-show-errors "s3://$bucket/$key" "$backup"
	echo "Testing $key"
fi

gunzip -c "$backup" >"$work/backup.sql"
if [[ $(tail -n 5 "$work/backup.sql") != *'PostgreSQL database cluster dump complete'* ]]; then
	echo "FAILED: the backup is incomplete" >&2
	exit 1
fi

container=$(docker run -d --network none --tmpfs /var/lib/postgresql/data \
	-e POSTGRES_HOST_AUTH_METHOD=trust postgres:16)
for _ in $(seq 60); do
	# The image starts a temporary server first, which does not listen on TCP.
	docker exec "$container" pg_isready -q -h 127.0.0.1 -U postgres && break
	sleep 1
done

docker exec -i "$container" psql -q -h 127.0.0.1 -U postgres -d postgres \
	<"$work/backup.sql" >/dev/null 2>"$work/errors"
# The postgres role is in every dump and always exists already.
if grep -E 'ERROR|FATAL' "$work/errors" | grep -v 'role "postgres" already exists'; then
	echo "FAILED: the restore had errors" >&2
	exit 1
fi

query() { docker exec "$container" psql -h 127.0.0.1 -U postgres -d "$1" -Atc "$2"; }
query postgres 'SELECT datname FROM pg_database WHERE NOT datistemplate ORDER BY 1' >"$work/databases"
{
	echo postgres
	sed -nE 's/^CREATE DATABASE ("([^"]+)"|([^ "]+)) .*/\2\3/p' "$work/backup.sql"
} >"$work/expected"
while read -r database; do
	grep -qxF "$database" "$work/databases" ||
		{ echo "FAILED: $database is missing" >&2; exit 1; }
	query "$database" 'ANALYZE' >/dev/null
	query "$database" "SELECT '$database: ' || count(*) || ' tables, about ' ||
		coalesce(sum(n_live_tup), 0) || ' rows' FROM pg_stat_user_tables"
done <"$work/expected"
echo "The backup restores correctly"
