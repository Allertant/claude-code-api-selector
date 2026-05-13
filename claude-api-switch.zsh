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

# 加载各 provider 的用量查询实现。
source "${0:A:h}/ccapi-usage-providers.zsh"

# ─── 轮询状态 ─────────────────────────────────────────────
# 重复 source 时（如 source ~/.zshrc），先杀掉旧轮询进程，避免孤儿进程。
if [[ -n "${_CCAPI_POLLER_PID:-}" ]]; then
  kill "$_CCAPI_POLLER_PID" 2>/dev/null
  wait "$_CCAPI_POLLER_PID" 2>/dev/null
fi
typeset -g  _CCAPI_POLLER_PID=""
typeset -g  _CCAPI_POLLER_PROFILE=""

# 按终端隔离：每个终端用独立的 quota 文件，避免多终端互相覆盖。
_ccapi_init_quota_file() {
  local tty_id
  tty_id=$(tty 2>/dev/null | sed 's|^/dev/||; s|/|-|g')
  [[ -z "$tty_id" || "$tty_id" == *"not a tty"* ]] && tty_id="$$"
  _CCAPI_QUOTA_FILE="${HOME}/.ccapi/quota-${tty_id}.txt"
  # 通过环境变量传递给 Claude Code 的 statusline 子进程
  export CCAPI_QUOTA_FILE="$_CCAPI_QUOTA_FILE"
}
typeset -g _CCAPI_QUOTA_FILE=""
_ccapi_init_quota_file

# 确保 quota 目录存在。
mkdir -p "${_CCAPI_QUOTA_FILE:h}" 2>/dev/null

# shell 退出时自动清理轮询进程。
_ccapi_cleanup() {
  _ccapi_stop_poller
  rm -f "$_CCAPI_QUOTA_FILE" 2>/dev/null
}
trap '_ccapi_cleanup' EXIT

# 停止当前轮询进程。
_ccapi_stop_poller() {
  if [[ -n "$_CCAPI_POLLER_PID" ]]; then
    setopt localoptions no_notify
    kill "$_CCAPI_POLLER_PID" 2>/dev/null
    wait "$_CCAPI_POLLER_PID" 2>/dev/null
    _CCAPI_POLLER_PID=""
    _CCAPI_POLLER_PROFILE=""
  fi
}

# 无公开 API 的 provider，只在激活时获取一次，不启动轮询。
typeset -ga _CCAPI_SKIP_POLLER
_CCAPI_SKIP_POLLER=(xiaomi)

# 启动后台轮询。
_ccapi_start_poller() {
  local profile="$1"

  # 无 API 的 provider：获取一次就结束，不启动后台进程
  if (( ${_CCAPI_SKIP_POLLER[(Ie)$profile]} )); then
    _ccapi_fetch_and_write_quota "$profile" "$_CCAPI_QUOTA_FILE"
    return 0
  fi

  # 没有依赖就跳过（静默）
  command -v curl &>/dev/null && command -v jq &>/dev/null || return 0

  # 先做一次，让 statusline 立刻有数据
  _ccapi_fetch_and_write_quota "$profile" "$_CCAPI_QUOTA_FILE"

  (
    trap - EXIT  # 子 shell 不需要父级的清理 trap
    local parent_pid=$$
    local no_change_count=0
    while true; do
      # 父进程已死则退出，防止 shell 崩溃后轮询成为孤儿进程。
      kill -0 "$parent_pid" 2>/dev/null || exit 0

      # 自适应间隔：连续无变化 → 逐步拉长
      if (( no_change_count >= 60 )); then
        sleep 300      # 30min+ 无变化 → 5min
      elif (( no_change_count >= 20 )); then
        sleep 60       # 10min+ 无变化 → 1min
      else
        sleep 30       # 默认 30s
      fi

      if _ccapi_fetch_and_write_quota "$profile" "$_CCAPI_QUOTA_FILE"; then
        no_change_count=0
      else
        (( no_change_count++ ))
      fi
    done
  ) &>/dev/null &

  _CCAPI_POLLER_PID=$!
  _CCAPI_POLLER_PROFILE="$profile"
}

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
  ccapi usage
  ccapi help

说明:
  - `ccapi` 不带参数时，会弹出交互菜单
  - `ccapi <profile>` 会直接切换到指定配置
  - `ccapi usage` 查询当前 provider 的剩余容量
  - 切换只影响当前 shell

