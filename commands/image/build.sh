# Build an image for website development with specific PHP and Node versions

##
# Use "docker buildx bake" instead of "docker compose build" because Compose adds "com.docker.compose.*" labels to the image.
# These labels cause containers later started with "docker run" (using the same image) to appear in the output of
# the stack ("docker compose up") as if they were part of it.
# With "bake", the build uses docker-compose.yml build definitions without that behavior.
##

load_nw_dev_configs "$_NW_DEV_CONFIG_FILE" "$_NW_DEV_DEFAULT_CONFIG_FILE"

# Run the build in this project context
cd "$_NW_DEV_DIR/docker" || exit 1

#echo "PHP: ${NW_DEV_IMAGE__PHP_VERSION:-}"
#echo "Node: ${NW_DEV_IMAGE__NODE_VERSION:-}"
#echo "Tag: ${NW_DEV_IMAGE__TAG:-}"

export PHP_VERSION="${usage_php:-${NW_DEV_IMAGE__PHP_VERSION:?--php é obrigatório}}"
export NODE_VERSION="${usage_node:-${NW_DEV_IMAGE__NODE_VERSION:?--node é obrigatório}}"
export INCLUDE_SQLSRV="${usage_include_sqlsrv:-${NW_DEV_IMAGE__INCLUDE_SQLSRV:-no}}"
export IMAGE_TAG="${usage_tag_name:-${NW_DEV_IMAGE__TAG:-$(generate_nw_image_tag "$PHP_VERSION" "$NODE_VERSION" "$INCLUDE_SQLSRV")}}"

# Transforma os argumentos em array
declare -a build_args
eval "build_args=(${usage_build_args:-})"

docker buildx bake --load "${build_args[@]}"
