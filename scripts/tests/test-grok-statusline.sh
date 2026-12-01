#!/usr/bin/env bash
# La fila muestra Auto, API, el total incluido y Grok Bot, con la hora del reinicio en 24 h.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/dot_grok/executable_statusline.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

check "el script existe y es ejecutable" [ -x "$SCRIPT" ]
check "el script no lleva rutas /home/ hardcodeadas" [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/home/.grok"

now=$(date +%s)
# Mañana a las 13:30, y dentro de 5 días a las 22:19. La hora es 24 h.
plan_reset=$(date -d 'tomorrow 13:30' +%s)
bot_reset=$(date -d '5 days 22:19' +%s)
plan_ms=$((plan_reset * 1000))
bot_ms=$((bot_reset * 1000))

python3 - "$WORK/home/.grok/statusline-quota.json" "$now" "$plan_ms" "$bot_ms" << 'PY'
import json, sys
path, now, plan_ms, bot_ms = sys.argv[1:]
json.dump({
    "fetched_at": int(now),
    "plan": {
        "name": "Pro",
        "period": "month",
        "auto_left": 2.9,
        "api_left": 0,
        "total_left": 2.7,
        "reset_ms": int(plan_ms),
    },
    "bot": {"kind": "week", "used_ppm": 31969, "left": 96.8, "reset_ms": int(bot_ms)},
}, open(path, "w"), indent=2)
PY

payload='{"cwd":"/zt/Work/quickshell-dots","workspace":{"branch":"main"},"model":{"display_name":"Grok 4.7"},"context_window":{"used_percentage":12},"trigger":"state"}'
out=$(printf '%s\n' "$payload" | HOME="$WORK/home" "$SCRIPT")
plain=$(printf '%s\n' "$out" | sed 's/\x1b\[[0-9;]*m//g')

check "muestra el directorio y el modelo" grep -F -q 'quickshell-dots │ main │ Grok 4.7 │ 12% ctx' <<<"$plain"
check "Auto bajo queda marcado poca" grep -F -q 'poca auto 2.9% api 0% total 2.7% · mañana 13:30' <<<"$plain"
check "Grok Bot lleva su fecha y una hora 24 h" grep -E -q 'bot 97% · .+ 22:19' <<<"$plain"
check "no usa am/pm" bash -c '! grep -E -q "[Aa][Mm]|[Pp][Mm]" <<<"$1"' _ "$plain"
check "poca se pinta de rojo" grep -F -q $'\033[31m' <<<"$out"
check "bot holgado se pinta de verde" grep -F -q $'\033[32m' <<<"$out"

# JSON roto no tumba la fila: usa la caché y sale 0.
rc=0
bad=$(printf 'not-json' | HOME="$WORK/home" "$SCRIPT" || rc=$?)
check "stdin roto sale con 0" [ "$rc" -eq 0 ]
check "stdin roto no imprime un traceback" bash -c '! grep -F -q Traceback <<<"$1"' _ "$bad"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
