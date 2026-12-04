# SubQ Setup

Scripts y documentación para conectar **SubQ Savant** a opencode, pine e Infinitary, y para mantener las herramientas actualizadas en Arch Linux.

La copia canónica vive en chezmoi (`rf-dotfiles`), se aplica en `~/.local/share/subq-setup` y un hook la replica en `/zt/subq-setup` cuando `/zt` existe y es escribible.

## Contenido

| Archivo | Para qué |
| --- | --- |
| `bin/setup-subq-opencode.sh` | Configura el provider SubQ en opencode (`~/.config/opencode/opencode.jsonc`) y guarda la key en `~/.bashrc`. |
| `bin/setup-subq-pine.sh` | Declara SubQ en `~/.pine/models.json`, guarda la key en `~/.pine/.env` y lo pone como modelo por defecto. |
| `bin/update-pine.sh` | Actualiza la TUI de pine (npm) y el AppImage de escritorio; reinstala iconos y lanzadores. |
| `bin/setup-subq-infinitary.sh` | Escribe el archivo de conexión de SubQ (`~/.config/infinitary/subq-models.json`) que Infinitary lee. |
| `bin/update-infinitary.sh` | Instala/actualiza Infinitary con su PKGBUILD oficial. |
| `docs/screenshots/` | Capturas de los problemas resueltos durante la puesta a punto. |

## Requisitos

- Arch Linux (x86_64), `sudo`, `git`, `curl`, `jq`.
- **pine**: Node 24+ y npm (TUI); `fuse2` para el AppImage de escritorio; `ImageMagick` para regenerar iconos.
- **Infinitary**: `base-devel` y `makepkg` (el script los comprueba e instala lo que falte con pacman).
- Portapapeles (`xclip` o `wl-clipboard`), `ffmpeg`, `bubblewrap` para pine; `polkit`, `gtk3`, etc. los trae el propio paquete de Infinitary.

## Inicio rápido

```bash
cd ~/.local/share/subq-setup     # o /zt/subq-setup
make help                       # lista los targets
make check                      # shellcheck de todos los scripts
make install                    # ejecuta los tres setups (pide la API key)
make sync-zt                    # copia esta carpeta a /zt/subq-setup
make update                     # actualiza pine e Infinitary
```

También se puede ejecutar cada script por separado:

```bash
bin/setup-subq-opencode.sh
bin/setup-subq-pine.sh
bin/update-pine.sh --check
bin/setup-subq-infinitary.sh
bin/update-infinitary.sh --check
```

## Datos de la conexión SubQ

| Ajuste | Valor |
| --- | --- |
| Base URL | `https://api.subq.ai/v1` |
| API | compatible con OpenAI (`openai-completions`) |
| Modelo | `subq-savant-latest` (alias de `subq-savant-1.4`) |
| Contexto | 4 000 000 tokens |
| Razonamiento | siempre activo (`low`, `high`, `max`; `none` devuelve 400) |
| Temperature | fija en `1` |
| Precios | 0.10 USD/1M entrada · 0.01 cacheada · 0.50 salida |

La API key se obtiene en <https://console.subq.ai/api-keys>. **Ninguna key se guarda en este repo.**

## opencode

```bash
bin/setup-subq-opencode.sh
```

Pide la key, respalda la configuración anterior, escribe `~/.config/opencode/opencode.jsonc` con el provider `subq` y exporta `SUBQ_API_KEY` en `~/.bashrc` (sin duplicar líneas). Al final ejecuta una prueba real contra la API.

## pine

```bash
bin/setup-subq-pine.sh          # conexión + key
bin/update-pine.sh             # actualizar TUI y app
bin/update-pine.sh --check     # solo comprobar
```

