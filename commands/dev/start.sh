# Start services for the development environment

requires_wpr_project

# Force containers to be recreated whenever they start
run_wpr docker:compose rm -sf
run_wpr docker:compose up --no-build --force-recreate
