#!/usr/bin/env bash
# ==============================================================================
# test-kaku-board-mcp.sh — Configuración MCP de KakuBoard para AGY (#222).
#
# Verifica el comportamiento observable vía chezmoi en directorios temporales
# aislados (sin tocar $HOME):
# - Archivo ausente, vacío o solo espacios genera JSON válido con
#   .mcpServers.openboard completo (command: "kaku-board", args: ["mcp"],
#   env.OPENBOARD_STORE: "/z/kaku-board/OpenBoard.sqlite", disabled: false).
# - Servidores MCP adicionales y atributos locales preexistentes se preservan
#   intactos, y una entrada obsoleta de openboard se actualiza in-place.
# - Si ya coincide exactamente, el archivo no cambia ni genera drift en
#   chezmoi diff.
# - JSON inválido o no-objeto falla sin pisar el archivo.
# - chezmoi managed incluye .gemini/config/mcp_config.json en clavis, omarchy
#   y nyxuri, y lo excluye en clavis-upstream.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MODIFY_SCRIPT="$REPO_ROOT/dot_gemini/config/modify_mcp_config.json"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf '  [PASS] %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf '  [FAIL] %s\n' "$1" >&2; }
check() { local d="$1"; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }

for tool in chezmoi jq; do
  command -v "$tool" >/dev/null || { echo "falta $tool" >&2; exit 1; }
done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

check "modify_mcp_config.json existe y es ejecutable" [ -x "$MODIFY_SCRIPT" ]
check "modify_mcp_config.json no hardcodea /home/<user>" [ -z "$(grep -F '/home/' "$MODIFY_SCRIPT" || true)" ]
if command -v shellcheck >/dev/null 2>&1; then
  check "modify_mcp_config.json pasa shellcheck" shellcheck "$MODIFY_SCRIPT"
fi

# --- Perfiles: incluido en clavis/omarchy/nyxuri, excluido en clavis-upstream ---
managed() { CHEZMOI_PROFILE="$1" chezmoi managed --source="$REPO_ROOT" --include=files -p relative; }

for profile in clavis omarchy nyxuri clavis-upstream; do
  check "chezmoi lista archivos gestionados en $profile" [ "$(managed "$profile" | wc -l)" -gt 10 ]
done

for profile in clavis omarchy nyxuri; do
  check "$profile gestiona .gemini/config/mcp_config.json" \
    grep -Fxq '.gemini/config/mcp_config.json' <(managed "$profile")
done

check "clavis-upstream excluye .gemini completamente" \
  [ -z "$(CHEZMOI_PROFILE=clavis-upstream chezmoi managed --source="$REPO_ROOT" -p relative | grep -E '^\.gemini(/|$)' || true)" ]

# --- Helpers de sandbox chezmoi ------------------------------------------------
new_sandbox() {
  local name="$1"
  local dir="$WORK/$name"
  mkdir -p "$dir/home"
  : > "$dir/chezmoi.toml"
  printf '%s\n' "$dir"
}

apply_mcp() {
  local dir="$1"
  CHEZMOI_PROFILE=clavis chezmoi apply \
    --source="$REPO_ROOT" \
    --destination="$dir/home" \
    --config="$dir/chezmoi.toml" \
    --persistent-state="$dir/state.boltdb" \
    --parent-dirs \
    --force \
    "$dir/home/.gemini/config/mcp_config.json"
}

diff_mcp() {
  local dir="$1"
  CHEZMOI_PROFILE=clavis chezmoi diff \
    --source="$REPO_ROOT" \
    --destination="$dir/home" \
    --config="$dir/chezmoi.toml" \
    --persistent-state="$dir/state.boltdb" \
    --parent-dirs \
    --no-pager \
    "$dir/home/.gemini/config/mcp_config.json"
}

assert_no_diff() {
  local dir="$1"
  local out
  out="$(diff_mcp "$dir")" || return 1
  [ -z "$out" ]
}

assert_has_diff() {
  local dir="$1"
  local out
  out="$(diff_mcp "$dir")" || return 1
  [ -n "$out" ]
}

assert_openboard_valid() {
  local file="$1"
  jq -e '
    .mcpServers.openboard == {
      command: "kaku-board",
      args: ["mcp"],
      env: { OPENBOARD_STORE: "/z/kaku-board/OpenBoard.sqlite" },
      disabled: false
    }
  ' "$file" >/dev/null
}

# --- Caso 1: archivo ausente ---------------------------------------------------
sb="$(new_sandbox absent)"
check "apply con archivo ausente tiene éxito" apply_mcp "$sb"
target="$sb/home/.gemini/config/mcp_config.json"
check "archivo ausente genera JSON válido con .mcpServers.openboard" assert_openboard_valid "$target"
check "archivo ausente no deja drift en chezmoi diff" assert_no_diff "$sb"

