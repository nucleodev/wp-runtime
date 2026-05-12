# Start services for the development environment

requires_nw_project
refresh_nw_dev_manifest >/dev/null

# Force containers to be recreated whenever they start
run_nw_dev docker:compose rm -sf
run_nw_dev docker:compose up --no-build --force-recreate
