#!/usr/bin/env bash

#MISE description="Run the automated tests"

set -euo pipefail

python3 -m unittest discover -s "$PROJECT_ROOT/tests" "$@"
