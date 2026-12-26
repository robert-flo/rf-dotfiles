#!/usr/bin/env bash
# ==============================================================================
# test-android-backup.sh — verifica el aprovisionamiento en chezmoi para backup
# inalámbrico de Android (packages.json, tailscaled hook y rf-android-backup).
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PACKAGES_JSON="$REPO_ROOT/.chezmoidata/packages.json"
TAILSCALE_HOOK="$REPO_ROOT/run_after_enable-tailscaled.sh.tmpl"
BACKUP_BIN="$REPO_ROOT/dot_local/bin/executable_rf-android-backup"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi jq; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [[ -f "$PACKAGES_JSON" ]]; then
  check "packages.json es JSON válido" jq empty "$PACKAGES_JSON"
  for pkg in acl android-tools android-udev openssh rsync tailscale; do
    check "packages.json incluye $pkg en official" \
      jq -e --arg p "$pkg" '.packages.official | index($p) != null' "$PACKAGES_JSON"
  done
else
  printf '  [SKIP] packages.json migrado a haku\n'
fi

check "hook tailscaled existe y es ejecutable" [ -x "$TAILSCALE_HOOK" ]
check "hook tailscaled no es run_onchange" [ -z "$(basename "$TAILSCALE_HOOK" | grep -F onchange || true)" ]
check "hook tailscaled sin rutas /home/ hardcodeadas" [ -z "$(grep -F '/home/' "$TAILSCALE_HOOK" || true)" ]

rendered="$WORK/enable-tailscaled.sh"
chezmoi execute-template --source="$REPO_ROOT" < "$TAILSCALE_HOOK" > "$rendered"
check "hook tailscaled renderiza sin placeholders" [ -z "$(grep -F '{{' "$rendered" || true)" ]
check "hook tailscaled sintaxis bash válida" bash -n "$rendered"

check "rf-android-backup existe y es ejecutable" [ -x "$BACKUP_BIN" ]
check "rf-android-backup sintaxis bash válida" bash -n "$BACKUP_BIN"
check "rf-android-backup sin rutas /home/ hardcodeadas" [ -z "$(grep -F '/home/' "$BACKUP_BIN" || true)" ]
check "rf-android-backup --help funciona" "$BACKUP_BIN" --help

# Probar open-perms sobre un árbol temporal
sample="$WORK/backup-test"
mkdir -p "$sample/DCIM/Camera" "$sample/WhatsApp/Media"
printf 'hola' > "$sample/DCIM/Camera/IMG_0001.jpg"
chmod 700 "$sample" "$sample/DCIM" "$sample/DCIM/Camera"
chmod 600 "$sample/DCIM/Camera/IMG_0001.jpg"

check "open-perms termina con 0" "$BACKUP_BIN" open-perms "$sample"
check "open-perms deja raíz en 777" [ "$(stat -c %a "$sample")" == "777" ]
check "open-perms deja subcarpeta en 777" [ "$(stat -c %a "$sample/DCIM/Camera")" == "777" ]
check "open-perms deja archivo en 666" [ "$(stat -c %a "$sample/DCIM/Camera/IMG_0001.jpg")" == "666" ]
if command -v getfacl >/dev/null 2>&1; then
  check "open-perms fija default:other::rwx" bash -c 'getfacl -p "$1" 2>/dev/null | grep -q "^default:other::rwx$"' _ "$sample"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
