#!/usr/bin/env zsh

# ccapi-usage-providers.zsh
# 各 provider 的用量查询实现。
# 新增 provider 只需：
#   1. 实现 _ccapi_usage_xxx() 函数
#   2. 在 _CCAPI_USAGE_PROVIDERS 注册表中添加一行

# ─── Provider 注册表 ─────────────────────────────────────────
typeset -gA _CCAPI_USAGE_PROVIDERS
_CCAPI_USAGE_PROVIDERS=(
  glm       _ccapi_usage_glm
  deepseek  _ccapi_usage_deepseek
  xiaomi    _ccapi_usage_xiaomi
)

# ─── 共用工具函数 ───────────────────────────────────────────

# 将 token 数量格式化为可读形式
_ccapi_format_token_count() {
  local count="$1"
  if [[ -z "$count" || "$count" == "null" ]]; then
    echo "--"
    return
  fi
  # 去掉小数部分进行比较
  local int_count="${count%.*}"
  if (( int_count >= 1000000 )); then
    printf "%.1fM" "$(echo "scale=1; $count / 1000000" | bc)"
  elif (( int_count >= 1000 )); then
    printf "%.1fK" "$(echo "scale=1; $count / 1000" | bc)"
  else
    printf "%.0f" "$count"
  fi
}

# 检查依赖
_ccapi_check_usage_deps() {
  if ! command -v curl &>/dev/null; then
    echo "错误: 需要 curl，请先安装。"
    return 1
  fi
  if ! command -v jq &>/dev/null; then
    echo "错误: 需要 jq，请先安装 (brew install jq)。"
    return 1
  fi
}

# ─── GLM Provider ───────────────────────────────────────────

_ccapi_usage_glm() {
  local base_url="${ANTHROPIC_BASE_URL:-}"
  local auth_token="${ANTHROPIC_AUTH_TOKEN:-}"

  if [[ -z "$base_url" ]]; then
    echo "错误: ANTHROPIC_BASE_URL 未设置。"
    return 1
  fi
  if [[ -z "$auth_token" ]]; then
    echo "错误: ANTHROPIC_AUTH_TOKEN 未设置。"
    return 1
  fi

  # 从 ANTHROPIC_BASE_URL 推导 monitor base（去掉 /anthropic 后缀）
  local monitor_base="${base_url%/anthropic}"

  local quota_url="${monitor_base}/monitor/usage/quota/limit"

  # 构建 model-usage URL 的辅助函数
  local monitor_base_path="${monitor_base}/monitor/usage/model-usage"
  _glm_model_usage_url() {
    local start="$1" end="$2"
    local es="${start// /%20}" en="${end// /%20}"
    echo "${monitor_base_path}?startTime=${es}&endTime=${en}"
  }

  local end_time
  end_time="$(date '+%Y-%m-%d %H:%M:%S')"
  local today_start="${end_time%% *}"' 00:00:00'
  local d7_start="$(date -v-7d -v0H -v0M -v0S '+%Y-%m-%d %H:%M:%S')"
  local d30_start="$(date -v-30d -v0H -v0M -v0S '+%Y-%m-%d %H:%M:%S')"

  # 并发请求
  local quota_json model_today model_7d model_30d
  local quota_err today_err d7_err d30_err

  quota_json=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$quota_url" 2>&1)
  quota_err=$?

  model_today=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$(_glm_model_usage_url "$today_start" "$end_time")" 2>&1)
  today_err=$?

  model_7d=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$(_glm_model_usage_url "$d7_start" "$end_time")" 2>&1)
  d7_err=$?

  model_30d=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$(_glm_model_usage_url "$d30_start" "$end_time")" 2>&1)
  d30_err=$?

  _ccapi_format_glm_output "$quota_json" "$quota_err" \
    "$model_today" "$today_err" "$model_7d" "$d7_err" "$model_30d" "$d30_err"
}

