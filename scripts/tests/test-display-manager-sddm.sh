#!/usr/bin/env bash
# Política de display manager: SDDM canónico y greetd enmascarado.
# El hook es idempotente, no toca nada sin sudo y falla en un apply completo sin sudo.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$REPO_ROOT/run_onchange_after_70-display-manager-sddm.sh.tmpl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@" > /dev/null; then pass "$d"; else fail "$d"; fi; }

command -v chezmoi > /dev/null || { echo "falta chezmoi" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

check "la plantilla existe y es ejecutable" [ -x "$SCRIPT" ]
check "la plantilla no lleva rutas /home/<user> hardcodeadas" [ -z "$(grep -F '/home/' "$SCRIPT" || true)" ]
check "la plantilla enmascara greetd" grep -q 'systemctl mask greetd' "$SCRIPT"
check "la plantilla habilita sddm" grep -q 'systemctl enable --force sddm' "$SCRIPT"

chezmoi execute-template --source="$REPO_ROOT" < "$SCRIPT" > "$WORK/script.sh"
chmod +x "$WORK/script.sh"
check "render sin placeholders" [ -z "$(grep -F '{{' "$WORK/script.sh" || true)" ]

mkdir -p "$WORK/bin" "$WORK/state"

cat > "$WORK/bin/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-n" && "${2:-}" == "true" ]]; then exit "${FAKE_SUDO_OK:-0}"; fi
if [[ "${1:-}" == "-n" ]]; then exit 1; fi
exec "$@"
EOF

cat > "$WORK/bin/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-Qq" && "${2:-}" == "sddm" ]]; then
  [[ -f "$FAKE_STATE/sddm-installed" ]] && exit 0
fi
exit 1
EOF

cat > "$WORK/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$FAKE_LOG"
cmd="${1:-}"; shift || true
case "$cmd" in
  is-enabled)
    unit="${1:-}"
    if [[ -f "$FAKE_STATE/$unit" ]]; then
      state="$(cat "$FAKE_STATE/$unit")"
    else
      state="disabled"
    fi
    printf '%s\n' "$state"
    [[ "$state" == "enabled" ]]
    ;;
  mask)
    printf 'masked\n' > "$FAKE_STATE/${1:-}"
    ;;
  enable)
    while [[ "${1:-}" == -* ]]; do shift; done
    printf 'enabled\n' > "$FAKE_STATE/${1:-}"
    ;;
  disable)
    printf 'disabled\n' > "$FAKE_STATE/${1:-}"
    ;;
  daemon-reload) : ;;
esac
EOF
chmod +x "$WORK/bin/sudo" "$WORK/bin/pacman" "$WORK/bin/systemctl"

reset_state() {
  rm -rf "$WORK/state"; mkdir -p "$WORK/state"
  : > "$WORK/state/sddm-installed"
  printf 'disabled\n' > "$WORK/state/sddm"
  printf 'enabled\n' > "$WORK/state/greetd"
  : > "$WORK/log"
}

run() {
  PATH="$WORK/bin:$PATH" FAKE_STATE="$WORK/state" FAKE_LOG="$WORK/log" \
    FAKE_SUDO_OK="${FAKE_SUDO_OK:-0}" RF_APPLY_FULL="${RF_APPLY_FULL:-0}" \
    bash "$WORK/script.sh"
}

reset_state
check "primer apply converge" run
check "greetd queda enmascarado" [ "$(cat "$WORK/state/greetd")" = "masked" ]
check "sddm queda habilitado" [ "$(cat "$WORK/state/sddm")" = "enabled" ]

: > "$WORK/log"
check "segundo apply no falla" run
check "segundo apply es idempotente (sin mask)" [ -z "$(grep 'systemctl mask' "$WORK/log" || true)" ]
check "segundo apply es idempotente (sin enable)" [ -z "$(grep 'systemctl enable' "$WORK/log" || true)" ]

reset_state
rm -f "$WORK/state/sddm-installed"
check "sin sddm instalado no hace nada" run
check "sin sddm: greetd sigue habilitado" [ "$(cat "$WORK/state/greetd")" = "enabled" ]

reset_state
FAKE_SUDO_OK=1 run
check "sin sudo no hace nada" [ "$(cat "$WORK/state/greetd")" = "enabled" ]

reset_state
if FAKE_SUDO_OK=1 RF_APPLY_FULL=1 run > /dev/null 2>&1; then
  fail "apply completo sin sudo debe fallar"
else
  pass "apply completo sin sudo falla"
fi

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
