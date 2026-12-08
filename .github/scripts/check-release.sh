#!/usr/bin/env bash
set -euo pipefail

: "${TAG:?TAG is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
git check-ref-format "refs/tags/$TAG"

# Listing releases includes drafts; fail closed on API or response errors.
releases="$(gh api --paginate --slurp "repos/$GITHUB_REPOSITORY/releases?per_page=100")"
state="$(jq -er --arg tag "$TAG" '
    if type != "array" or any(.[]; type != "array") then error("invalid releases response")
    else [ .[][] | select(.tag_name == $tag) ] |
      if length == 0 then "none"
      elif length > 1 then error("multiple releases use this tag")
      elif (.[0].draft | type) != "boolean" or (.[0].prerelease | type) != "boolean" then error("invalid release state")
      elif .[0].draft then "draft"
      elif .[0].prerelease then "prerelease"
      else "published" end
    end' <<<"$releases")"

case "$state" in
    published)
        echo "$TAG is already published; no draft will be created."
        echo 'create_draft=false' >>"$GITHUB_OUTPUT"
        exit 0
        ;;
    prerelease)
        echo "::error::A published prerelease already exists for $TAG; resolve it manually."
        exit 1
        ;;
esac

# A matching draft may refer to an existing tag. Never attach a package built
# from another commit to that tag, including when the tag is annotated.
if refs="$(git ls-remote --exit-code origin "refs/tags/$TAG" "refs/tags/$TAG^{}")"; then
    if [[ "$state" == none ]]; then
        echo "::error::Tag $TAG exists without a release; resolve it manually."
        exit 1
    fi
    tag_commit="$(awk -v tag="refs/tags/$TAG^{}" '$2 == tag { print $1; found=1 } END { if (!found) exit 1 }' <<<"$refs")" \
        || tag_commit="$(awk -v tag="refs/tags/$TAG" '$2 == tag { print $1; found=1 } END { if (!found) exit 1 }' <<<"$refs")"
    if [[ "$tag_commit" != "$(git rev-parse HEAD)" ]]; then
        echo "::error::Draft tag $TAG does not point to the commit being packaged."
        exit 1
    fi
else
    status=$?
    if [[ "$status" -ne 2 ]]; then
        echo "::error::Could not check tag $TAG on the remote."
        exit "$status"
    fi
fi

echo 'create_draft=true' >>"$GITHUB_OUTPUT"
echo "A draft for $TAG can be created or updated."
