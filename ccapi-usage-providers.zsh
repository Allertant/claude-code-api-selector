#!/usr/bin/env zsh

# ccapi-usage-providers.zsh
# 各 provider 的用量查询实现。
# 新增 provider 只需：
#   1. 实现 _ccapi_usage_xxx() 函数
#   2. 在 _CCAPI_USAGE_PROVIDERS 注册表中添加一行

# ─── Provider 注册表 ─────────────────────────────────────────
typeset -gA _CCAPI_USAGE_PROVIDERS
_CCAPI_USAGE_PROVIDERS=(
  glm    _ccapi_usage_glm
  # deepseek _ccapi_usage_deepseek
  # xiaomi   _ccapi_usage_xiaomi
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

  # 获取时间范围（昨天 00:00 至当前时刻）
  local start_time end_time
  start_time="$(date -v-1d -v0H -v0M -v0S '+%Y-%m-%d %H:%M:%S')"
  end_time="$(date '+%Y-%m-%d %H:%M:%S')"
  local encoded_start encoded_end
  encoded_start="${start_time// /%20}"
  encoded_end="${end_time// /%20}"
  local model_usage_url="${monitor_base}/monitor/usage/model-usage?startTime=${encoded_start}&endTime=${encoded_end}"

  # 并发请求
  local quota_json model_json
  local quota_err model_err

  quota_json=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$quota_url" 2>&1)
  quota_err=$?

  model_json=$(curl -s --fail-with-body \
    -H "Authorization: Bearer ${auth_token}" \
    -H "Accept-Language: en-US,en" \
    -H "Content-Type: application/json" \
    "$model_usage_url" 2>&1)
  model_err=$?

  _ccapi_format_glm_output "$quota_json" "$quota_err" "$model_json" "$model_err"
}

_ccapi_format_glm_output() {
  local quota_json="$1" quota_err="$2" model_json="$3" model_err="$4"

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
  local token_pct="" token_remaining="" token_total="" reset_time="" level=""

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
        token_remaining=$(echo "$token_limit" | jq -r '.remaining // empty' 2>/dev/null)
        token_total=$(echo "$token_limit" | jq -r '.usage // empty' 2>/dev/null)

        # 如果没有 percentage 字段，手动计算
        if [[ -z "$token_pct" ]]; then
          if [[ -n "$token_remaining" && -n "$token_total" && "$token_total" != "0" ]]; then
            token_pct=$(echo "scale=1; ($token_total - $token_remaining) / $token_total * 100" | bc 2>/dev/null)
          fi
        fi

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

  # ── 解析 Model Usage（今日 Token）──
  local today_tokens=""
  if (( model_err == 0 )); then
    local model_success
    model_success=$(echo "$model_json" | jq -r '.success // false' 2>/dev/null)
    if [[ "$model_success" == "true" ]]; then
      today_tokens=$(echo "$model_json" | jq -r '.data.totalUsage.totalTokensUsage // empty' 2>/dev/null)
    fi
  fi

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

    local detail=""
    if [[ -n "$token_remaining" && -n "$token_total" ]]; then
      detail="  ($(_ccapi_format_token_count "$token_remaining")/$(_ccapi_format_token_count "$token_total"))"
    fi

    printf "  Token 余量:  ${color}${C_BOLD}%s%%${C_RESET}${C_DIM}%s${C_RESET}\n" "$rest_pct" "$detail"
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

# ─── 未来扩展示例 ───────────────────────────────────────────

# _ccapi_usage_deepseek() {
#   local auth_token="${ANTHROPIC_AUTH_TOKEN:-}"
#   # ... 实现 deepseek 的用量查询 ...
#   # _ccapi_format_xxx_output ...
# }
