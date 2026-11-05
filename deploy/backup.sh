#!/usr/bin/env bash
# Daily PostgreSQL backup of both databases (app + auth) and the roles, kept on the server.
# Run by jazu-backup.timer; can also be run by hand: /opt/jazu/app/deploy/backup.sh
set -euo pipefail
umask 077
BACKUP_DIR=${BACKUP_DIR:-/var/backups/jazu}
KEEP_DAYS=${KEEP_DAYS:-14}
compose=(docker compose -f /opt/jazu/app/deploy/compose.yaml)
stamp=$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$BACKUP_DIR"

for database in masterapp auth; do
  partial="$BACKUP_DIR/.$database-$stamp.dump.partial"
  "${compose[@]}" exec -T db pg_dump -U postgres -d "$database" --format=custom > "$partial"
  # A dump that pg_restore cannot list is broken: fail loudly instead of rotating good ones away.
  "${compose[@]}" exec -T db pg_restore --list < "$partial" > /dev/null
  mv "$partial" "$BACKUP_DIR/$database-$stamp.dump"
done
# Roles and their password hashes (needed to restore into a fresh volume).
"${compose[@]}" exec -T db pg_dumpall -U postgres --globals-only > "$BACKUP_DIR/.globals-$stamp.sql.partial"
mv "$BACKUP_DIR/.globals-$stamp.sql.partial" "$BACKUP_DIR/globals-$stamp.sql"

find "$BACKUP_DIR" -maxdepth 1 -type f \( -name '*.dump' -o -name 'globals-*.sql' \) -mtime +"$KEEP_DAYS" -delete
find "$BACKUP_DIR" -maxdepth 1 -type f -name '.*.partial' -mmin +120 -delete
echo "Backup $stamp done: $(du -sh "$BACKUP_DIR" | cut -f1) in $BACKUP_DIR"
