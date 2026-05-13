# Check whether a WP Runtime image already exists

requires_wpr_project
load_wpr_runtime_env "$_WPR_CONFIG_FILE" "$_WPR_DEFAULT_CONFIG_FILE"

PHP_VERSION="${usage_php:-${WPR_RUNTIME__PHP_VERSION:?--php é obrigatório}}"
NODE_VERSION="${usage_node:-${WPR_RUNTIME__NODE_VERSION:?--node é obrigatório}}"

if is_true "${usage_include_sqlsrv:-}" >/dev/null 2>&1; then
    INCLUDE_SQLSRV="yes"
else
    INCLUDE_SQLSRV="${WPR_RUNTIME__INCLUDE_SQLSRV:-no}"
fi

IMAGE_TAG="${usage_tag_name:-${WPR_RUNTIME__IMAGE_TAG:-$(generate_wpr_image_tag "$PHP_VERSION" "$NODE_VERSION" "$INCLUDE_SQLSRV")}}"
image_ref="$_WPR_IMAGE_NAME:$IMAGE_TAG"

if check_docker_image "$image_ref"; then
    echo "Imagem encontrada: $image_ref"
    exit 0
fi

echo "Imagem não encontrada: $image_ref" >&2
exit 1
