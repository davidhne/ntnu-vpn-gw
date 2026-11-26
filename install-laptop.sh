#!/usr/bin/env bash
# Installerer ntnu-gw på laptopen:
#  - venv med openconnect-sso (innloggingsmotoren, Qt WebEngine) i ~/.local/share/openconnect-sso/venv
#  - symlink ~/.local/bin/ntnu-gw -> gateway/laptop/ntnu-gw i dette repoet
#  - ~/.config/ntnu-gw/config fra config.example (hvis den ikke finnes)
# Kan kjøres på nytt (oppdaterer venv-et).
set -euo pipefail

REPO="$(dirname "$(realpath "$0")")"
VENV="${OCSSO_VENV:-$HOME/.local/share/openconnect-sso/venv}"
BIN="${BIN_DIR:-$HOME/.local/bin}"
CONF_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/ntnu-gw"

command -v python3 >/dev/null || { echo "Trenger python3" >&2; exit 1; }
command -v ssh >/dev/null || { echo "Trenger ssh" >&2; exit 1; }

echo "== venv: $VENV"
python3 -m venv "$VENV"
"$VENV/bin/pip" install -q --upgrade pip
# openconnect-sso 0.8.1 låser lxml<5 og keyring<24, som ikke finnes for nyere Python.
# Vi installerer avhengighetene løst og pakken med --no-deps. setuptools<81 for pkg_resources.
"$VENV/bin/pip" install -q \
  "PyQt6>=6.3,<7" "PyQt6-WebEngine>=6.3,<7" "PySocks>=1.7.1,<2" attrs "colorama>=0.4,<0.5" \
  keyring lxml "prompt-toolkit>=3.0.3,<4" "pyotp>=2.7,<3" pyxdg "requests>=2.22,<3" \
  "setuptools<81" structlog "toml>=0.10,<0.11"
"$VENV/bin/pip" install -q --no-deps "openconnect-sso==0.8.1"
"$VENV/bin/python3" -I -W ignore -c "import openconnect_sso.authenticator, PyQt6.QtWebEngineWidgets" \
  || { echo "openconnect-sso/Qt WebEngine lar seg ikke importere" >&2; exit 1; }

echo "== $BIN/ntnu-gw"
mkdir -p "$BIN"
chmod +x "$REPO/gateway/laptop/ntnu-gw"
ln -sfn "$REPO/gateway/laptop/ntnu-gw" "$BIN/ntnu-gw"
case ":$PATH:" in *":$BIN:"*) ;; *) echo "   NB: $BIN er ikke i PATH" ;; esac

if [ ! -f "$CONF_DIR/config" ]; then
  mkdir -p "$CONF_DIR"
  cp "$REPO/config.example" "$CONF_DIR/config"
  echo "== Laget $CONF_DIR/config - fyll inn NTNU_GW_SSH og NTNU_GW_IP"
else
  echo "== $CONF_DIR/config finnes allerede"
fi

echo "Ferdig. Neste: ./deploy-gateway.sh <ssh-host>, og så ntnu-gw send"
