#!/bin/bash
# Export a public copy of this repo WITHOUT personal details, then scan it for leaks.
#   bash make-public.sh            -> refreshes ../home-server-setup-public (commit/push it yourself)
# Personal values come from config.env, so the scan always checks the current ones.
set -euo pipefail
SRC="$(cd "$(dirname "$0")" && pwd)"
DST="${1:-$SRC/../home-server-setup-public}"
source "$SRC/config.env"

mkdir -p "$DST"
rsync -a --delete --exclude='.git/' --exclude='config.env' --exclude='audit-*.txt' --exclude='.gitignore' "$SRC/" "$DST/"
# The public repo must never accept a real config file.
printf 'config.env\naudit-*.txt\n*.bak-*\n__pycache__/\n' > "$DST/.gitignore"

# Leak scan: every personal value in config.env, plus the LAN IP prefix and disk serials.
PATTERNS=("$ADMIN_USER" "$SERVER_NAME" "$ALERT_EMAIL" "${LAN_SUBNET4%.*}" "${ALERT_EMAIL%@*}")
for d in $RAID_DISKS; do PATTERNS+=("${d##*_}"); done
LEAK=0
for p in "${PATTERNS[@]}"; do
  [ -n "$p" ] || continue
  if grep -rIniF --exclude-dir=.git -- "$p" "$DST"; then echo "^^ LEAK: '$p'"; LEAK=1; fi
done
[ $LEAK -eq 0 ] && echo "Leak scan clean: $DST" || { echo "Fix the leaks above before publishing."; exit 1; }
