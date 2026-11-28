# Troubleshooting

Always start with `sudo bash scripts/00-audit.sh`; it changes nothing.

## Degraded array (`[U_]` or `[_U]` in /proc/mdstat)

One disk failed or dropped out. **The data is still there on the other disk.** Don't run `01-raid.sh`, `mdadm --create`, or `mkfs`.

1. See which disk is missing: `sudo mdadm --detail /dev/md0`.
2. Check the missing disk's health: `sudo smartctl -a /dev/disk/by-id/<id>` (install `smartmontools` first).
3. **Disk dropped out but looks healthy** (a cable or bay issue): `sudo mdadm /dev/md0 --re-add /dev/disk/by-id/<id>`. The bitmap makes the resync quick.
4. **Disk is dead:**
   - Replace it.
   - Find the new disk's ID.
   - Check it's blank: `sudo wipefs -n <id>`.
   - Add it: `sudo mdadm /dev/md0 --add /dev/disk/by-id/<new-id>`.
   - Update `RAID_DISKS` in `config.env`.
5. Watch the rebuild with `watch cat /proc/mdstat`. It takes about a day for 16 TB.

## Array not mounted

- Check `journalctl -b -u mnt-storage.mount`. An "unknown filesystem type" error means a typo in fstab. Run `sudo bash scripts/02-mount.sh`.
- No `md0` at all after boot: `sudo mdadm --assemble --scan`, then run `01-raid.sh`. It reuses the array and fixes `mdadm.conf` and the initramfs.

## `01-raid.sh` says the disks are in an unexpected state

This happens when one disk has a RAID superblock and the other doesn't, or the two belong to different arrays. Check each one with `sudo mdadm --examine <id>`. If one disk holds a good copy of the data, it can run alone as a degraded array: `sudo mdadm --assemble --run /dev/md0 <that-id>`. Then add the other disk as in "Degraded array" above. Don't wipe anything until you know which disk has the data.

## Shares not visible or can't log in

- Connect by address instead of browsing: `\\<server-ip>` on Windows, `smb://<server-ip>` on Mac.
- Wrong password: `sudo smbpasswd <user>`. The Samba password is separate from the Linux login.
- Server not shown in Windows "Network": `systemctl status wsdd`, and check that `LAN_IFACE` in `config.env` matches `ip -br a`.
- Works with the firewall off but not on (`sudo ufw disable` to test, then `sudo ufw enable`): the client's address is outside `LAN_SUBNET4`.

## Plex can't see files

New files must be readable by group `plex`. Copying in through the Media share handles this. For files copied in another way, run:
`sudo chgrp -R plex <path> && sudo chmod -R g+rX <path>`.
