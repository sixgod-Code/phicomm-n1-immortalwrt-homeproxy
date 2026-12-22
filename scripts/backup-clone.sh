#!/bin/sh
# Export / Restore a 1:1 cold-standby configuration tarball for Phicomm N1 ImmortalWrt
# Usage:
#   Backup  : sh backup-clone.sh backup  /tmp/n1_master_config.tar.gz
#   Restore : sh backup-clone.sh restore /tmp/n1_master_config.tar.gz <NEW_LAN_IP>

set -e

MODE="${1:-}"
ARCHIVE="${2:-/tmp/n1_master_config.tar.gz}"
NEW_IP="${3:-}"

case "$MODE" in
  backup)
    echo "Exporting N1 master configuration to $ARCHIVE ..."
    ITEMS="/etc/config/homeproxy /etc/config/dhcp /etc/config/firewall /etc/config/network /etc/config/system /etc/config/luci /etc/dropbear/authorized_keys /etc/sysctl.d/99-disable-ipv6.conf /www/luci-static/resources/view/homeproxy/client.js"
    EXISTING=""
    for p in $ITEMS /etc/config/openclash /etc/openclash/config; do
      [ -e "$p" ] && EXISTING="$EXISTING $p"
    done
    tar czf "$ARCHIVE" $EXISTING
    ls -lh "$ARCHIVE"
    echo "Backup complete! Copy this archive to a safe local machine."
    ;;
  restore)
    if [ ! -f "$ARCHIVE" ]; then
      echo "Archive not found: $ARCHIVE"
      exit 1
    fi
    echo "Restoring N1 master configuration from $ARCHIVE ..."
    tar xzf "$ARCHIVE" -C /
    if [ -n "$NEW_IP" ]; then
      uci set network.lan.ipaddr="$NEW_IP"
      uci set network.lan.netmask='255.255.255.0'
      uci commit network
      echo "Updated LAN IP to $NEW_IP/24"
    fi
    # Ensure OpenClash stays dormant if HomeProxy is primary
    if uci -q get openclash.config.enable >/dev/null 2>&1; then
      uci set openclash.config.enable='0'
      uci commit openclash
    fi
    fw4 check
    echo "Restore complete! Run: sync && (sleep 1; reboot) &"
    ;;
  *)
    echo "Usage:"
    echo "  $0 backup  /tmp/n1_master_config.tar.gz"
    echo "  $0 restore /tmp/n1_master_config.tar.gz [NEW_LAN_IP]"
    exit 1
    ;;
esac
