#!/usr/bin/env bash
# Fuerza IPv4 en getaddrinfo sin tocar el resto de /etc/gai.conf.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/run_before_00-ipv4-prefer.sh"
LINE='precedence ::ffff:0:0/96  100'

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

check "el script existe y es ejecutable" [ -x "$SCRIPT" ]
check "corre en cada apply, no solo cuando cambia el texto" [ "$(basename "$SCRIPT")" = "run_before_00-ipv4-prefer.sh" ]
check "no es run_onchange" [ -z "$(printf '%s' "$(basename "$SCRIPT")" | grep -F onchange || true)" ]
check "sin rutas /home/<user> hardcodeadas" [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

# 1. Archivo estilo glibc: la línea comentada se activa y el resto se conserva.
conf="$TMPDIR_TEST/gai.conf"
cat >"$conf" <<'EOF'
# /etc/gai.conf - Configuration for getaddrinfo(3).
label  2002::/16       2
#precedence ::ffff:0:0/96  100
EOF
GAI_CONF="$conf" "$SCRIPT" >/dev/null
check "activa la precedencia IPv4" grep -qxF "$LINE" "$conf"
check "no duplica la línea" [ "$(grep -cF 'precedence ::ffff:0:0/96' "$conf")" -eq 1 ]
check "conserva el resto del archivo" grep -qxF 'label  2002::/16       2' "$conf"

# 2. Idempotencia: una segunda corrida no cambia un byte.
before="$(sha256sum "$conf")"
GAI_CONF="$conf" "$SCRIPT" >/dev/null
check "es idempotente" [ "$before" = "$(sha256sum "$conf")" ]

# 3. Archivo inexistente: lo crea con la línea.
missing="$TMPDIR_TEST/missing/gai.conf"
GAI_CONF="$missing" "$SCRIPT" >/dev/null
check "crea el archivo si falta" grep -qxF "$LINE" "$missing"

# 4. Archivo sin la línea comentada: la agrega al final sin perder contenido.
other="$TMPDIR_TEST/other.conf"
printf 'label  2002::/16       2\n' >"$other"
GAI_CONF="$other" "$SCRIPT" >/dev/null
check "agrega la línea si no existe" grep -qxF "$LINE" "$other"
check "conserva contenido previo" grep -qxF 'label  2002::/16       2' "$other"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
