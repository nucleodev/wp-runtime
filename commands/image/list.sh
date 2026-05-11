# List all legacy runtime images
docker images \
    -f "reference=example-org/wordpress-image" \
    -f "reference=*/example-org/wordpress-image" \
    --format "table {{.Repository}}:{{.Tag}}\t{{.ID}}\t{{.Size}}"
