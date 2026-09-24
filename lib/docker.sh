#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_DOCKER_LOADED:-}" ]] && return 0
__WPR_LIB_DOCKER_LOADED=1

##
# Check available Docker Compose executables and run the command with the one found.
##
run_docker_compose() {
    # Check Docker Compose in the current format
    if docker compose version >/dev/null 2>&1 </dev/null; then
        docker compose "$@"
        return
    fi

    # Check Docker Compose in the legacy format
    if command -v docker-compose >/dev/null 2>&1 && docker-compose version >/dev/null 2>&1 </dev/null; then
        docker-compose "$@"
        return
    fi

    echo "Docker Compose não encontrado." >&2
    return 127
}
export -f run_docker_compose

##
# Check whether a Docker image exists locally.
##
check_docker_image() {
    local docker_image="${1:-}"

    if [[ -z "$docker_image" ]]; then
        echo "Informe o nome da imagem do Docker." >&2
        return 2
    fi

    if ! docker image inspect "$docker_image" >/dev/null 2>&1; then
        return 1
    fi
}
export -f check_docker_image

##
# Get the wp runtime version used to create a Docker image.
##
get_docker_image_builder_version() {
    local docker_image="${1:-}"

    if [[ -z "$docker_image" ]]; then
        echo "Informe o nome da imagem do Docker." >&2
        return 2
    fi

    local builder_version
    if ! builder_version="$(docker image inspect "$docker_image" --format '{{ index .Config.Labels "org.opencontainers.image.version" }}')"; then
        echo "Imagem \"$docker_image\" não encontrada." >&2
        return 1
    fi

    builder_version="$(trim "$builder_version")"
    if [[ -z "$builder_version" ]]; then
        echo "Versão do builder não identificada." >&2
        return 3
    fi

    echo "$builder_version"
}
export -f get_docker_image_builder_version
