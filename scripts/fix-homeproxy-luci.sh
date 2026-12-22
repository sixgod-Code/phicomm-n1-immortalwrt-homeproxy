#!/bin/sh
# Fix luci-app-homeproxy Client Settings TypeError on LuCI 26.349+ SNAPSHOT:
# "TypeError: hosts.getIPHints is not a function or its return value is not iterable"

set -e

CLIENT_JS="/www/luci-static/resources/view/homeproxy/client.js"
JS_VER="/www/luci-static/argon/js-version"

if [ ! -f "$CLIENT_JS" ]; then
  echo "Error: $CLIENT_JS not found. Is luci-app-homeproxy installed?"
  exit 1
fi

if [ ! -f /root/homeproxy_client.js.bak ]; then
  cp -a "$CLIENT_JS" /root/homeproxy_client.js.bak
  echo "Backup created: /root/homeproxy_client.js.bak"
fi

if grep -q 'data\[2\]?\.hosts' "$CLIENT_JS"; then
  sed -i 's/hosts=data\[2\]?\.hosts/hosts=data[2]/g; s/hosts = data\[2\]?\.hosts/hosts = data[2]/g' "$CLIENT_JS"
  echo "Patched $CLIENT_JS successfully."
else
  echo "Pattern not found (already patched or newer upstream version)."
fi

# Bust LuCI/Argon browser JS cache
if [ -f "$JS_VER" ]; then
  [ -f /root/argon_js-version.bak ] || cp -a "$JS_VER" /root/argon_js-version.bak
  date +%Y%m%d%H%M > "$JS_VER"
  echo "Updated $JS_VER to bust browser cache."
fi

# Ensure dnsmasq confdir and remove invalid routing_port='all'
uci set dhcp.@dnsmasq[0].confdir='/tmp/dnsmasq.d'
uci commit dhcp
if [ "$(uci -q get homeproxy.config.routing_port)" = "all" ]; then
  uci delete homeproxy.config.routing_port
  uci commit homeproxy
  echo "Removed invalid homeproxy.config.routing_port='all' (all ports is default)."
fi

rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/*
/etc/init.d/rpcd restart
/etc/init.d/dnsmasq restart
fw4 check && /etc/init.d/homeproxy restart

echo "All fixes applied! Hard-refresh your browser (Ctrl+Shift+R)."
