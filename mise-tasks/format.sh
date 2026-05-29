#!/usr/bin/env bash

#MISE description="Formatar os scripts com shfmt"
#USAGE flag "--check" help="Check formatting without making changes" default="false"

check_code="${usage_check:-false}"

shfmt_args=()
if [[ "$check_code" == "true" ]]; then
    shfmt_args+=("-d")
else
    shfmt_args+=("-w")
fi

shfmt "${shfmt_args[@]}" .
