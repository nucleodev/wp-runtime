#!/usr/bin/env bash

#MISE description="Configura o ambiente de desenvolvimento"
#MISE alias=["dev:setup"]

set -euo pipefail

# Set a Docker configuration directory separate from the system default
if [[ -n "$DOCKER_CONFIG" ]] && echo "$DOCKER_CONFIG" | grep -q "$PROJECT_ROOT"; then
    mkdir -p "$DOCKER_CONFIG/cli-plugins"

    # Make the project-installed docker-compose available to "docker compose"
    ln -sf "$(mise which docker-compose)" "$DOCKER_CONFIG/cli-plugins/docker-compose"
fi

# Initialize the root .env file
if [[ ! -f "$PROJECT_ROOT/.env" && -f "$PROJECT_ROOT/.env.example" ]]; then
    echo "-- Criando .env para o root do projeto"
    cp -a "$PROJECT_ROOT/.env.example" "$PROJECT_ROOT/.env"
    chown "$USER_ID:$GROUP_ID" "$PROJECT_ROOT/.env"
fi

# Configure hk in the local repository hooks (.git/hooks/...)
echo "-- Configurando hk nos hooks do Git"

# Remove local hooksPath if set to avoid conflicts with hk
git_core_hooks_path="$(git -C "$PROJECT_ROOT" config --local --get-all core.hooksPath 2>/dev/null || true)"
if [[ -n "$git_core_hooks_path" ]]; then
    git -C "$PROJECT_ROOT" config --local --unset-all core.hooksPath
    echo "Diretório \"$git_core_hooks_path\" removido do core.hooksPath local do git."
fi

hk install --mise
