#!/usr/bin/env bash
set -Eeuo pipefail

# Remove WP Runtime images that are no longer needed

##
# Images are selected by label instead of name, because an image loses its name when its tag is built again. The title
# label is also present in images built before the "wp-runtime.*" labels existed.
# Active containers are never touched, and images are removed without "--force", so Docker refuses any image that starts
# being used after the list is displayed.
##

include_all=false
force=false
is_true "${usage_all:-}" && include_all=true
is_true "${usage_force:-}" && force=true

images_file="$(mktemp)"
containers_file="$(mktemp)"
trap 'rm -f "$images_file" "$containers_file"' EXIT

# Without "--all", Docker with the containerd image store omits untagged images. Listings are stored in variables so a
# Docker failure stops the command instead of looking like an empty selection.
image_ids="$(docker image ls --all --quiet --no-trunc --filter "label=org.opencontainers.image.title=WP Runtime")"
if [[ -z "$image_ids" ]]; then
    echo "No WP Runtime images found."
    exit 0
fi
mapfile -t image_ids < <(sort -u <<<"$image_ids")
docker image inspect "${image_ids[@]}" >"$images_file"

container_ids="$(docker container ls --all --quiet --no-trunc)"
if [[ -n "$container_ids" ]]; then
    mapfile -t container_ids <<<"$container_ids"
    # A container removed after the listing makes inspect fail, but the others are still printed
    docker container inspect "${container_ids[@]}" >"$containers_file" 2>/dev/null || true
else
    echo '[]' >"$containers_file"
fi

plan="$(plan_wpr_image_prune "$images_file" "$containers_file" "$_WPR_IMAGE_NAME" "$_WPR_VERSION" "$include_all" "$force")"

# Print the images with the given action, one per line
print_images() {
    jq -r --arg action "$1" '
        def gigabytes: . / 10000000 | round / 100 | tostring + " GB";
        .[]
        | select(.action == $action)
        | "  " + ([
            (.id | ltrimstr("sha256:") | .[:12]),
            (.created | .[:10]),
            (.size | gigabytes),
            "v" + (if .version == "" then "?" else .version end)
                + (if .environment == "development" then " (dev)" else "" end),
            (if .tags == [] then "<untagged>" else (.tags | join(", ")) end)
        ] | join("  "))
        + (if .containers == [] then "" else
            "\n      containers: " + (.containers
                | map(.name + (if .project == "" then "" else " [project " + .project + "]" end))
                | join(", "))
        end)
    ' <<<"$plan"
}

count_images() {
    jq --arg action "$1" 'map(select(.action == $action)) | length' <<<"$plan"
}

if (($(count_images running) > 0)); then
    echo "Kept, in use by active containers (run \"wpr down\" in the project to release them):"
    print_images running
    echo
fi

if (($(count_images stopped) > 0)); then
    echo "Kept, in use by stopped containers (use --force to also remove those containers):"
    print_images stopped
    echo
fi

total_images="$(count_images remove)"
if ((total_images == 0)); then
    echo "No images to remove."
    exit 0
fi

echo "Images to remove:"
print_images remove
# Images share layers, so the sum of their sizes is only an upper bound
jq -r '
    map(select(.action == "remove"))
    | "Total: \(length) image(s), up to \(map(.size) | add / 10000000 | round / 100) GB"
        + " (shared layers are counted more than once)"
' <<<"$plan"

total_containers="$(jq '[.[] | select(.action == "remove") | .containers[]] | length' <<<"$plan")"
if ((total_containers > 0)); then
    echo "${total_containers} stopped container(s) will also be removed."
fi

if is_true "${usage_dry_run:-}"; then
    echo "Dry run: nothing was removed."
    exit 0
fi

if ! is_true "${usage_yes:-}"; then
    confirm=""
    read -r -p "Continue? [y/N] " confirm || true
    if [[ "${confirm,,}" != "y" ]]; then
        echo "Cancelled"
        exit 0
    fi
fi

# Try every image even if one fails. Containers are also removed without "--force", so one started after the list was
# displayed is kept, and so is its image. Their volumes are never removed.
failed=0
removed=0
while IFS= read -r image; do
    mapfile -t containers < <(jq -r '.containers[].id' <<<"$image")
    if ((${#containers[@]} > 0)) && ! docker container rm "${containers[@]}" >/dev/null; then
        failed=1
        continue
    fi

    # An ID with several tags is refused by Docker, so tagged images are removed by tag
    mapfile -t references < <(jq -r 'if .tags == [] then .id else .tags[] end' <<<"$image")
    if docker image rm "${references[@]}" >/dev/null; then
        removed=$((removed + 1))
    else
        failed=1
    fi
done < <(jq -c '.[] | select(.action == "remove")' <<<"$plan")

echo "${removed} of ${total_images} image(s) removed."
if ((failed)); then
    echo "Some images could not be removed." >&2
    exit 1
fi
