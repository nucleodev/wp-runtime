# Build an image for website development with specific PHP and Node versions

##
# Use "docker buildx bake" instead of "docker compose build" because Compose adds "com.docker.compose.*" labels to the image.
# These labels cause containers later started with "docker run" (using the same image) to appear in the output of
# the stack ("docker compose up") as if they were part of it.
# With "bake", the build uses docker-compose.yml build definitions without that behavior.
##

requires_wpr_project
load_wpr_runtime_env "$_WPR_CONFIG_FILE" "$_WPR_DEFAULT_CONFIG_FILE"

# Run the build in this project context
cd "$_WPR_DIR/docker" || exit 1

export PHP_VERSION="${usage_php:-${WPR_RUNTIME__PHP_VERSION:?--php é obrigatório}}"
export NODE_VERSION="${usage_node:-${WPR_RUNTIME__NODE_VERSION:?--node é obrigatório}}"

if is_true "${usage_include_sqlsrv:-}" >/dev/null 2>&1; then
    export INCLUDE_SQLSRV="yes"
else
    export INCLUDE_SQLSRV="${WPR_RUNTIME__INCLUDE_SQLSRV:-no}"
fi

export IMAGE_TAG="${usage_tag_name:-${WPR_RUNTIME__IMAGE_TAG:-$(generate_wpr_image_tag "$PHP_VERSION" "$NODE_VERSION" "$INCLUDE_SQLSRV")}}"
image_ref="$_WPR_IMAGE_NAME:$IMAGE_TAG"

if is_true "${usage_if_missing:-no}" >/dev/null 2>&1 && check_docker_image "$image_ref"; then
    echo "Imagem já existe, pulando build: $image_ref"
    exit 0
fi

declare -a build_args
eval "build_args=(${usage_build_args:-})"

docker buildx bake --load "${build_args[@]}"
