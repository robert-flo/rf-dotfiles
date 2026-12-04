# SubQ Setup - atajos para los scripts de este repo
SHELL := /bin/bash
REPO  := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
BIN   := $(REPO)/bin
ZT_DIR ?= /zt/subq-setup

.PHONY: help check install opencode pine pine-update infinitary infinitary-update update sync-zt

help: ## Muestra esta ayuda
	@printf '\nUso: make <target>\n\n'
	@grep -E '^[a-zA-Z0-9_-]+:.*?## ' $(MAKEFILE_LIST) \
	  | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'
	@printf '\n'

check: ## shellcheck de todos los scripts
	shellcheck $(BIN)/*.sh

opencode: ## Configura SubQ en opencode
	$(BIN)/setup-subq-opencode.sh

pine: ## Configura SubQ en pine (models.json + .env)
	$(BIN)/setup-subq-pine.sh

pine-update: ## Actualiza la TUI y el AppImage de pine
	$(BIN)/update-pine.sh

infinitary: ## Escribe el archivo de conexión de SubQ para Infinitary
	$(BIN)/setup-subq-infinitary.sh

infinitary-update: ## Instala o actualiza Infinitary
	$(BIN)/update-infinitary.sh

install: opencode pine infinitary ## Ejecuta los tres setups (pide la API key)

update: pine-update infinitary-update ## Actualiza pine e Infinitary

sync-zt: ## Copia esta carpeta a /zt/subq-setup
	install -d $(ZT_DIR)
	cp -a $(REPO)/. $(ZT_DIR)/
	@echo "[OK] copiado a $(ZT_DIR)"
