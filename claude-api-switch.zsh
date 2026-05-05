#!/usr/bin/env zsh

setopt local_options no_unset pipe_fail

typeset -A PROFILES
PROFILES=(
  official "${HOME}/.zsh_secrets"
  deepseek "${HOME}/.zsh_secrets_claude_deepseek"
  xiaomi "${HOME}/.zsh_secrets_claude_xiaomi"
)

PROFILE_ORDER=(
  official
  deepseek
  xiaomi
)

is_sourced() {
  [[ "${ZSH_EVAL_CONTEXT:-}" == *:file ]]
}

usage() {
  cat <<'EOF'
Usage:
  source ./claude-api-switch.zsh

Behavior:
  - Shows an interactive menu.
  - Loads the selected secrets file into the current shell only.

Important:
  - Do not run with `./claude-api-switch.zsh`.
  - Use `source` or `.` so the current shell environment can be updated.
EOF
}

validate_profiles() {
  local profile path
  for profile in "${PROFILE_ORDER[@]}"; do
    path="${PROFILES[${profile}]}"
    if [[ ! -f "${path}" ]]; then
      echo "Missing profile file: ${path}"
      return 1
    fi
  done
}

pick_profile() {
  local options=("${PROFILE_ORDER[@]}" "cancel")
  local choice

  echo "Select Claude Code API profile:"
  select choice in "${options[@]}"; do
    if [[ -z "${choice:-}" ]]; then
      echo "Invalid selection. Try again."
      continue
    fi

    if [[ "${choice}" == "cancel" ]]; then
      echo "Cancelled."
      return 1
    fi

    REPLY_PROFILE="${choice}"
    return 0
  done
}

activate_profile() {
  local profile="${1}"
  local target="${PROFILES[${profile}]}"

  # Load the chosen file into the current shell without printing its content.
  source "${target}"
  export CLAUDE_CODE_API_PROFILE="${profile}"

  echo "Activated profile: ${profile}"
}

main() {
  if ! is_sourced; then
    usage
    return 1
  fi

  if [[ $# -gt 0 ]]; then
    usage
    return 1
  fi

  validate_profiles
  pick_profile
  activate_profile "${REPLY_PROFILE}"
}

main "$@"
