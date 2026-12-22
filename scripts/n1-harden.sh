#!/bin/sh
# Phicomm N1 ImmortalWrt (k6.12 / apk) Single-Arm Side-Router Hardening Script
# Usage: sh n1-harden.sh <STATIC_LAN_IP> <GATEWAY_IP>
# Example: sh n1-harden.sh 192.168.1.3 192.168.1.1

set -e

LAN_IP="${1:-}"
GW_IP="${2:-}"

if [ -z "$LAN_IP" ] || [ -z "$GW_IP" ]; then
  echo "Usage: $0 <STATIC_LAN_IP> <GATEWAY_IP>"
  echo "Example: $0 192.168.1.3 192.168.1.1"
  exit 1
fi

echo "[1/7] Switching apk repository to mirrors.pku.edu.cn (removing broken /video/ feed)..."
if [ -f /etc/apk/repositories.d/distfeeds.list ]; then
  cp -a /etc/apk/repositories.d/distfeeds.list /etc/apk/repositories.d/distfeeds.list.bak
  sed -i 's|https\?://[^/]*immortalwrt[^/]*/|https://mirrors.pku.edu.cn/immortalwrt/|g' /etc/apk/repositories.d/distfeeds.list
  sed -i 's|https\?://mirrors\.vsean\.net/openwrt|https://mirrors.pku.edu.cn/immortalwrt|g' /etc/apk/repositories.d/distfeeds.list
  sed -i '/\/video\/packages\.adb/d' /etc/apk/repositories.d/distfeeds.list
fi

echo "[2/7] Setting timezone Asia/Shanghai and disabling daily coremark cron..."
uci set system.@system[0].timezone='CST-8'
uci set system.@system[0].zonename='Asia/Shanghai'
uci commit system
if [ -f /etc/crontabs/root ]; then
  cp -a /etc/crontabs/root /etc/crontabs/root.bak
  sed -i '/coremark/d' /etc/crontabs/root
fi

echo "[3/7] Disabling default open Wi-Fi AP & brcmfmac log spam..."
if uci -q show wireless.radio0 >/dev/null 2>&1; then
  uci set wireless.radio0.disabled='1'
  uci -q set wireless.default_radio0.disabled='1' || true
  uci commit wireless
fi
if [ -f /etc/modules.d/brcmfmac ]; then
  mv /etc/modules.d/brcmfmac /root/brcmfmac.module.disabled
fi

echo "[4/7] Disabling IPv6 and unused services..."
cat <<'EOF' > /etc/sysctl.d/99-disable-ipv6.conf
net.ipv6.conf.all.disable_ipv6=1
net.ipv6.conf.default.disable_ipv6=1
net.ipv6.conf.lo.disable_ipv6=1
EOF
sysctl -p /etc/sysctl.d/99-disable-ipv6.conf || true

for svc in ksmbd wsdd2 avahi-daemon nlbwmon ttyd odhcpd; do
  if [ -x "/etc/init.d/$svc" ]; then
    "/etc/init.d/$svc" stop 2>/dev/null || true
    "/etc/init.d/$svc" disable 2>/dev/null || true
  fi
done

echo "[5/7] Configuring single-arm LAN ($LAN_IP -> GW $GW_IP) and DHCP off..."
uci set network.lan.proto='static'
uci set network.lan.ipaddr="$LAN_IP"
uci set network.lan.netmask='255.255.255.0'
uci set network.lan.gateway="$GW_IP"
uci -q delete network.lan.dns || true
uci add_list network.lan.dns="$GW_IP"
uci add_list network.lan.dns='223.5.5.5'
uci set network.lan.delegate='0'
uci commit network

uci set dhcp.lan.ignore='1'
uci set dhcp.lan.dhcpv6='disabled'
uci set dhcp.lan.ra='disabled'
uci set dhcp.@dnsmasq[0].confdir='/tmp/dnsmasq.d'
uci commit dhcp

echo "[6/8] Configuring fw4 (single-arm asymmetric 500M+ bypass: masq=0, flow offloading OFF)..."
# Note: masq='0' eliminates N1 single-NIC RX FIFO overflow on 500M+ domestic direct traffic
# (tested on iKuai/OpenWrt main routers). If your main router drops asymmetric LAN return traffic,
# simply revert: uci set firewall.@zone[0].masq='1' && uci commit firewall && /etc/init.d/firewall restart
uci set firewall.@defaults[0].flow_offloading='0'
uci set firewall.@defaults[0].flow_offloading_hw='0'
uci set firewall.@defaults[0].fullcone='0'
uci set firewall.@defaults[0].fullcone6='0'
uci set firewall.@defaults[0].syn_flood='0'
uci set firewall.@defaults[0].drop_invalid='0'
uci set firewall.@zone[0].masq='0'
uci set firewall.@zone[0].mtu_fix='0'
uci commit firewall

echo "[7/8] Tuning kernel BBR+fq, 16MB socket buffers, anti-ECN/PMTU blackhole, eth0 ring (1024) & RFS (4096)..."
echo "sch_fq" > /etc/modules.d/99-sch-fq
modprobe sch_fq 2>/dev/null || true

cat <<'EOF' > /etc/sysctl.d/99-n1-network-tune.conf
# Single-arm bypass router asymmetric routing & zero-redirect
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.br-lan.send_redirects = 0
net.ipv4.conf.eth0.send_redirects = 0
net.netfilter.nf_conntrack_tcp_be_liberal = 1

# BBR + Fair Queueing pacing + high-RTT BDP socket buffers (16MB)
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.ipv4.tcp_rmem = 4096 262144 16777216
net.ipv4.tcp_wmem = 4096 262144 16777216

# Prevent mobile (iOS/Android) upload stalls & PPPoE PMTU blackholes
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_ecn = 0
net.ipv4.tcp_slow_start_after_idle = 0
EOF
sysctl -p /etc/sysctl.d/99-n1-network-tune.conf || true

if [ -f /etc/rc.local ]; then
  [ -f /etc/rc.local.bak ] || cp -a /etc/rc.local /etc/rc.local.bak
  if ! grep -q "ethtool -G eth0 rx 1024 tx 1024" /etc/rc.local; then
    sed -i '/^exit 0/i (sleep 10; ethtool -G eth0 rx 1024 tx 1024 2>/dev/null || true; sleep 3; echo 4096 > /sys/class/net/eth0/queues/rx-0/rps_flow_cnt 2>/dev/null || true) &' /etc/rc.local
  fi
fi

echo "[8/8] Done! Please reboot cleanly to apply network changes safely on Amlogic eth0:"
echo "      sync && (sleep 1; reboot) &"
