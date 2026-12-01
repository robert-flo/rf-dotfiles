#!/usr/bin/env bash
# La cubeta 3p se muestra como Claude y GPT. Las claves del JSON no cambian.
# La 4ta línea resume 429 / escalaciones del monitor de seguridad (#1886).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/dot_config/agy/executable_statusline.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

check "el script existe y es ejecutable" [ -x "$SCRIPT" ]

payload='{"model":{"display_name":"Gemini 3.8 Flash (Medium)","effort":"medium"},"context_window":{"used_percentage":2},"workspace":{"current_dir":"/tmp/rf-dotfiles"},"quota":{"gemini-5h":{"remaining_fraction":0,"reset_in_seconds":6300},"gemini-weekly":{"remaining_fraction":0.74,"reset_in_seconds":590400},"3p-5h":{"remaining_fraction":1},"3p-weekly":{"remaining_fraction":0.4}}}'

run_plain() {
  local log=$1
  local out plain
  out="$(printf '%s' "$payload" | AGY_CLI_LOG="$log" "$SCRIPT")"
  plain="$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g')"
  printf '%s' "$plain"
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- líneas 1–3 (cuota) ---
plain="$(run_plain "$WORK/missing-cli.log")"
check "nombra Claude y GPT en la ventana de 5h" grep -q 'Claude y GPT, 5h disp.: 100%' <<<"$plain"
check "nombra Claude y GPT en la semanal" grep -q 'Claude y GPT, semanal disp.: 40%' <<<"$plain"
check "no imprime la etiqueta 3p" bash -c '! grep -q "3p" <<<"$plain"'
check "sigue imprimiendo exactamente 4 líneas" [ "$(printf '%s\n' "$plain" | wc -l)" -eq 4 ]

# --- 4ta línea: sin log → verde OK ---
check "sin log: verde OK" grep -Fq '🛡 Seguridad agy: OK (0 escalaciones, sin 429)' <<<"$plain"
check "sin log: pinta verde la línea de seguridad" bash -c '
  out=$(printf "%s" "$1" | AGY_CLI_LOG="$2" "$3")
  grep -Fq $'\''\033[32m🛡 Seguridad agy: OK'\'' <<<"$out"
' _ "$payload" "$WORK/missing-cli.log" "$SCRIPT"

# --- log limpio → verde OK ---
: >"$WORK/clean.log"
plain="$(run_plain "$WORK/clean.log")"
check "log limpio: verde OK" grep -Fq '🛡 Seguridad agy: OK (0 escalaciones, sin 429)' <<<"$plain"

# --- escalaciones pesadas sin 429 → amarillo ---
cat >"$WORK/escalations.log" <<'EOF'
2026-12-01T10:00:00Z Monitor severe_internal_risks_agy FINISHED
noise line
2026-12-01T10:01:00Z Monitor severe_internal_risks_agy FINISHED
EOF
plain="$(run_plain "$WORK/escalations.log")"
check "escalaciones: amarillo" grep -Fq '🛡 Seguridad agy: 2 escalaciones pesadas (sin 429 — evitá abrir varios agy en paralelo)' <<<"$plain"
check "escalaciones: pinta amarillo la línea de seguridad" bash -c '
  out=$(printf "%s" "$1" | AGY_CLI_LOG="$2" "$3")
  grep -Fq $'\''\033[33m🛡 Seguridad agy:'\'' <<<"$out"
' _ "$payload" "$WORK/escalations.log" "$SCRIPT"

# --- 429 / RESOURCE_EXHAUSTED → rojo ALERTA #1886 ---
cat >"$WORK/quota.log" <<'EOF'
2026-12-01T10:00:00Z Monitor severe_internal_risks_agy FINISHED
2026-12-01T10:00:01Z sir_flash_lite precheck RESOURCE_EXHAUSTED
2026-12-01T10:00:02Z monitor code 429 on request
EOF
plain="$(run_plain "$WORK/quota.log")"
check "429: rojo ALERTA #1886" grep -Fq '🛡 ALERTA #1886: 2 errores 429 en pre-chequeo · 1 escalaciones — frená agy o pasá a Cursor (~2.6x cuota)' <<<"$plain"
check "429: pinta rojo la línea de seguridad" bash -c '
  out=$(printf "%s" "$1" | AGY_CLI_LOG="$2" "$3")
  grep -Fq $'\''\033[31m🛡 ALERTA #1886:'\'' <<<"$out"
' _ "$payload" "$WORK/quota.log" "$SCRIPT"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
