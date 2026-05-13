# Start services for the development environment

requires_wpr_project

model_file="$(mktemp)"
trap 'rm -f "$model_file"' EXIT

build_wpr_model_file "$model_file"
prepare_wpr_host_paths "$model_file"
ensure_wpr_local_ssl \
    "$(jq -r '.paths.ssl_dir' "$model_file")" \
    "$(jq -r '.webserver.hostname' "$model_file")"

# Force containers to be recreated whenever they start
run_wpr docker:compose rm -sf
run_wpr docker:compose up --no-build --force-recreate
