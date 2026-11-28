#!/bin/bash
# Step 1: RAID 1 array + mdadm.conf.
#
# This script decides what to do from what it finds on the two disks in RAID_DISKS:
#   A) Both disks already belong to the same array  -> assemble it (NO data touched).
#   B) Both disks completely blank                  -> CREATE a new array and filesystem.
#                                                     *** ERASES BOTH DISKS *** (asks you to type a phrase first)
#   C) Anything else (old partitions, one disk in an array, other filesystems)
#                                                   -> STOP. Nothing is changed. Investigate by hand.
# It never wipes a disk that has anything on it.
source "$(dirname "$0")/lib.sh"
need_root

say "Installing mdadm (if missing)"
dpkg -s mdadm >/dev/null 2>&1 || { apt-get update && apt-get install -y mdadm; }

say "Checking the configured disks"
set -- $RAID_DISKS
[ $# -eq 2 ] || die "RAID_DISKS must list exactly two disks (has $#)"
ROOT_DISK=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)" 2>/dev/null || true)
for d in "$@"; do
  [ -b "$d" ] || die "$d does not exist. Check the IDs with: ls -l /dev/disk/by-id/"
  k=$(basename "$(readlink -f "$d")")
  [ "$k" != "$ROOT_DISK" ] || die "$d is the OS disk ($k)!"
  # A mounted partition on the disk itself is a problem; the array (raid1 child) being mounted is fine.
  ! lsblk -nro TYPE,MOUNTPOINT "$d" | awk '$1 !~ /^raid/ && $2 != ""' | grep -q . || die "$d (or a partition on it) is mounted"
  echo "$d -> /dev/$k  $(lsblk -dno SIZE,MODEL,SERIAL "$d")"
done
D1="$1"; D2="$2"

uuid_of() { mdadm --examine "$1" 2>/dev/null | awk '/Array UUID/{print $4}'; }
U1=$(uuid_of "$D1"); U2=$(uuid_of "$D2")

if [ -n "$U1" ] && [ "$U1" = "$U2" ]; then
  say "Case A: both disks are members of array $U1. Reusing it; no data is touched."
  if ! mdadm --detail "$RAID_DEV" >/dev/null 2>&1; then
    mdadm --assemble "$RAID_DEV" "$D1" "$D2"
  fi
  if [ -z "$(blkid -p -o value -s TYPE "$RAID_DEV" 2>/dev/null)" ]; then
    warn "The array exists but has NO filesystem (an earlier attempt stopped before formatting)."
    [ -z "$(wipefs -n "$RAID_DEV")" ] || die "$RAID_DEV has unknown signatures: $(wipefs -n "$RAID_DEV")"
    echo "Formatting it erases nothing that is readable, since there is no filesystem, but it is still irreversible."
    confirm_phrase "FORMAT ARRAY"
    mkfs.ext4 -m "$RESERVED_PCT" -L storage "$RAID_DEV"
  fi
elif [ -z "$U1" ] && [ -z "$U2" ]; then
  for d in "$D1" "$D2"; do
    sig=$(wipefs -n "$d"); parts=$(lsblk -no NAME "$d" | tail -n +2)
    [ -z "$sig$parts" ] || die "$d is not blank:
$sig
$parts
If you are SURE nothing on it is needed, wipe it yourself (sudo wipefs -a $d) and re-run. This script never does that."
  done
  say "Case B: both disks are blank. Ready to CREATE a new RAID 1 array."
  warn "THIS ERASES BOTH DISKS: $D1 and $D2"
  confirm_phrase "ERASE BOTH DISKS"
  mdadm --create "$RAID_DEV" --run --level=1 --raid-devices=2 --metadata=1.2 "$D1" "$D2"
  mkfs.ext4 -m "$RESERVED_PCT" -L storage "$RAID_DEV"
  echo "The mirror now syncs in the background (about a day for 16 TB). It is usable right away."
else
  die "The disks are in an unexpected state (array UUIDs: '${U1:-none}' and '${U2:-none}').
One disk may be from another array, or the array may be degraded. See docs/troubleshooting.md. Nothing was changed."
fi

say "Writing /etc/mdadm/mdadm.conf"
ARRAY_LINE=$(mdadm --detail --scan "$RAID_DEV")
[ -n "$ARRAY_LINE" ] || die "mdadm --detail --scan returned nothing"
backup /etc/mdadm/mdadm.conf
cat > /etc/mdadm/mdadm.conf <<CONF
# mdadm.conf - written by home-server-setup/scripts/01-raid.sh
DEVICE partitions containers
HOMEHOST <system>
MAILADDR $ALERT_EMAIL
$ARRAY_LINE
CONF
cat /etc/mdadm/mdadm.conf
update-initramfs -u
systemctl reset-failed mdmonitor.service 2>/dev/null || true
systemctl restart mdmonitor.service
say "Result"; cat /proc/mdstat; systemctl is-active mdmonitor
