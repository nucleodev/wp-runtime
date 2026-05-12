# Build an image for website development with specific PHP and Node versions

##
# Use "docker buildx bake" instead of "docker compose build" because Compose adds "com.docker.compose.*" labels to the image.
# These labels cause containers later started with "docker run" (using the same image) to appear in the output of
# the stack ("docker compose up") as if they were part of it.
# With "bake", the build uses docker-compose.yml build definitions without that behavior.
##

requires_nw_project
load_nw_dev_runtime_env "$_NW_DEV_CONFIG_FILE" "$_NW_DEV_DEFAULT_CONFIG_FILE"

# Run the build in this project context
cd "$_NW_DEV_DIR/docker" || exit 1

export PHP_VERSION="${usage_php:-${NW_DEV_RUNTIME__PHP_VERSION:?--php é obrigatório}}"
export NODE_VERSION="${usage_node:-${NW_DEV_RUNTIME__NODE_VERSION:?--node é obrigatório}}"

if is_true "${usage_include_sqlsrv:-}" >/dev/null 2>&1; then
    export INCLUDE_SQLSRV="yes"
else
    export INCLUDE_SQLSRV="${NW_DEV_RUNTIME__INCLUDE_SQLSRV:-no}"
fi

export IMAGE_TAG="${usage_tag_name:-${NW_DEV_RUNTIME__IMAGE_TAG:-$(generate_nw_image_tag "$PHP_VERSION" "$NODE_VERSION" "$INCLUDE_SQLSRV")}}"

declare -a build_args
eval "build_args=(${usage_build_args:-})"

docker buildx bake --load "${build_args[@]}"