_ccapi_format_glm_output() {
  local quota_json="$1" quota_err="$2"
  local model_today="$3" today_err="$4"
  local model_7d="$5" d7_err="$6"
  local model_30d="$7" d30_err="$8"

  local provider_label="GLM"

  # ── 颜色定义 ──
  local C_RESET='\033[0m'
  local C_BOLD='\033[1m'
  local C_DIM='\033[2m'
  local C_GREEN='\033[32m'
  local C_YELLOW='\033[33m'
  local C_RED='\033[31m'
  local C_CYAN='\033[36m'
  local C_BLUE='\033[34m'

  # 如果没设置颜色环境，去掉颜色
  if [[ -z "${TERM:-}" || "$TERM" == "dumb" ]]; then
    C_RESET='' C_BOLD='' C_DIM='' C_GREEN='' C_YELLOW='' C_RED='' C_CYAN='' C_BLUE=''
  fi

  # ── 标题 ──
  echo ""
  printf "  ${C_BOLD}${C_CYAN}%s${C_RESET} ${C_DIM}用量查询${C_RESET}\n" "$provider_label"
  printf "  ${C_DIM}%s${C_RESET}\n" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  # ── 解析 Quota ──
  local quota_ok="no"
  local token_pct="" reset_time="" level=""

  if (( quota_err == 0 )); then
    local success
    success=$(echo "$quota_json" | jq -r '.success // false' 2>/dev/null)
    if [[ "$success" == "true" ]]; then
      quota_ok="yes"
      level=$(echo "$quota_json" | jq -r '.data.level // empty' 2>/dev/null)

      # 取 TOKENS_LIMIT 条目（unit != 6 为 5h 窗口）
      local limit_json
      limit_json=$(echo "$quota_json" | jq '[.data.limits[]? | select(.type == "TOKENS_LIMIT")]' 2>/dev/null)
      local token_limit
      token_limit=$(echo "$limit_json" | jq '.[] | select(.unit != 6)' 2>/dev/null)
      if [[ -z "$token_limit" || "$token_limit" == "null" ]]; then
        token_limit=$(echo "$limit_json" | jq '.[0]' 2>/dev/null)
      fi

      if [[ -n "$token_limit" && "$token_limit" != "null" ]]; then
        token_pct=$(echo "$token_limit" | jq -r '.percentage // empty' 2>/dev/null)

        # 重置时间（API 返回毫秒时间戳，需转为秒）
        local reset_ts
        reset_ts=$(echo "$token_limit" | jq -r '.nextResetTime // empty' 2>/dev/null)
        if [[ -n "$reset_ts" && "$reset_ts" != "0" ]]; then
          local reset_sec
          reset_sec=$(echo "scale=0; ${reset_ts%.*} / 1000" | bc 2>/dev/null)
          if [[ -n "$reset_sec" ]]; then
            reset_time=$(date -r "$reset_sec" '+%H:%M' 2>/dev/null)
          fi
        fi
      fi
    fi
  fi

  # ── 解析 Model Usage ──
  local _glm_extract_tokens() {
    local json="$1" err="$2"
    if (( err != 0 )); then echo ""; return; fi
    local ok
    ok=$(echo "$json" | jq -r '.success // false' 2>/dev/null)
    if [[ "$ok" == "true" ]]; then
      echo "$json" | jq -r '.data.totalUsage.totalTokensUsage // empty' 2>/dev/null
    else
      echo ""
    fi
  }

  local today_tokens d7_tokens d30_tokens
  today_tokens=$(_glm_extract_tokens "$model_today" "$today_err")
  d7_tokens=$(_glm_extract_tokens "$model_7d" "$d7_err")
  d30_tokens=$(_glm_extract_tokens "$model_30d" "$d30_err")

  # ── 等级标签 ──
  if [[ -n "$level" ]]; then
    printf "  ${C_DIM}等级: %s${C_RESET}\n" "$level"
  fi

  # ── Token 余量 ──
  if [[ -n "$token_pct" ]]; then
    local rest_pct rest_pct_int
    rest_pct=$(echo "scale=1; 100 - ${token_pct}" | bc 2>/dev/null)
    rest_pct_int="${rest_pct%.*}"
    rest_pct_int="${rest_pct_int:-0}"
    local color="$C_GREEN"
    if (( rest_pct_int <= 10 )); then
      color="$C_RED"
    elif (( rest_pct_int <= 30 )); then
      color="$C_YELLOW"
    fi

    printf "  Token 余量:  ${color}${C_BOLD}%s%%${C_RESET}\n" "$rest_pct"
  else
    printf "  Token 余量:  ${C_DIM}--${C_RESET}\n"
  fi

  # ── 重置时间 ──
  if [[ -n "$reset_time" ]]; then
    printf "  重置时间:    ${C_BLUE}%s${C_RESET}\n" "$reset_time"
  fi

  # ── 今日 Token ──
  if [[ -n "$today_tokens" && "$today_tokens" != "null" ]]; then
    printf "  今日 Token:  ${C_GREEN}%s${C_RESET}\n" "$(_ccapi_format_token_count "$today_tokens")"
  fi

  # ── 近 7 天 ──
  if [[ -n "$d7_tokens" && "$d7_tokens" != "null" ]]; then
    printf "  近 7 天:     ${C_GREEN}%s${C_RESET}\n" "$(_ccapi_format_token_count "$d7_tokens")"
  fi

  # ── 近30天 ──
  if [[ -n "$d30_tokens" && "$d30_tokens" != "null" ]]; then
    printf "  近30天:      ${C_GREEN}%s${C_RESET}\n" "$(_ccapi_format_token_count "$d30_tokens")"
  fi

  # ── 底部分隔线 ──
  printf "  ${C_DIM}%s${C_RESET}\n" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  # ── 错误提示 ──
  if [[ "$quota_ok" != "yes" ]]; then
    echo ""
    if (( quota_err != 0 )); then
      printf "  ${C_RED}Quota 请求失败${C_RESET}\n"
      if [[ -n "$quota_json" ]]; then
        printf "  ${C_DIM}%s${C_RESET}\n" "$(echo "$quota_json" | head -c 200)"
      fi
    else
      printf "  ${C_RED}Quota 数据解析失败${C_RESET}\n"
    fi
  fi

  echo ""
}

