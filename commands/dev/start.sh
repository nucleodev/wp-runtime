# Start services for the development environment

#run_nw_dev docker:compose config
#exit

# Force the container to be recreated whenever it starts
run_nw_dev docker:compose rm -sf
run_nw_dev docker:compose up --no-build --force-recreate
