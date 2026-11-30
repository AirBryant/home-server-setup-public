# Home server setup

Rebuild scripts and notes for a home server: Ubuntu 26.04 LTS on an AOOSTAR WTR Max (Ryzen 7 8845HS), with two 16 TB drives in an mdadm RAID 1 mirror.

It provides:
- **Samba shares** for Windows and Mac backups, a shared folder and media. Macs get proper compatibility settings (`fruit`).
- **Network discovery**, so the server shows up in Windows File Explorer (wsdd) and Mac Finder (Avahi).
- **Plex Media Server** from Plex's official apt repo, serving media from the array.
- **A ufw firewall** that only lets in the home network.

Everything is scripted and safe to re-run. Every script reads its settings from `config.env`.

## Layout

| Path | What |
| --- | --- |
| `config.env` | Your settings: user, hostname, LAN, disks, alert email. Public repo: copy `config.env.example` |
| `scripts/00-audit.sh` | **Read-only** health check. Run this first, every time |
| `scripts/01-raid.sh` | Creates or reuses the RAID 1 array and writes `mdadm.conf`. ⚠️ Can erase disks; see below |
| `scripts/02-mount.sh` | Mounts the array via fstab |
| `scripts/03-plex.sh` | Plex repo (key fingerprint checked) and install |
| `scripts/04-folders.sh` | Folder layout and permissions on the array |
| `scripts/05-samba.sh` | Samba shares, wsdd, Avahi |
| `scripts/06-firewall.sh` | ufw rules |
| `scripts/07-media-tidy.sh` | Optional: nightly Plex cleanup of new media (`scripts/media-tidy.py`, settings in `/etc/media-tidy.conf`) |
| `templates/` | `smb.conf` and the `wsdd.service` file the scripts install |
| `docs/ubuntu-install.md` | Installing Ubuntu from scratch, before any of this |
| `docs/history.md` | What went wrong in the first attempt and how it was diagnosed |
| `docs/troubleshooting.md` | Degraded array, failed mount, share problems |
| `docs/todo.md` | Optional and deferred tasks |

## Full rebuild from scratch

1. Install Ubuntu by following [docs/ubuntu-install.md](docs/ubuntu-install.md).
2. Get this repo onto the server:
   ```
   sudo apt install -y git gh
   gh auth login
   gh repo clone <you>/<this-repo> ~/home-server-setup
   cd ~/home-server-setup
   ```
3. Check `config.env`, especially `RAID_DISKS`. On a rebuild, disk IDs change if the drives were replaced. Find the current ones with `ls -l /dev/disk/by-id/ | grep ata-`.
4. Run the audit, then the steps in order. Read each script's header comment first.
   ```
   sudo bash scripts/00-audit.sh
   sudo bash scripts/01-raid.sh
   sudo bash scripts/02-mount.sh
   sudo bash scripts/03-plex.sh
   sudo bash scripts/04-folders.sh
   sudo bash scripts/05-samba.sh
   sudo bash scripts/06-firewall.sh
   ```
5. Finish the Plex libraries in the browser (03-plex.sh prints the steps). Then test the shares from Windows and the Mac.
6. Optional: `sudo bash scripts/07-media-tidy.sh` for the nightly cleanup of new media. Run it after the media is copied back, so the restored library is marked as already tidy.

## Starting over on a machine in an unknown state

Don't reinstall or reformat anything until you've run `sudo bash scripts/00-audit.sh` and read its output. Then start at the first row below that matches:

| Audit shows | Meaning | Start at |
| --- | --- | --- |
| RAID disks `MISSING`, or wrong disks listed | `config.env` IDs don't match the hardware | Fix `RAID_DISKS` |
| No `md0`; both disks show **no** RAID superblock or signatures | Brand-new or wiped disks | `01-raid.sh` (creates the array and **erases both disks**) |
| `md0` exists, `[UU]`, has ext4 | Array is fine | `01-raid.sh` (only reuses the array and writes `mdadm.conf`; no data touched) |
| `md0` shows `[U_]` / `degraded` | A disk failed or dropped out | [docs/troubleshooting.md](docs/troubleshooting.md). Don't run 01 |
| Disks have other partitions or filesystems | Not from this setup | Stop. Check what's on them. 01 will refuse to run |
| Array fine but not mounted; fstab or `mnt-storage.mount` errors | Bad fstab line (the original failure) | `02-mount.sh` |
| `mdmonitor` failed, or `mdadm.conf` empty | No `MAILADDR`/`ARRAY` line | `01-raid.sh` |
| Samba has `[printers]`, guest access, or shares pointing to wrong paths | Leftover default or old config | `05-samba.sh` |
| No Plex repo listed | Plex won't update | `03-plex.sh` |
| `ufw` inactive | No firewall | `06-firewall.sh` |

## Safety rules the scripts follow

- **Nothing destructive happens without a typed phrase.** `01-raid.sh` only creates an array when both disks are completely blank, and you must type `ERASE BOTH DISKS`. It never wipes a disk that has anything on it; it stops and tells you instead.
- Disks are picked by `/dev/disk/by-id/`, never by `sda`/`sdb`. Those letters change between boots; on this hardware a card reader sits between the two drives.
- Every config file is backed up as `<file>.bak-<timestamp>` before it's changed.
- Every step checks its work: `findmnt --verify`, `testparm`, and the Plex key fingerprint.
