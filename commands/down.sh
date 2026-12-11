#!/usr/bin/env bash
set -Eeuo pipefail

# Stop and remove containers and networks created by up

requires_wpr_project

# Stopping the environment must work even when the PHP configuration became invalid
export _WPR_IGNORE_INVALID_PHP_CONFIG=1

model_file="$(mktemp)"
trap 'rm -f "$model_file"' EXIT

build_wpr_model_file "$model_file"
prepare_wpr_host_paths "$model_file"

run_wpr docker:compose down --remove-orphans 2>/dev/null || true
