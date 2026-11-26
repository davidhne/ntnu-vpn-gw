#!/usr/bin/env bash
# Installerer / oppdaterer gatewayen (Debian 12/13, f.eks. en Proxmox-LXC) over ssh.
#   ./deploy-gateway.sh [ssh-host]     (standard: NTNU_GW_SSH fra ~/.config/ntnu-gw/config)
# Installerer pakker, kopierer gateway/lxc/ til / og slår på tjenestene.
# /etc/ntnu-vpn/whitelist overskrives ikke hvis den finnes. cookie.env røres aldri.
set -euo pipefail

REPO="$(dirname "$(realpath "$0")")"
CONF="${XDG_CONFIG_HOME:-$HOME/.config}/ntnu-gw/config"
# shellcheck disable=SC1090
[ -f "$CONF" ] && source "$CONF"
HOST="${1:-${NTNU_GW_SSH:-}}"
[ -n "$HOST" ] || { echo "Bruk: $0 <ssh-host>" >&2; exit 1; }

echo "== Kopierer filer til $HOST"
tar -C "$REPO/gateway/lxc" --owner=0 --group=0 --exclude=etc/ntnu-vpn/whitelist -czf - . |
  ssh "$HOST" 'tar -xzf - -C / --no-overwrite-dir'
ssh "$HOST" 'test -f /etc/ntnu-vpn/whitelist' ||
  ssh "$HOST" 'cat > /etc/ntnu-vpn/whitelist' < "$REPO/gateway/lxc/etc/ntnu-vpn/whitelist"

echo "== Pakker og tjenester"
ssh "$HOST" 'set -e
  export DEBIAN_FRONTEND=noninteractive
  dpkg -s openconnect vpnc-scripts nftables curl >/dev/null 2>&1 ||
    { apt-get update -q && apt-get install -y -q openconnect vpnc-scripts nftables curl; }
  test -c /dev/net/tun || echo "ADVARSEL: /dev/net/tun mangler (Proxmox: dev0: /dev/net/tun i LXC-configen)"
  chmod 700 /etc/ntnu-vpn
  chmod 755 /usr/local/sbin/ntnu-vpn-*
  sysctl -q --system >/dev/null 2>&1 || true   # unprivileged LXC: noen nøkler er låst
  systemctl daemon-reload
  systemctl enable -q --now nftables
  systemctl restart nftables
  systemctl enable -q ntnu-vpn.service
  systemctl enable -q --now ntnu-vpn-keepalive.timer
  echo "OK: $(hostname) - tunnel: $(systemctl is-active ntnu-vpn || true)"'

echo "Ferdig. Start tunnelen med: ntnu-gw send"
