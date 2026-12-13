#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_IMAGES_LOADED:-}" ]] && return 0
__WPR_LIB_IMAGES_LOADED=1

##
# Identify whether this wpr runs from its development repository ("development") or from a published package ("release").
#
# Published packages are generated with "git archive" and never contain ".git", which is a file in a Git worktree.
##
get_wpr_build_environment() {
    local wpr_dir="${1:?Missing wpr directory}"

    if [[ -e "$wpr_dir/.git" ]]; then
        echo "development"
    else
        echo "release"
    fi
}
export -f get_wpr_build_environment

##
# List, as a JSON array, the versions from the images file that are older than the given version.
##
get_wpr_older_image_versions() {
    local images_file="${1:?Missing images file}"
    local current_version="${2:?Missing current version}"
    local versions version
    local -a older=()

    versions="$(jq -r '[.[].Config.Labels["org.opencontainers.image.version"] // empty] | unique[]' "$images_file")" \
        || return 1

    while IFS= read -r version; do
        if [[ -n "$version" ]] && version_compare "$version" "<" "$current_version"; then
            older+=("$version")
        fi
    done <<<"$versions"

    jq -cn '$ARGS.positional' --args -- "${older[@]}"
}
export -f get_wpr_older_image_versions

##
# Decide what to do with each image matched by the prune criteria. Prints a JSON array, oldest image first, in which
# "action" is:
# - "remove": the image can be removed, after removing the containers in "containers" (only with force);
# - "stopped": kept, because stopped containers use it;
# - "running": kept, because at least one active container uses it.
#
# Untagged images always match: they were replaced by a newer build of the same tag. Images that have a tag from another
# repository are ignored, because an image built on top of WP Runtime inherits its labels.
##
plan_wpr_image_prune() {
    local images_file="${1:?Missing images file}"
    local containers_file="${2:?Missing containers file}"
    local image_name="${3:?Missing image name}"
    local current_version="${4:?Missing current version}"
    local include_all="${5:-false}"
    local force="${6:-false}"
    local older_versions

    older_versions="$(get_wpr_older_image_versions "$images_file" "$current_version")" || return 1

    jq -n \
        --slurpfile images "$images_file" \
        --slurpfile containers "$containers_file" \
        --arg image_name "$image_name" \
        --argjson older_versions "$older_versions" \
        --argjson include_all "$include_all" \
        --argjson force "$force" '
        def is_wpr_tag: sub(":[^:/]*$"; "") | . == $image_name or endswith("/" + $image_name);

        ($containers[0] | map({
            id: .Id,
            image: .Image,
            name: (.Name | ltrimstr("/")),
            project: (.Config.Labels["com.docker.compose.project"] // ""),
            active: (.State.Status | IN("exited", "created", "dead") | not)
        })) as $containers
        | $images[0]
        | unique_by(.Id)
        | map({
            id: .Id,
            created: .Created,
            size: .Size,
            tags: (.RepoTags // []),
            version: (.Config.Labels["org.opencontainers.image.version"] // ""),
            environment: (.Config.Labels["wp-runtime.build.environment"] // "")
        })
        | map(
            select(.tags | all(is_wpr_tag))
            | select($include_all or (.tags | length == 0) or (.version | IN($older_versions[])))
            | .id as $id
            | .containers = [$containers[] | select(.image == $id)]
            | .action = (
                if any(.containers[]; .active) then "running"
                elif (.containers | length) > 0 and ($force | not) then "stopped"
                else "remove" end
            )
        )
        | sort_by(.created)
    '
}
export -f plan_wpr_image_prune
