#!/usr/bin/env bash
set -Eeuo pipefail

# Check whether a WP Runtime image already exists

requires_wpr_project
load_wpr_runtime_env "$_WPR_CONFIG_FILE" "$_WPR_DEFAULT_CONFIG_FILE"

IMAGE_TAG="${usage_tag_name:-${WPR_RUNTIME__IMAGE_TAG:-}}"

# If no tag was explicitly provided, generate one from the PHP and Node versions and whether SQLSRV is included.
if [[ -z "$IMAGE_TAG" ]]; then
    PHP_VERSION="${usage_php:-${WPR_RUNTIME__PHP_VERSION:?--php é obrigatório}}"
    NODE_VERSION="${usage_node:-${WPR_RUNTIME__NODE_VERSION:?--node é obrigatório}}"

    if is_true "${usage_include_sqlsrv:-}" >/dev/null 2>&1; then
        INCLUDE_SQLSRV="yes"
    else
        INCLUDE_SQLSRV="${WPR_RUNTIME__INCLUDE_SQLSRV:-no}"
    fi

    IMAGE_TAG="$(generate_wpr_image_tag "$PHP_VERSION" "$NODE_VERSION" "$INCLUDE_SQLSRV")"
fi

image_ref="$_WPR_IMAGE_NAME:$IMAGE_TAG"

# Check whether the image exists
if ! current_builder_version="$(get_docker_image_builder_version "$image_ref" 2>/dev/null)"; then
    echo "Imagem não encontrada: $image_ref" >&2
    exit 1
fi

# Check that the image was built with the same builder version to avoid incompatibilities
if [[ "$_WPR_VERSION" != "$current_builder_version" ]]; then
    echo "A imagem \"$image_ref\" existe mas não é compatível com a versão $_WPR_VERSION do WP Runtime" >&2
    exit 1
fi

echo "Imagem encontrada: $image_ref"
exit 0
