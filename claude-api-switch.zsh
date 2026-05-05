#!/usr/bin/env zsh

# 这个文件用于被 ~/.zshrc 加载。
# 加载完成后，直接在当前 shell 里使用 `ccapi` 即可切换配置。

# 配置名到 secrets 文件路径的映射。这里只管理路径，不读取文件内容。
typeset -gA _CCAPI_PROFILES
_CCAPI_PROFILES=(
  glm "${HOME}/.zsh_secrets"
  deepseek "${HOME}/.zsh_secrets_claude_deepseek"
  xiaomi "${HOME}/.zsh_secrets_claude_xiaomi"
)

# 控制交互菜单和 list 输出顺序。
typeset -ga _CCAPI_PROFILE_ORDER
_CCAPI_PROFILE_ORDER=(
  glm
  deepseek
  xiaomi
)

# 切换前先清掉一组已知的 Claude Code 相关变量，避免旧值残留。
_ccapi_unset_vars() {
  unset ANTHROPIC_API_KEY
  unset ANTHROPIC_BASE_URL
  unset ANTHROPIC_AUTH_TOKEN
  unset CLAUDE_CODE_API_PROFILE
}

_ccapi_usage() {
  cat <<'EOF'
用法:
  ccapi
  ccapi <profile>
  ccapi list
  ccapi current
  ccapi help

说明:
  - `ccapi` 不带参数时，会弹出交互菜单
  - `ccapi <profile>` 会直接切换到指定配置
  - 切换只影响当前 shell

可用配置:
  glm
  deepseek
  xiaomi
EOF
}

# 激活指定配置：校验目标文件存在后，在当前 shell 中 source 它。
_ccapi_activate() {
  local profile="$1"
  local target="${_CCAPI_PROFILES[$profile]}"

  if [[ -z "$target" ]]; then
    echo "未知配置: $profile"
    echo
    _ccapi_usage
    return 1
  fi

  if [[ ! -f "$target" ]]; then
    echo "配置文件不存在: $target"
    return 1
  fi

  echo "准备切换到配置: $profile"
  echo "目标文件: $target"
  _ccapi_unset_vars
  source "$target"
  export CLAUDE_CODE_API_PROFILE="$profile"
  echo "已激活配置: $profile"
}

 # 交互式选择配置，并在选择后立即激活。
_ccapi_pick_and_activate() {
  local options=("${_CCAPI_PROFILE_ORDER[@]}" "cancel")
  local choice

  echo "请选择 Claude Code API 配置:"
  select choice in "${options[@]}"; do
    if [[ -z "${choice:-}" ]]; then
      echo "无效选择，请重新输入。"
      continue
    fi

    if [[ "$choice" == "cancel" ]]; then
      echo "已取消。"
      return 0
    fi

    _ccapi_activate "$choice"
    return $?
  done
}

ccapi() {
  if [[ $# -eq 0 ]]; then
    echo "即将进入交互式配置选择。"
    _ccapi_pick_and_activate
    return $?
  fi

  if [[ "$1" == "list" ]]; then
    echo "当前支持的配置如下:"
    local profile
    for profile in "${_CCAPI_PROFILE_ORDER[@]}"; do
      printf '%-10s -> %s\n' "$profile" "${_CCAPI_PROFILES[$profile]}"
    done
    return 0
  fi

  if [[ "$1" == "current" ]]; then
    if [[ -n "${CLAUDE_CODE_API_PROFILE:-}" ]]; then
      echo "当前 shell 中记录的配置:"
      echo "${CLAUDE_CODE_API_PROFILE}"
    else
      echo "当前 shell 里还没有记录 ccapi 配置。"
    fi
    return 0
  fi

  if [[ "$1" == "help" || "$1" == "-h" || "$1" == "--help" ]]; then
    _ccapi_usage
    return 0
  fi

  _ccapi_activate "$1"
}
