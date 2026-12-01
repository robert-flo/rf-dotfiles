#!/usr/bin/env bash
# Statusline de agy. Lee el JSON de la sesión por stdin e imprime cuatro renglones.
# El JSON no se escribe a disco. La 4ta línea resume 429 / escalaciones (#1886).
set -euo pipefail
export LC_ALL=C.UTF-8

input=$(cat)

round_nearest() {
  awk -v x="$1" 'BEGIN {
    n = x + 0
    if (n < 0) n = 0
    if (n > 100) n = 100
    printf "%d", int(n + 0.5)
  }'
}

remaining_percent() {
  local scaled
  scaled=$(awk -v r="$1" 'BEGIN { printf "%.12f", (r + 0) * 100 }')
  round_nearest "$scaled"
}

# Nd Nh si falta al menos un día; Nh Nm si faltan horas; si no, Nm.
reset_label() {
  local seconds=${1%%.*}
  local days hours minutes
  if ((seconds < 0)); then
    seconds=0
  fi
  days=$((seconds / 86400))
  hours=$(((seconds % 86400) / 3600))
  minutes=$(((seconds % 3600) / 60))
  if ((days >= 1)); then
    printf '%dd %dh' "$days" "$hours"
  elif ((hours >= 1)); then
    printf '%dh %dm' "$hours" "$minutes"
  else
    printf '%dm' "$minutes"
  fi
}

# Verde ≥50, amarillo ≥20, rojo por debajo. El texto queda contiguo para poder buscarlo.
remain_color() {
  local pct=$1
  if ((pct >= 50)); then
    printf 32
  elif ((pct >= 20)); then
    printf 33
  else
    printf 31
  fi
}

paint() {
  printf '\033[%sm%s\033[0m' "$1" "$2"
}

bar() {
  local pct=$1 width=10 filled i out=""
  if ((pct > 100)); then pct=100; fi
  if ((pct < 0)); then pct=0; fi
  filled=$((pct * width / 100))
  for ((i = 0; i < width; i++)); do
    if ((i < filled)); then
      out+="▓"
    else
      out+="░"
    fi
  done
  printf '%s' "$out"
}

IFS=$'\x1f' read -r display effort ctx_raw dir gemini_5h_remaining gemini_5h_reset gemini_week_remaining gemini_week_reset p3_5h_remaining p3_week_remaining < <(
  jq -r '[
    .model.display_name // "",
    .model.effort // "",
    (.context_window.used_percentage // 0 | tostring),
    .workspace.current_dir // "",
    (.quota["gemini-5h"].remaining_fraction // 1 | tostring),
    (.quota["gemini-5h"].reset_in_seconds // 0 | tostring),
    (.quota["gemini-weekly"].remaining_fraction // 1 | tostring),
    (.quota["gemini-weekly"].reset_in_seconds // 0 | tostring),
    (.quota["3p-5h"].remaining_fraction // 1 | tostring),
    (.quota["3p-weekly"].remaining_fraction // 1 | tostring)
  ] | join("\u001f")' <<<"$input"
)

dir=${dir%/}
base=${dir##*/}
pct=$(round_nearest "$ctx_raw")
branch=""
if [[ -n $dir && -d $dir ]] && b=$(git -C "$dir" branch --show-current 2>/dev/null); then
  if [[ -z $b ]]; then
    b=$(git -C "$dir" rev-parse --short HEAD 2>/dev/null || true)
  fi
  if [[ -n $(git -C "$dir" status --porcelain --untracked-files=no 2>/dev/null) ]]; then
    b+="*"
  fi
  branch=$b
fi

week_pct=$(remaining_percent "$gemini_week_remaining")
window_pct=$(remaining_percent "$gemini_5h_remaining")
p3_5h_pct=$(remaining_percent "$p3_5h_remaining")
p3_week_pct=$(remaining_percent "$p3_week_remaining")

line=$display
if [[ -n $effort ]]; then
  line+=" $effort"
fi
line+=" $(bar "$pct") ${pct}%"
if [[ -n $base ]]; then
  line+=" $base"
fi
if [[ -n $branch ]]; then
  line+=" ⎇ $branch"
fi
printf '%s\n' "$line"
printf '  📅 %s (renueva en %s) │ ⚡ %s (renueva en %s)\n' \
  "$(paint "$(remain_color "$week_pct")" "Semanal disp.: ${week_pct}%")" \
  "$(reset_label "$gemini_week_reset")" \
  "$(paint "$(remain_color "$window_pct")" "Ventana (5h) disp.: ${window_pct}%")" \
  "$(reset_label "$gemini_5h_reset")"
# 3p-5h y 3p-weekly son la cubeta de Claude y GPT. El nombre del JSON no se muestra.
printf '  %s | %s\n' \
  "$(paint "$(remain_color "$p3_5h_pct")" "Claude y GPT, 5h disp.: ${p3_5h_pct}%")" \
  "$(paint "$(remain_color "$p3_week_pct")" "Claude y GPT, semanal disp.: ${p3_week_pct}%")"

# Una pasada de awk sobre el cli.log: 429/RESOURCE_EXHAUSTED y escalaciones pesadas.
agy_cli_log="${AGY_CLI_LOG:-$HOME/.gemini/antigravity-cli/cli.log}"
err_429=0
esc_heavy=0
if [[ -f $agy_cli_log ]]; then
  # shellcheck disable=SC2016 # awk lee el archivo; no expandimos $0 en bash
  read -r err_429 esc_heavy < <(
    awk '
      {
        if ($0 ~ /sir_flash_lite/ && ($0 ~ /429/ || $0 ~ /RESOURCE_EXHAUSTED/)) {
          err++
        } else if ($0 ~ /RESOURCE_EXHAUSTED/ || $0 ~ /code 429/ || $0 ~ /HTTP 429/) {
          err++
        }
        if ($0 ~ /Monitor severe_internal_risks_agy FINISHED/) {
          esc++
        }
      }
      END { printf "%d %d\n", err + 0, esc + 0 }
    ' "$agy_cli_log"
  )
fi
if ((err_429 > 0)); then
  printf '  %s\n' "$(paint 31 "🛡 ALERTA #1886: ${err_429} errores 429 en pre-chequeo · ${esc_heavy} escalaciones — frená agy o pasá a Cursor (~2.6x cuota)")"
elif ((esc_heavy > 0)); then
  printf '  %s\n' "$(paint 33 "🛡 Seguridad agy: ${esc_heavy} escalaciones pesadas (sin 429 — evitá abrir varios agy en paralelo)")"
else
  printf '  %s\n' "$(paint 32 '🛡 Seguridad agy: OK (0 escalaciones, sin 429)')"
fi
