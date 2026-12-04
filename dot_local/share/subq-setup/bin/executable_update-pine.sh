#!/usr/bin/env bash
# update-pine.sh
# Comprueba si hay una versión nueva de pine y actualiza:
#   - la TUI instalada por npm (/usr/bin/pine)
#   - la app AppImage en /z/appimages/pine/ (sustituye la versión anterior)
# También asegura los lanzadores globales (app y TUI), ambos con el mismo
# icono de pine, y reinstala ese icono en todas las tallas y en el tema activo.
# Antes comprueba las dependencias del sistema e instala con pacman las que falten.
#
# Uso:
#   ./update-pine.sh            comprueba y actualiza lo que haga falta
#   ./update-pine.sh --check    solo comprueba, no cambia nada
#
# Ejecútalo como tu usuario normal (no como root): usará sudo cuando haga falta.

set -euo pipefail

REPO="pmndre/pine"
APPIMAGE_DIR="/z/appimages/pine"
APPIMAGE_LINK="$APPIMAGE_DIR/Pine.AppImage"
DESKTOP_APP="/usr/share/applications/pine-desktop.desktop"
DESKTOP_TUI="/usr/share/applications/pine.desktop"
ICON_NAME="pine-desktop"
API_URL="https://api.github.com/repos/$REPO/releases/latest"
CHECK_ONLY=0
ICON_SIZES=(16 24 32 48 64 128 256 512 1024)

for arg in "$@"; do
  case "$arg" in
    --check) CHECK_ONLY=1 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Opción desconocida: $arg (usa --check o --help)"; exit 1 ;;
  esac
done

if [[ $EUID -eq 0 ]]; then
  echo "Error: ejecútalo como tu usuario normal, no como root (usará sudo cuando haga falta)."
  exit 1
fi
SUDO="sudo"

# ---------------------------------------------------------------- dependencias
deps_missing=()
want() { command -v "$1" >/dev/null 2>&1 || deps_missing+=("$2"); }
want curl curl
want jq jq
want node nodejs
want npm npm
want bwrap bubblewrap
want ffmpeg ffmpeg
# Portapapeles: basta con uno de los dos (Wayland o X11).
if ! command -v wl-copy >/dev/null 2>&1 && ! command -v xclip >/dev/null 2>&1; then
  deps_missing+=("wl-clipboard")
fi
# FUSE 2 solo hace falta para ejecutar el AppImage.
fuse_libs=$(ldconfig -p 2>/dev/null || true)
if [[ -e "$APPIMAGE_LINK" && "$fuse_libs" != *"libfuse.so.2"* ]]; then
  deps_missing+=("fuse2")
fi

