#!/usr/bin/env bash
set -Eeuo pipefail

# List all WP Runtime images
docker images \
    -f "reference=nucleodev/wp-runtime" \
    -f "reference=*/nucleodev/wp-runtime" \
    --format "table {{.Repository}}:{{.Tag}}\t{{.ID}}\t{{.Size}}"
