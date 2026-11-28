# History: the first attempt and how it was diagnosed

The first setup attempt (Oct 2026) left the server half-working. On 2026-11-28 it was audited read-only before anything was changed, then repaired step by step without reformatting the array. This page records what was found, so the same mistakes are easy to spot next time. `scripts/00-audit.sh` checks for all of them.

## How it was diagnosed

1. **Read-only checks first.** These were `lsblk`, `/proc/mdstat`, `/sys/block/md0/md/*`, fstab, `mdadm.conf`, `systemctl --failed`, `journalctl -u mnt-storage.mount`, installed packages, `smb.conf`, and listening ports.
2. **Root-only checks, also read-only.** These were `mdadm --detail`/`--examine`, `dumpe2fs -h`, and `debugfs -R 'ls -l /'`. The last one lists the filesystem's contents without mounting it. It showed the array held only `lost+found`, so nothing was at risk.
3. **The shell history** (`~/.bash_history`) showed exactly which commands had been run: one `mdadm --create`, one `mkfs.ext4`, and so on. That ruled out the array having been re-created over data.

## What was wrong

| Problem | Symptom | Cause | Fix |
| --- | --- | --- | --- |
| Array never mounted | `mnt-storage.mount` failed: `unknown filesystem type 'etx4'` | Typo in the fstab line | `02-mount.sh` writes the line itself and runs `findmnt --verify` |
| `mdadm.conf` empty (0 bytes) | `mdmonitor.service` failed: "No mail address or alert command", so no alerts on a dead drive | `mdadm --detail --scan \| sudo tee /etc/mdadm/mdadm.conf` was re-run without `-a`, after an earlier run had written nothing useful | `01-raid.sh` writes `ARRAY` + `MAILADDR` and rebuilds the initramfs |
| Stray `~/mnt/md0`, `~/mnt/Plex`, `~/mnt/storage`, `~/etc/mdadm` | Empty root-owned folders in the home folder | Commands like `sudo mount /dev/md0 mnt/md0` with relative paths (no leading `/`) run from the home folder | Always use absolute paths; the scripts do |
| Samba `[Plex]` share broken | Share points at a non-existent folder | `path = home/<user>/mnt/md0/`, relative again | Template uses `@MOUNT_POINT@` |
| Shared folder on the OS drive | `[SharedFolder]` was in the home folder, not on the array | Set up before the array was mounted | Shares all live under the array |
| `._*` and `.DS_Store` files everywhere | Mac junk files in shares | Samba had no `fruit` (Mac compatibility) config | `vfs objects = fruit streams_xattr` |
| Guest access on | `map to guest = bad user`, `usershare allow guests = yes` | Ubuntu defaults | `map to guest = never`, `restrict anonymous = 2` |
| Plex never updated | Installed from a downloaded `.deb`, no apt repo | Plex's older instructions and key no longer match | `03-plex.sh` adds the repo with the v2 key, fingerprint checked |
| No firewall | `ufw` installed but inactive | Never enabled | `06-firewall.sh` |
| `wsdd` installed but not running | Server not visible in Windows "Network" | The Ubuntu `wsdd` package has no systemd service file | `templates/wsdd.service.tmpl` |
| A file literally named `sudo apt update` in the home folder | | `... > "sudo apt update"`-style typo redirected output into a file | Deleted |

## Things that looked alarming but were fine

- **The array was healthy all along:** `[UU]`, `clean`, `mismatch_cnt 0`, matching event counts on both disks.
- **Constant disk noise after the first proper mount** was `ext4lazyinit` finishing the new filesystem's setup in the background. It's normal for a fresh large ext4 filesystem and stops by itself.
- The two drives show up as `sda` and `sdc`, not `sda`/`sdb`, because a card reader takes `sdb`. This is why the scripts use `/dev/disk/by-id/`.