# ─── Quota 文件写入（供 statusline 读取）──────────────────────
# quota 文件格式: provider,display_string
# display_string 由各 provider 自行格式化，statusline.sh 直接展示。

# Provider quota 获取注册表。
typeset -gA _CCAPI_QUOTA_FETCHERS
_CCAPI_QUOTA_FETCHERS=(
  glm       _ccapi_fetch_quota_glm
  deepseek  _ccapi_fetch_quota_deepseek
  xiaomi    _ccapi_fetch_quota_xiaomi
)

# 通用入口：按 provider 分发，写入 quota 文件。
# 返回: 0=数据有变化, 1=无变化或失败
_ccapi_fetch_and_write_quota() {
  local provider="$1"
  local quota_file="$2"

  local fetcher="${_CCAPI_QUOTA_FETCHERS[$provider]}"
  [[ -z "$fetcher" ]] && return 1

  # 调用 provider 专用函数，返回格式化的展示字符串
  local display_str
  display_str="$($fetcher 2>/dev/null)"
  [[ -z "$display_str" ]] && return 1

  local new_line="${provider},${display_str}"

  local old_line=""
  [[ -f "$quota_file" ]] && old_line=$(cat "$quota_file" 2>/dev/null)

  echo "$new_line" > "$quota_file"

  [[ "$new_line" != "$old_line" ]]
}