可用配置:
  glm
  deepseek
  xiaomi
EOF
}

# 在交互终端里绘制一个简单的三行菜单，当前项前面用 `>` 标记。
_ccapi_render_menu() {
  local current_index="$1"
  local i profile prefix

  printf '\r'
  for (( i = 1; i <= ${#_CCAPI_PROFILE_ORDER[@]}; i++ )); do
    profile="${_CCAPI_PROFILE_ORDER[i]}"
    if (( i == current_index )); then
      prefix=">"
    else
      prefix=" "
    fi

    printf '%s %s\n' "${prefix}" "${profile}"
  done

  printf '\n使用上下方向键切换，回车确认，q 取消。'
}

# 读取方向键输入并更新当前选项。
_ccapi_pick_and_activate() {
  if [[ ! -t 0 || ! -t 1 ]]; then
    echo "当前终端不支持交互式菜单。"
    echo "请直接使用: ccapi <profile>"
    return 1
  fi

  local current_index=1
  local key
  local escape_sequence
  local total_lines=$((${#_CCAPI_PROFILE_ORDER[@]} + 1))
  local first_draw=1

  echo "请选择 Claude Code API 配置:"

  if command -v echoti >/dev/null 2>&1; then
    echoti civis 2>/dev/null || true
  fi

  while true; do
    if (( first_draw )); then
      first_draw=0
    else
      printf '\r'
      printf '\033[%dA' "${total_lines}"
    fi

    _ccapi_render_menu "${current_index}"

    IFS= read -rsk1 key

    if [[ "${key}" == $'\n' || "${key}" == $'\r' ]]; then
      break
    fi

    if [[ "${key}" == "q" ]]; then
      echo
      echo "已取消。"
      if command -v echoti >/dev/null 2>&1; then
        echoti cnorm 2>/dev/null || true
      fi
      return 0
    fi

    if [[ "${key}" == $'\x1b' ]]; then
      IFS= read -rsk2 escape_sequence
      if [[ "${escape_sequence}" == "[A" ]]; then
        if (( current_index > 1 )); then
          (( current_index-- ))
        else
          current_index=${#_CCAPI_PROFILE_ORDER[@]}
        fi
      elif [[ "${escape_sequence}" == "[B" ]]; then
        if (( current_index < ${#_CCAPI_PROFILE_ORDER[@]} )); then
          (( current_index++ ))
        else
          current_index=1
        fi
      fi
    fi
  done

  echo
  if command -v echoti >/dev/null 2>&1; then
    echoti cnorm 2>/dev/null || true
  fi

  _ccapi_activate "${_CCAPI_PROFILE_ORDER[current_index]}"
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
  _ccapi_stop_poller
  echo "${profile},--" > "$_CCAPI_QUOTA_FILE"  # 写入 provider 名，避免 statusline 丢失标识
  _ccapi_unset_vars
  source "$target"
  export CLAUDE_CODE_API_PROFILE="$profile"
  _ccapi_start_poller "$profile"
  echo "已激活配置: $profile"
}

# 查询当前 provider 的用量信息。
_ccapi_query_usage() {
  local profile="${CLAUDE_CODE_API_PROFILE:-}"

  if [[ -z "$profile" ]]; then
    profile="glm"
  fi

  local query_func="${_CCAPI_USAGE_PROVIDERS[$profile]}"
  if [[ -z "$query_func" ]]; then
    echo "配置 '$profile' 暂不支持用量查询。"
    echo "当前支持: ${(k)_CCAPI_USAGE_PROVIDERS}"
    return 1
  fi

  # 检查依赖
  _ccapi_check_usage_deps || return 1

  # 调用对应 provider 的查询函数
  "$query_func"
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

  if [[ "$1" == "usage" ]]; then
    _ccapi_query_usage
    return $?
  fi

  if [[ "$1" == "help" || "$1" == "-h" || "$1" == "--help" ]]; then
    _ccapi_usage
    return 0
  fi

  _ccapi_activate "$1"
}

# 首次加载时自动激活默认配置。
if [[ -z "${CLAUDE_CODE_API_PROFILE:-}" ]]; then
  _ccapi_activate glm &>/dev/null
fi
