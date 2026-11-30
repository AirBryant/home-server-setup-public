#!/bin/bash
# Shared helpers. Sourced by every step script.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -f "$REPO_DIR/config.env" ] || { echo "Missing $REPO_DIR/config.env (copy config.env.example and fill it in)"; exit 1; }
# shellcheck source=/dev/null
source "$REPO_DIR/config.env"
STAMP="$(date +%Y-%m-%d-%H%M%S)"

need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo bash $0"; exit 1; }; }
say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*"; }
die()  { printf '\033[31mSTOP: %s\033[0m\nNothing further was changed.\n' "$*"; exit 1; }
backup() { [ -e "$1" ] && cp -a "$1" "$1.bak-$STAMP" && echo "backed up $1 -> $1.bak-$STAMP" || true; }
# Ask for an exact phrase before doing something important.
confirm_phrase() { local phrase="$1" reply; echo; read -r -p "Type '$phrase' to continue (anything else cancels): " reply; [ "$reply" = "$phrase" ] || die "cancelled by user"; }
require_mounted_array() { findmnt -n -S "$RAID_DEV" -M "$MOUNT_POINT" >/dev/null || die "$MOUNT_POINT is not the mounted array ($RAID_DEV). Run 02-mount.sh first."; }
render() { sed -e "s|@ADMIN_USER@|$ADMIN_USER|g" -e "s|@MOUNT_POINT@|$MOUNT_POINT|g" -e "s|@LAN_IFACE@|$LAN_IFACE|g" -e "s|@SERVER_NAME@|$SERVER_NAME|g" "$1"; }