if [[ ${#deps_missing[@]} -gt 0 ]]; then
  mapfile -t deps_missing < <(printf '%s\n' "${deps_missing[@]}" | sort -u)
  if (( CHECK_ONLY )); then
    echo "Dependencias que faltan: ${deps_missing[*]}"
  elif command -v pacman >/dev/null 2>&1; then
    echo "Instalando dependencias que faltan: ${deps_missing[*]}"
    "$SUDO" pacman -S --needed --noconfirm "${deps_missing[@]}"
  else
    echo "Error: faltan ${deps_missing[*]} y no hay pacman para instalarlas." >&2
    exit 1
  fi
fi

for cmd in curl jq; do
  command -v "$cmd" >/dev/null 2>&1 || { echo "Error: falta '$cmd' y no se pudo instalar."; exit 1; }
done

# Devuelve 0 si $2 (última) es más nueva que $1 (actual).
newer() {
  [[ "$1" != "$2" ]] && [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$2" ]]
}

# Instala $2 en $1 solo si el contenido cambió.
install_desktop() {
  local dest=$1 content=$2 tmp
  tmp=$(mktemp)
  printf '%s\n' "$content" > "$tmp"
  if [[ -f "$dest" ]] && cmp -s "$tmp" "$dest"; then
    rm -f "$tmp"
    return 0
  fi
  "$SUDO" install -Dm644 "$tmp" "$dest"
  rm -f "$tmp"
}

# Reinstala el icono de pine desde el AppImage en hicolor, pixmaps y el tema activo.
ensure_icons() {
  local appimage tmpdir src theme size px resizer missing=0

  if (( CHECK_ONLY )); then
    for size in "${ICON_SIZES[@]}"; do
      [[ -f "/usr/share/icons/hicolor/${size}x${size}/apps/$ICON_NAME.png" ]] || missing=1
    done
    [[ -f "/usr/share/pixmaps/$ICON_NAME.png" ]] || missing=1
    if (( missing )); then
      echo "Iconos:   faltan tallas en hicolor/pixmaps"
    else
      echo "Iconos:   presentes en hicolor y pixmaps"
    fi
    return 0
  fi

  appimage=$(readlink -f "$APPIMAGE_LINK" 2>/dev/null || true)
  if [[ ! -f "$appimage" ]]; then
    echo "Iconos:   no hay AppImage instalada; se mantienen los actuales"
    return 0
  fi

  tmpdir=$(mktemp -d)
  if ! ( cd "$tmpdir" && "$appimage" --appimage-extract "usr/share/icons/hicolor/1024x1024/apps/$ICON_NAME.png" >/dev/null 2>&1 ); then
    rm -rf "$tmpdir"
    echo "Iconos:   aviso: no se pudo extraer el icono del AppImage"
    return 0
  fi
  src="$tmpdir/squashfs-root/usr/share/icons/hicolor/1024x1024/apps/$ICON_NAME.png"
  if [[ ! -f "$src" ]]; then
    rm -rf "$tmpdir"
    echo "Iconos:   aviso: el AppImage no trae $ICON_NAME.png"
    return 0
  fi

  resizer=""
  if command -v magick >/dev/null 2>&1; then
    resizer="magick"
  elif command -v convert >/dev/null 2>&1; then
    resizer="convert"
  fi

  for size in "${ICON_SIZES[@]}"; do
    if [[ $size -eq 1024 || -z "$resizer" ]]; then
      [[ $size -eq 1024 ]] && "$SUDO" install -Dm644 "$src" "/usr/share/icons/hicolor/${size}x${size}/apps/$ICON_NAME.png"
    else
      "$resizer" "$src" -resize "${size}x${size}" "$tmpdir/$ICON_NAME-$size.png" 2>/dev/null
      "$SUDO" install -Dm644 "$tmpdir/$ICON_NAME-$size.png" "/usr/share/icons/hicolor/${size}x${size}/apps/$ICON_NAME.png"
    fi
  done
  [[ -n "$resizer" ]] || echo "Iconos:   aviso: falta ImageMagick; solo se instaló el tamaño 1024"
  "$SUDO" install -Dm644 "$src" "/usr/share/pixmaps/$ICON_NAME.png"

  # Tema de iconos activo (Qt lo usa a través de gtk3): copia también ahí.
  theme=$(awk -F= '/^gtk-icon-theme-name=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' \
    "$HOME/.config/gtk-3.0/settings.ini" "$HOME/.config/gtk-4.0/settings.ini" 2>/dev/null || true)
  if [[ -n "$theme" && -d "/usr/share/icons/$theme" ]]; then
    for pair in 16:16 22:24 32:32 scalable:256; do
      size=${pair%%:*}
      px=${pair##*:}
      if [[ -f "/usr/share/icons/hicolor/${px}x${px}/apps/$ICON_NAME.png" ]]; then
        "$SUDO" install -Dm644 "/usr/share/icons/hicolor/${px}x${px}/apps/$ICON_NAME.png" \
          "/usr/share/icons/$theme/apps/$size/$ICON_NAME.png"
      fi
    done
    "$SUDO" gtk-update-icon-cache -f "/usr/share/icons/$theme" >/dev/null 2>&1 || true
  fi
  "$SUDO" gtk-update-icon-cache -f /usr/share/icons/hicolor >/dev/null 2>&1 || true
  rm -rf "$tmpdir"
  echo "Iconos:   actualizados desde $(basename "$appimage")"
}

# Asegura las dos entradas de lanzador, ambas con el icono de pine.
ensure_launchers() {
  local app_content tui_content

  app_content=$(cat <<'EOF'
[Desktop Entry]
Type=Application
Name=Pine
GenericName=AI Agent
Comment=The desktop app for pine: conversations, code and settings in one window
Exec=/z/appimages/pine/Pine.AppImage --no-sandbox %U
Icon=pine-desktop
Terminal=false
StartupWMClass=Pine
MimeType=x-scheme-handler/pine;
Categories=Development;
Keywords=ai;agent;llm;desktop;
StartupNotify=true
EOF
)
  tui_content=$(cat <<'EOF'
[Desktop Entry]
Type=Application
Name=Pine (TUI)
GenericName=AI Agent
Comment=Terminal UI for the Pine AI agent daemon
Exec=kitty --class Pine --title Pine pine
Icon=pine-desktop
Terminal=false
Categories=Development;
Keywords=ai;agent;llm;terminal;
StartupNotify=true
EOF
)

  if (( CHECK_ONLY )); then
    if [[ -f "$DESKTOP_APP" ]] && grep -q "^Icon=$ICON_NAME$" "$DESKTOP_APP" \
      && grep -q "^Exec=/z/appimages/pine/Pine.AppImage" "$DESKTOP_APP"; then
      echo "Lanzador app: OK"
    else
      echo "Lanzador app: ausente o desactualizado"
    fi
    if [[ -f "$DESKTOP_TUI" ]] && grep -q "^Icon=$ICON_NAME$" "$DESKTOP_TUI"; then
      echo "Lanzador TUI: OK (comparte el icono)"
    else
      echo "Lanzador TUI: ausente o sin el icono de pine"
    fi
    return 0
  fi

  install_desktop "$DESKTOP_APP" "$app_content"
  install_desktop "$DESKTOP_TUI" "$tui_content"
  "$SUDO" update-desktop-database /usr/share/applications 2>/dev/null || true
  echo "Lanzadores: app y TUI con el icono $ICON_NAME"
}

latest_tag=$(curl -fsSL -H 'Accept: application/vnd.github+json' "$API_URL" | jq -r '.tag_name')
latest="${latest_tag#v}"
echo "Última versión publicada de pine: $latest"
echo ""

# ---------------------------------------------------------------- TUI (npm)
tui_current=""
if command -v pine >/dev/null 2>&1; then
  tui_current=$(pine version 2>/dev/null | awk 'NR==1{print $2}')
fi
echo "TUI:      ${tui_current:-no instalada}"

if [[ -z "$tui_current" ]] || newer "$tui_current" "$latest"; then
  if (( CHECK_ONLY )); then
    echo "          -> hay actualización ($latest)"
  else
    echo "          -> instalando $latest con npm..."
    "$SUDO" npm install -g --allow-scripts=protobufjs "@pmndre/pine@$latest"
    # Trae lo que la nueva versión necesite (navegador, sandbox...). Es idempotente.
    pine init --yes
    echo "          -> TUI actualizada a $(pine version | awk 'NR==1{print $2}')"
  fi
else
  echo "          -> al día"
fi
echo ""

# ------------------------------------------------------- AppImage (app de escritorio)
appimage_current=""
if [[ -L "$APPIMAGE_LINK" ]]; then
  target=$(basename "$(readlink -f "$APPIMAGE_LINK")")
  appimage_current=$(sed -n 's/^Pine-\([0-9][0-9.]*\)-x86_64\.AppImage$/\1/p' <<<"$target")
fi
echo "AppImage: ${appimage_current:-no instalada}"

if [[ -z "$appimage_current" ]] || newer "$appimage_current" "$latest"; then
  if (( CHECK_ONLY )); then
    echo "          -> hay actualización ($latest)"
  else
    asset_name="Pine-$latest-x86_64.AppImage"
    release_json=$(curl -fsSL -H 'Accept: application/vnd.github+json' "$API_URL")
    url=$(jq -r --arg n "$asset_name" '.assets[] | select(.name == $n) | .browser_download_url' <<<"$release_json")
    sums_url=$(jq -r '.assets[] | select(.name == "SHA256SUMS-linux-x64") | .browser_download_url' <<<"$release_json")

    if [[ -z "$url" || "$url" == "null" || -z "$sums_url" || "$sums_url" == "null" ]]; then
      echo "Error: el release $latest no tiene $asset_name o SHA256SUMS-linux-x64." >&2
      exit 1
    fi

    mkdir -p "$APPIMAGE_DIR"
    tmp="$APPIMAGE_DIR/.${asset_name}.part"
    echo "          -> descargando $asset_name..."
    curl -fL --retry 3 -o "$tmp" "$url"

    expected=$(curl -fsSL "$sums_url" | awk -v n="$asset_name" '$2 == n {print $1}')
    actual=$(sha256sum "$tmp" | awk '{print $1}')
    if [[ -z "$expected" || "$expected" != "$actual" ]]; then
      rm -f "$tmp"
      echo "Error: el checksum de $asset_name no coincide (esperado: ${expected:-?}, real: $actual)." >&2
      exit 1
    fi
    echo "          -> checksum verificado"

    chmod +x "$tmp"
    mv -f "$tmp" "$APPIMAGE_DIR/$asset_name"
    ln -sfn "$asset_name" "$APPIMAGE_LINK.tmp"
    mv -Tf "$APPIMAGE_LINK.tmp" "$APPIMAGE_LINK"

    # Sustituir la versión anterior: solo queda la recién instalada.
    find "$APPIMAGE_DIR" -maxdepth 1 -type f -name 'Pine-*-x86_64.AppImage' ! -name "$asset_name" -delete
    echo "          -> instalada en $APPIMAGE_DIR/$asset_name"
  fi
else
  echo "          -> al día"
fi
echo ""

ensure_icons
ensure_launchers

echo ""
if (( CHECK_ONLY )); then
  echo "Solo comprobación: no se cambió nada."
else
  echo "Hecho. Si pine o la shell estaban abiertos, reinícialos para ver los cambios."
  echo "Si el lanzador sigue con el icono viejo: ~/.local/bin/clavis-reload.sh"
fi
