#!/bin/bash
set -euo pipefail
umask 077

# --- Config ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="$(dirname "$SCRIPT_DIR")"
LEARN_DIR="/opt/deckbyte-learn-api"
BACKUP_DIR="/opt/backups/deckbyte-learn"
BACKUP_ENV="$INFRA_DIR/.env"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
BACKUP_FILE="deckbyte_learn_${TIMESTAMP}.sql.gz"

# --- Load R2 credentials ---
if [ ! -f "$BACKUP_ENV" ]; then
  echo "ERROR: $BACKUP_ENV not found."
  exit 1
fi
set -a
source "$BACKUP_ENV"
set +a

mkdir -p "$BACKUP_DIR"

# --- 1. Dump the database ---
echo "[$(date)] Starting backup: $BACKUP_FILE"
cd "$LEARN_DIR"
docker compose exec -T db sh -c \
  'pg_dump -U "$POSTGRES_USER" --clean --if-exists "$POSTGRES_DB"' |
  gzip >"$BACKUP_DIR/$BACKUP_FILE"

if [ "$(stat -c%s "$BACKUP_DIR/$BACKUP_FILE")" -lt 1000 ]; then
  echo "ERROR: Backup looks empty. Aborting upload."
  rm -f "$BACKUP_DIR/$BACKUP_FILE"
  exit 1
fi
echo "[$(date)] Dump complete: $(du -h "$BACKUP_DIR/$BACKUP_FILE" | cut -f1)"

# --- 2. Upload to Cloudflare R2 ---
echo "[$(date)] Uploading to R2..."
AWS_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" \
  AWS_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY" \
  aws s3 cp "$BACKUP_DIR/$BACKUP_FILE" \
  "s3://$R2_BUCKET_NAME/deckbyte-learn/$BACKUP_FILE" \
  --endpoint-url "$R2_ENDPOINT"
echo "[$(date)] Upload complete."

# --- 3. Clean up old local backups ---
RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-30}"
find "$BACKUP_DIR" -name "deckbyte_learn_*.sql.gz" -mtime +"$RETENTION_DAYS" -delete

echo "[$(date)] Backup finished successfully."
