#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_COMMANDS_LOADED:-}" ]] && return 0
__WPR_LIB_COMMANDS_LOADED=1

resolve_command() {
    local input_command="$1"

    if ! command -v jq >/dev/null 2>&1; then
        echo "Dependência não encontrada: jq" >&2
        return 1
    fi

    local resolved_command

    # Primeiro tenta encontrar um comando com o mesmo nome informado
    resolved_command="$(
        usage generate json -f "$_WPR_USAGE_SPEC_PATH" \
            | jq -r --arg command "$input_command" '
                .cmd.subcommands
                | if has($command) then $command else empty end
            '
    )"

    if [[ -n "$resolved_command" ]]; then
        echo "$resolved_command"
        return 0
    fi

    # If the name is not found, look for a command with this alias
    resolved_command="$(
        usage generate json -f "$_WPR_USAGE_SPEC_PATH" \
            | jq -r --arg command "$input_command" '
                .cmd.subcommands
                | to_entries[]
                | select(
                    ((.value.aliases // []) | index($command))
                    or ((.value.hidden_aliases // []) | index($command))
                )
                | .key
            ' \
            | head -n 1
    )"

    if [[ -n "$resolved_command" ]]; then
        echo "$resolved_command"
        return 0
    fi

    return 1
}
export -f resolve_command

resolve_command_alias() {
    local input_command="$1"

    usage generate json -f "$_WPR_USAGE_SPEC_PATH" \
        | jq -r --arg command "$input_command" '
            .cmd.subcommands
            | to_entries[]
            | select(
                .key == $command
                or ((.value.aliases // []) | index($command))
                or ((.value.hidden_aliases // []) | index($command))
            )
            | .key
        ' \
        | head -n 1
}
export -f resolve_command_alias