# --- Caso 2: archivo vacío y solo espacios -------------------------------------
sb="$(new_sandbox empty)"
mkdir -p "$sb/home/.gemini/config"
: > "$sb/home/.gemini/config/mcp_config.json"
check "apply con archivo vacío tiene éxito" apply_mcp "$sb"
check "archivo vacío genera JSON válido con .mcpServers.openboard" \
  assert_openboard_valid "$sb/home/.gemini/config/mcp_config.json"

sb="$(new_sandbox whitespace)"
mkdir -p "$sb/home/.gemini/config"
printf '   \n\t\n' > "$sb/home/.gemini/config/mcp_config.json"
check "apply con archivo de solo espacios tiene éxito" apply_mcp "$sb"
check "archivo de solo espacios genera JSON válido con .mcpServers.openboard" \
  assert_openboard_valid "$sb/home/.gemini/config/mcp_config.json"

# --- Caso 3: servidores MCP preexistentes + openboard obsoleto -----------------
sb="$(new_sandbox merge)"
mkdir -p "$sb/home/.gemini/config"
cat > "$sb/home/.gemini/config/mcp_config.json" <<'EOF'
{
  "customFlag": true,
  "mcpServers": {
    "filesystem": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"],
      "disabled": false
    },
    "openboard": {
      "command": "/home/niri/.local/bin/openboard",
      "args": ["serve"],
      "disabled": true
    }
  }
}
EOF
check "chezmoi diff muestra cambio cuando openboard está desactualizado" assert_has_diff "$sb"
check "apply hace upsert de openboard sobre archivo existente" apply_mcp "$sb"
target="$sb/home/.gemini/config/mcp_config.json"
check "upsert deja .mcpServers.openboard actualizado" assert_openboard_valid "$target"
check "upsert preserva servidor filesystem intacto" \
  jq -e '.mcpServers.filesystem == {command: "npx", args: ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"], disabled: false}' "$target" >/dev/null
check "upsert preserva atributos locales de nivel raíz" \
  jq -e '.customFlag == true' "$target" >/dev/null
check "tras upsert no queda drift en chezmoi diff" assert_no_diff "$sb"

# --- Caso 4: archivo ya conforme conserva formato byte a byte ------------------
sb="$(new_sandbox unchanged)"
mkdir -p "$sb/home/.gemini/config"
cat > "$sb/home/.gemini/config/mcp_config.json" <<'EOF'
{"mcpServers":{"other":{"command":"echo"},"openboard":{"disabled":false,"env":{"OPENBOARD_STORE":"/z/kaku-board/OpenBoard.sqlite"},"args":["mcp"],"command":"kaku-board"}},"note":"compacto"}
EOF
cp "$sb/home/.gemini/config/mcp_config.json" "$sb/before.json"
check "archivo ya conforme no produce diff" assert_no_diff "$sb"
check "apply sobre archivo ya conforme tiene éxito" apply_mcp "$sb"
check "archivo ya conforme se preserva byte a byte" \
  cmp -s "$sb/before.json" "$sb/home/.gemini/config/mcp_config.json"

# --- Caso 5: JSON corrupto o no-objeto falla sin pisar -------------------------
sb="$(new_sandbox corrupt)"
mkdir -p "$sb/home/.gemini/config"
printf '{invalid json\n' > "$sb/home/.gemini/config/mcp_config.json"
cp "$sb/home/.gemini/config/mcp_config.json" "$sb/before.json"
if apply_mcp "$sb" >/dev/null 2>&1; then
  fail "JSON corrupto debe fallar sin sobreescribir"
else
  pass "JSON corrupto falla en lugar de sobreescribir"
fi
check "JSON corrupto queda intacto tras fallo" \
  cmp -s "$sb/before.json" "$sb/home/.gemini/config/mcp_config.json"

sb="$(new_sandbox non-object)"
mkdir -p "$sb/home/.gemini/config"
printf '["not","an","object"]\n' > "$sb/home/.gemini/config/mcp_config.json"
cp "$sb/home/.gemini/config/mcp_config.json" "$sb/before.json"
if apply_mcp "$sb" >/dev/null 2>&1; then
  fail "JSON no-objeto debe fallar sin sobreescribir"
else
  pass "JSON no-objeto falla en lugar de sobreescribir"
fi
check "JSON no-objeto queda intacto tras fallo" \
  cmp -s "$sb/before.json" "$sb/home/.gemini/config/mcp_config.json"

printf '\n%d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