# ─── GLM quota 获取 ──────────────────────────────────────────
# 输出格式化字符串，如: "73%, 今日 12.5K, 7d 85.2M, 30d 320.5M, 5h@14:30"
_ccapi_fetch_quota_glm() {
  local base_url="${ANTHROPIC_BASE_URL:-}"
  local auth_token="${ANTHROPIC_AUTH_TOKEN:-}"
  [[ -z "$base_url" || -z "$auth_token" ]] && return 1

  local monitor_base="${base_url%/anthropic}"
  local quota_url="${monitor_base}/monitor/usage/quota/limit"

  local _glm_url() {
    local start="$1" end="$2"
    echo "${monitor_base}/monitor/usage/model-usage?startTime=${start// /%20}&endTime=${end// /%20}"
  }

  local end_time
  end_time="$(date '+%Y-%m-%d %H:%M:%S')"
  local today_start="${end_time%% *}"' 00:00:00'
  local d7_start="$(date -v-7d -v0H -v0M -v0S '+%Y-%m-%d %H:%M:%S')"
  local d30_start="$(date -v-30d -v0H -v0M -v0S '+%Y-%m-%d %H:%M:%S')"

  local quota_json model_today model_7d model_30d
  quota_json=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$quota_url" 2>/dev/null)

  model_today=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$(_glm_url "$today_start" "$end_time")" 2>/dev/null)

  model_7d=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$(_glm_url "$d7_start" "$end_time")" 2>/dev/null)

  model_30d=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$(_glm_url "$d30_start" "$end_time")" 2>/dev/null)

  local rest_pct="" reset_str="--"

  local success
  success=$(echo "$quota_json" | jq -r '.success // false' 2>/dev/null)
  if [[ "$success" == "true" ]]; then
    local token_limit
    token_limit=$(echo "$quota_json" | jq '
      [.data.limits[]? | select(.type == "TOKENS_LIMIT")]
      | (map(select(.unit != 6)) | first) // (.[0] // empty)
    ' 2>/dev/null)

    if [[ -n "$token_limit" && "$token_limit" != "null" ]]; then
      local pct
      pct=$(echo "$token_limit" | jq -r '.percentage // empty' 2>/dev/null)
      [[ -n "$pct" ]] && rest_pct=$(echo "scale=0; 100 - ${pct%.*}" | bc 2>/dev/null)

      local reset_ts
      reset_ts=$(echo "$token_limit" | jq -r '.nextResetTime // empty' 2>/dev/null)
      if [[ -n "$reset_ts" && "$reset_ts" != "0" ]]; then
        local reset_sec
        reset_sec=$(echo "scale=0; ${reset_ts%.*} / 1000" | bc 2>/dev/null)
        [[ -n "$reset_sec" ]] && reset_str=$(date -r "$reset_sec" '+%H:%M' 2>/dev/null)
      fi
    fi
  fi

  _glm_extract() {
    local json="$1"
    local ok
    ok=$(echo "$json" | jq -r '.success // false' 2>/dev/null)
    if [[ "$ok" == "true" ]]; then
      local raw
      raw=$(echo "$json" | jq -r '.data.totalUsage.totalTokensUsage // empty' 2>/dev/null)
      [[ -n "$raw" ]] && _ccapi_format_token_count "$raw" && return
    fi
    echo "--"
  }

  local today_str d7_str d30_str
  today_str=$(_glm_extract "$model_today")
  d7_str=$(_glm_extract "$model_7d")
  d30_str=$(_glm_extract "$model_30d")

  [[ -z "$rest_pct" ]] && return 1
  echo "${rest_pct}%, 【今日 ${today_str}, 5h@${reset_str}】, 【7d ${d7_str}, 30d ${d30_str}】"
}

# ─── DeepSeek quota 获取 ────────────────────────────────────
# 输出格式: "余额 ¥110.00"
# DeepSeek 无公开用量 API，仅展示余额。
_ccapi_fetch_quota_deepseek() {
  local base_url="${ANTHROPIC_BASE_URL:-}"
  local auth_token="${ANTHROPIC_AUTH_TOKEN:-}"
  [[ -z "$base_url" || -z "$auth_token" ]] && return 1

  # 从 ANTHROPIC_BASE_URL 推导 DeepSeek 原生 API base（去掉 /anthropic）
  local ds_base="${base_url%/anthropic}"
  local balance_url="${ds_base}/user/balance"

  local resp
  resp=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Content-Type: application/json" \
    "$balance_url" 2>/dev/null) || return 1

  local available
  available=$(echo "$resp" | jq -r '.is_available // false' 2>/dev/null)
  [[ "$available" != "true" ]] && return 1

  local balance currency
  balance=$(echo "$resp" | jq -r '.balance_infos[0].total_balance // empty' 2>/dev/null)
  currency=$(echo "$resp" | jq -r '.balance_infos[0].currency // "CNY"' 2>/dev/null)

  [[ -z "$balance" ]] && return 1

  local symbol="¥"
  [[ "$currency" == "USD" ]] && symbol="\$"

  # ── 快照逻辑：差额计算今日消费 ──
  local today
  today=$(date '+%Y-%m-%d')
  local snapshot_date="" initial_balance=""
  local snapshot_file="${HOME}/.ccapi/deepseek-balance.json"

  if [[ -f "$snapshot_file" ]]; then
    snapshot_date=$(jq -r '.snapshot_date // empty' "$snapshot_file" 2>/dev/null)
    initial_balance=$(jq -r '.initial_balance // empty' "$snapshot_file" 2>/dev/null)
  fi

  # 新的一天或首次运行 → 更新快照
  if [[ "$snapshot_date" != "$today" || -z "$initial_balance" ]]; then
    jq -n \
      --arg date "$today" \
      --arg bal "$balance" \
      --arg cur "$currency" \
      '{provider:"deepseek", snapshot_date:$date, initial_balance:$bal, currency:$cur}' \
      > "$snapshot_file" 2>/dev/null
    initial_balance="$balance"
  fi

  # 计算今日消费差额
  local spent spent_abs symbol_prefix=""
  spent=$(echo "scale=2; $initial_balance - $balance" | bc 2>/dev/null)
  spent_abs="$spent"
  if [[ "$spent" == -* ]]; then
    spent_abs="${spent#-}"
    symbol_prefix="+"
  fi

  echo "今日 ${symbol_prefix}${symbol}${spent_abs}, 余额 ${symbol}${balance}"
}

# ─── Xiaomi quota 获取 ──────────────────────────────────────
# MiMo 无公开用量/配额 API。
# 从配置文件 ~/.ccapi/xiaomi.conf 读取用户手动设置的月限额和刷新日。
# 配置格式（每行一个 key=value）：
#   monthly_limit_tokens=700000000
#   reset_day=1
# 输出格式: "月用 XXK/XXXM, MM/DD 刷新" 或提示未配置
_ccapi_fetch_quota_xiaomi() {
  local conf_file="${HOME}/.ccapi/xiaomi.conf"

  local limit_tokens reset_day
  if [[ -f "$conf_file" ]]; then
    limit_tokens=$(grep -E '^monthly_limit_tokens=' "$conf_file" 2>/dev/null | cut -d= -f2 | tr -d ' ')
    reset_day=$(grep -E '^reset_day=' "$conf_file" 2>/dev/null | cut -d= -f2 | tr -d ' ')
  fi

  local limit_str="--"
  [[ -n "$limit_tokens" ]] && limit_str="$(_ccapi_format_token_count "$limit_tokens")"

  local reset_str="--"
  if [[ -n "$reset_day" ]] && (( reset_day >= 1 && reset_day <= 28 )); then
    local now_month now_day
    now_month=$(date '+%m')
    now_day=$(date '+%d')
    if (( now_day >= reset_day )); then
      now_month=$(date -v+1m '+%m')
    fi
    reset_str="${now_month}/$(printf '%02d' "$reset_day") 刷新"
  fi

  echo "月限 ${limit_str}, ${reset_str}"
}

# ─── DeepSeek 用量查询（详细终端输出）────────────────────────
_ccapi_usage_deepseek() {
  local base_url="${ANTHROPIC_BASE_URL:-}"
  local auth_token="${ANTHROPIC_AUTH_TOKEN:-}"

  if [[ -z "$base_url" ]]; then echo "错误: ANTHROPIC_BASE_URL 未设置。"; return 1; fi
  if [[ -z "$auth_token" ]]; then echo "错误: ANTHROPIC_AUTH_TOKEN 未设置。"; return 1; fi

  local ds_base="${base_url%/anthropic}"
  local balance_url="${ds_base}/user/balance"

  local resp
  resp=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Content-Type: application/json" \
    "$balance_url" 2>&1)
  local err=$?

  local C_RESET='\033[0m' C_BOLD='\033[1m' C_DIM='\033[2m'
  local C_GREEN='\033[32m' C_RED='\033[31m' C_CYAN='\033[36m'
  if [[ -z "${TERM:-}" || "$TERM" == "dumb" ]]; then
    C_RESET='' C_BOLD='' C_DIM='' C_GREEN='' C_RED='' C_CYAN=''
  fi

  echo ""
  printf "  ${C_BOLD}${C_CYAN}DeepSeek${C_RESET} ${C_DIM}用量查询${C_RESET}\n"
  printf "  ${C_DIM}%s${C_RESET}\n" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  if (( err != 0 )); then
    printf "  ${C_RED}请求失败${C_RESET}\n"
    [[ -n "$resp" ]] && printf "  ${C_DIM}%s${C_RESET}\n" "$(echo "$resp" | head -c 200)"
    echo ""
    return 1
  fi

  local available
  available=$(echo "$resp" | jq -r '.is_available // false' 2>/dev/null)

  local balance currency granted topped_up
  balance=$(echo "$resp" | jq -r '.balance_infos[0].total_balance // empty' 2>/dev/null)
  currency=$(echo "$resp" | jq -r '.balance_infos[0].currency // "CNY"' 2>/dev/null)
  granted=$(echo "$resp" | jq -r '.balance_infos[0].granted_balance // empty' 2>/dev/null)
  topped_up=$(echo "$resp" | jq -r '.balance_infos[0].topped_up_balance // empty' 2>/dev/null)

  local symbol="¥"
  [[ "$currency" == "USD" ]] && symbol='$'

  if [[ "$available" == "true" ]]; then
    printf "  状态:        ${C_GREEN}可用${C_RESET}\n"
  else
    printf "  状态:        ${C_RED}不可用${C_RESET}\n"
  fi

  if [[ -n "$balance" ]]; then
    printf "  总余额:      ${C_BOLD}${symbol}${balance}${C_RESET}\n"
  fi
  if [[ -n "$granted" ]]; then
    printf "  ${C_DIM}赠送余额:    ${symbol}${granted}${C_RESET}\n"
  fi
  if [[ -n "$topped_up" ]]; then
    printf "  ${C_DIM}充值余额:    ${symbol}${topped_up}${C_RESET}\n"
  fi

  printf "  ${C_DIM}%s${C_RESET}\n" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo ""
}

# ─── Xiaomi 用量查询（详细终端输出）──────────────────────────
_ccapi_usage_xiaomi() {
  local conf_file="${HOME}/.ccapi/xiaomi.conf"

  local C_RESET='\033[0m' C_BOLD='\033[1m' C_DIM='\033[2m'
  local C_GREEN='\033[32m' C_YELLOW='\033[33m' C_CYAN='\033[36m'
  if [[ -z "${TERM:-}" || "$TERM" == "dumb" ]]; then
    C_RESET='' C_BOLD='' C_DIM='' C_GREEN='' C_YELLOW='' C_CYAN=''
  fi

  echo ""
  printf "  ${C_BOLD}${C_CYAN}Xiaomi${C_RESET} ${C_DIM}用量查询${C_RESET}\n"
  printf "  ${C_DIM}%s${C_RESET}\n" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  if [[ ! -f "$conf_file" ]]; then
    printf "  ${C_YELLOW}未配置${C_RESET}\n"
    printf "  ${C_DIM}请创建配置文件: %s${C_RESET}\n" "$conf_file"
    printf "  ${C_DIM}参考模板: %s${C_RESET}\n" "${conf_file}.example"
    echo ""
    return 0
  fi

  local limit_tokens reset_day
  limit_tokens=$(grep -E '^monthly_limit_tokens=' "$conf_file" 2>/dev/null | cut -d= -f2 | tr -d ' ')
  reset_day=$(grep -E '^reset_day=' "$conf_file" 2>/dev/null | cut -d= -f2 | tr -d ' ')

  if [[ -n "$limit_tokens" ]]; then
    printf "  月限额:      ${C_BOLD}%s${C_RESET} tokens\n" "$(_ccapi_format_token_count "$limit_tokens")"
  else
    printf "  月限额:      ${C_DIM}未配置${C_RESET}\n"
  fi

  if [[ -n "$reset_day" ]] && (( reset_day >= 1 && reset_day <= 28 )); then
    local now_month now_day
    now_month=$(date '+%m')
    now_day=$(date '+%d')
    if (( now_day >= reset_day )); then
      now_month=$(date -v+1m '+%m')
    fi
    printf "  刷新日期:    ${C_GREEN}%s/%02d${C_RESET}\n" "$now_month" "$reset_day"
  else
    printf "  刷新日期:    ${C_DIM}未配置${C_RESET}\n"
  fi

  printf "  ${C_DIM}注意: MiMo 无公开用量 API，限额数据来自用户配置。${C_RESET}\n"
  printf "  ${C_DIM}%s${C_RESET}\n" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
  echo ""
}
