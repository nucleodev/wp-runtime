#!/usr/bin/env bash
set -Eeuo pipefail

# Generate the completion script for the current shell

shell="${usage_shell:?--shell é obrigatório}"

usage g completion "$shell" wpr -f "$_WPR_USAGE_SPEC_PATH"
