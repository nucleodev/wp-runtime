# Run dip with the configuration applied

check_dependency "dip" "mise use -g ruby@latest && mise use -g gem:dip@latest" "exit"

requires_wpr_project

current_dir="$(pwd)"
if [[ "$current_dir" == "$_WPR_PROJECT_ROOT" ]]; then
    work_dir_rel_path=""
elif [[ "$current_dir" == "$_WPR_PROJECT_ROOT"/* ]]; then
    work_dir_rel_path="${current_dir#"$_WPR_PROJECT_ROOT"/}"
else
    work_dir_rel_path=""
fi

if [[ -n "$work_dir_rel_path" ]]; then
    work_dir_suffix="/$work_dir_rel_path"
else
    work_dir_suffix=""
fi

export WORK_DIR_REL_PATH="$work_dir_rel_path"
export WORK_DIR_SUFFIX="$work_dir_suffix"

resolved_compose_file="$(mktemp --suffix=.yml)"
resolved_dip_file="$(mktemp --suffix=.yml)"
trap 'rm -f "$resolved_compose_file" "$resolved_dip_file"' EXIT

run_wpr docker:compose config >"$resolved_compose_file"

WPR_DIP_COMPOSE_FILE="$resolved_compose_file" \
    yq eval '.compose.files = [strenv(WPR_DIP_COMPOSE_FILE)]' "$_WPR_DIR/templates/dip.yml" >"$resolved_dip_file"

declare -a dip_args
eval "dip_args=(${usage_dip_args:-})"

cd "$_WPR_PROJECT_ROOT" || exit 1
DIP_FILE="$resolved_dip_file" dip "${dip_args[@]}"