- La key queda en `~/.pine/.env` (modo 600) y `models.json` la referencia como `$SUBQ_API_KEY`.
- `update-pine.sh` instala la última TUI con npm (`--allow-scripts=protobufjs`), ejecuta `pine init --yes`, descarga y verifica el AppImage, sustituye la versión anterior y asegura ambos lanzadores con el icono compartido.
- El AppImage vive en `/z/appimages/pine/` con el symlink estable `Pine.AppImage`.

## Infinitary

```bash
bin/update-infinitary.sh       # instala o actualiza el paquete
bin/setup-subq-infinitary.sh   # escribe el archivo de conexión de SubQ
```

`update-infinitary.sh` consulta la última versión en GitHub, descarga el PKGBUILD oficial, verifica su SHA256, compila con `makepkg` e instala con `pacman -U`. Después regenera el icono en todas las tallas y lo copia al tema de iconos activo (evita el icono genérico en el lanzador).

`setup-subq-infinitary.sh` escribe `~/.config/infinitary/subq-models.json` en formato `models.json` de Pi. **Infinitary nunca usa una key escrita en ese archivo**: la key se aprueba una vez en la app y queda en su almacén propio.

Pasos en la app (una vez):

1. Settings (Ctrl+,) → **Intelligence** → **Connection file** → **Choose file** → elige `~/.config/infinitary/subq-models.json`.
2. La conexión SubQ aparece como *From your file / Not approved yet* → **Approve** → pega la API key → guardar.
3. En **First mate model** elige **SubQ Savant**.
4. En el **Models board** asigna SubQ Savant a los niveles de esfuerzo que uses (Premium/Hard/Normal/Simple). **Sin esto el modelo queda OFF y el first mate no arranca.**

## Problemas resueltos

### El lanzador mostraba un icono genérico para pine

![Lanzador con icono genérico](docs/screenshots/01-launcher-icono-generico.png)

Causa: solo existía el icono en 1024×1024 y el proceso de la shell (Quickshell) había cacheado el fallback. Solución aplicada:

- Instalar `pine-desktop.png` en todas las tallas estándar de hicolor (16–1024) y en `/usr/share/pixmaps`.
- Copiarlo también al tema de iconos activo (`MacTahoe-dark`).
- Regenerar cachés (`gtk-update-icon-cache -f`) y reiniciar `clavis-shell.service`.

`update-pine.sh` repite esto en cada actualización.

### Infinitary se quedaba en “Set up your first mate on this computer”

![Infinitary atascado en el gate](docs/screenshots/02-infinitary-gate-atascado.png)

La conexión estaba aprobada, pero el gate seguía abierto. El flujo correcto es:

1. Elegir el archivo de conexión y aprobarlo con la key:

   ![Botón Custom API en el gate](docs/screenshots/03-infinitary-custom-api.png)

2. Elegir **SubQ Savant** como *First mate model*.
3. Asignarlo a los niveles de esfuerzo en el **Models board**:

   ![Models board con SubQ en los cuatro niveles](docs/screenshots/04-infinitary-models-slots.png)

El paso 3 era el que faltaba: sin ninguna asignación el modelo está “OFF” para el routing (`assignments: {}`) y el first mate no lo considera disponible.

## Actualizar

```bash
make update                  # pine + Infinitary
bin/update-pine.sh --check
bin/update-infinitary.sh --check
```

## Seguridad

- opencode: `SUBQ_API_KEY` en `~/.bashrc`.
- pine: `SUBQ_API_KEY` en `~/.pine/.env` (modo 600).
- Infinitary: la key se guarda en su almacén propio tras aprobarla en la app.
- Este repo no contiene keys. Si una key se expone (por ejemplo en un log), rótala en <https://console.subq.ai/api-keys> y vuelve a aprobarla.

## Distribución con chezmoi

En `rf-dotfiles`:

- `dot_local/share/subq-setup/` → `~/.local/share/subq-setup`.
- `run_after_sync-subq-setup.sh.tmpl` → copia la carpeta a `/zt/subq-setup` en cada `chezmoi apply` si `/zt` existe y el usuario puede escribir.
