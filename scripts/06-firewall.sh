#!/bin/bash
# Step 6: ufw firewall. Blocks all incoming traffic except these services, and only from the home LAN:
#   22/tcp SSH · 445/tcp Samba · 5357/tcp + 3702/udp wsdd · 5353/udp mDNS · 32400/tcp Plex · 32410,32412-32414/udp Plex discovery
# Resets existing ufw rules first (ufw backs them up in /etc/ufw). Undo instantly with: sudo ufw disable
source "$(dirname "$0")/lib.sh"
need_root

say "Lockout check"
# (sudo drops $SSH_CLIENT, so look at live connections instead)
PEERS=$(ss -tnH state established '( sport = :22 or sport = :3389 )' | awk '{print $4}')
if [ -n "$PEERS" ]; then
  echo "Remote sessions are open from: $PEERS"
  echo "Make sure they are inside $LAN_SUBNET4 (SSH stays allowed from there; Remote Desktop does NOT), or you will be cut off."
  confirm_phrase "I AM ON THE LAN"
else
  echo "No SSH session detected (running at the console)."
fi

apt-get install -y ufw
say "Old rules (cleared next)"; ufw show added || true
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
for SRC in $LAN_SUBNET4 $LAN_SUBNET6; do
  ufw allow from "$SRC" to any port 22                proto tcp comment 'SSH'
  ufw allow from "$SRC" to any port 445               proto tcp comment 'Samba'
  ufw allow from "$SRC" to any port 5357              proto tcp comment 'wsdd (Windows discovery)'
  ufw allow from "$SRC" to any port 3702              proto udp comment 'wsdd (Windows discovery)'
  ufw allow from "$SRC" to any port 5353              proto udp comment 'mDNS/Avahi (Mac discovery)'
  ufw allow from "$SRC" to any port 32400             proto tcp comment 'Plex'
  ufw allow from "$SRC" to any port 32410,32412:32414 proto udp comment 'Plex local discovery (GDM)'
done
ufw --force enable
say "Result"; ufw status verbose
