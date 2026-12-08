#!/usr/bin/env bash
# Preferencia IPv4 en getaddrinfo (glibc) para la flota.
# En redes sin IPv6 el DNS igual devuelve registros AAAA y curl/pacman intentan
# IPv6 primero: "Resolving timed out after 10000 milliseconds" al sincronizar
# bases (pkgs.omarchy.org, robert-flo.github.io, etc.).
# Idempotente: solo activa la línea de precedencia si falta; no borra el resto.
# Corre en cada apply, antes de los scripts que usan pacman.
set -euo pipefail

conf="${GAI_CONF:-/etc/gai.conf}"
line='precedence ::ffff:0:0/96  100'
pattern='^[[:space:]]*precedence[[:space:]]+::ffff:0:0/96[[:space:]]+100([[:space:]]|$)'

if [[ "$conf" == /etc/* ]]; then
  if [[ $EUID -eq 0 ]]; then
    sudo_cmd=()
  elif sudo -n true 2>/dev/null; then
    sudo_cmd=(sudo)
  elif [[ "${RF_APPLY_FULL:-0}" == 1 ]]; then
    echo "==> [chezmoi] ERROR: preferencia IPv4 sin sudo." >&2
    exit 1
  else
    echo "==> [chezmoi] Sin sudo: preferencia IPv4 queda para el próximo apply con sudo."
    exit 0
  fi
else
  sudo_cmd=()
fi

if [[ -f "$conf" ]] && "${sudo_cmd[@]}" grep -Eq "$pattern" "$conf"; then
  echo "==> [chezmoi] $conf ya prefiere IPv4"
  exit 0
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
if [[ -f "$conf" ]]; then
  # Reemplaza la línea comentada que trae glibc; si no está, la agrega al final.
  awk -v line="$line" '
    !done && /^[[:space:]]*#[[:space:]]*precedence[[:space:]]+::ffff:0:0\/96[[:space:]]+100([[:space:]]|$)/ {
      print line; done = 1; next
    }
    { print }
    END { if (!done) print line }
  ' "$conf" >"$tmp"
else
  printf '%s\n' "$line" >"$tmp"
fi

"${sudo_cmd[@]}" install -Dm644 "$tmp" "$conf"
echo "==> [chezmoi] $conf prefiere IPv4"
