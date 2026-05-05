#!/usr/bin/env zsh

set -euo pipefail

# 当前安装脚本所在目录，用于动态定位被加载的主脚本绝对路径。
SCRIPT_DIR="${0:A:h}"
TARGET_SCRIPT="${SCRIPT_DIR}/claude-api-switch.zsh"
ZSHRC_PATH="${HOME}/.zshrc"
MARKER_COMMENT="# Claude Code API switcher"
SOURCE_LINE="source ${TARGET_SCRIPT}"
SCRIPT_BASENAME="${TARGET_SCRIPT:t}"

usage() {
  cat <<EOF
用法:
  ${0:t}
  ${0:t} -h
  ${0:t} --help

说明:
  - 检查 ${ZSHRC_PATH} 是否已经加载 ${TARGET_SCRIPT}
  - 如果没有，则在文件末尾追加:
      1. 一个空行
      2. ${MARKER_COMMENT}
      3. ${SOURCE_LINE}

注意:
  - 这个脚本会修改 ${ZSHRC_PATH}
  - 安装成功后，请执行: source ${ZSHRC_PATH}
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

if [[ $# -gt 0 ]]; then
  echo "未知参数: ${1}"
  echo
  usage
  exit 1
fi

if [[ ! -f "${TARGET_SCRIPT}" ]]; then
  echo "目标脚本不存在: ${TARGET_SCRIPT}"
  exit 1
fi

echo "准备检查并更新: ${ZSHRC_PATH}"
echo "目标加载脚本: ${TARGET_SCRIPT}"

if [[ ! -f "${ZSHRC_PATH}" ]]; then
  echo "${ZSHRC_PATH} 不存在，将自动创建。"
  touch "${ZSHRC_PATH}"
fi

if grep -Fqx "${SOURCE_LINE}" "${ZSHRC_PATH}"; then
  echo "检测到完全相同的 source 语句已经存在。"
  echo "未做任何修改。"
  exit 0
fi

if grep -Fqx "${MARKER_COMMENT}" "${ZSHRC_PATH}"; then
  echo "检测到相同注释标记已存在，但没有找到完全一致的 source 语句。"
  echo "为避免重复或不一致的配置块，未做任何修改。"
  echo "请手动检查 ${ZSHRC_PATH}。"
  exit 0
fi

# 更宽松的兜底判断：只要 .zshrc 中已经出现脚本名，就先停止，避免重复注入。
if grep -Fq "${SCRIPT_BASENAME}" "${ZSHRC_PATH}"; then
  echo "检测到 ${ZSHRC_PATH} 中已经引用过脚本名 ${SCRIPT_BASENAME}。"
  echo "它可能已经通过其他写法被加载。"
  echo "为避免重复注入，未做任何修改。"
  echo "请手动检查 ${ZSHRC_PATH}。"
  exit 0
fi

echo "未发现已有加载配置，准备追加加载块。"

{
  printf '\n'
  printf '%s\n' "${MARKER_COMMENT}"
  printf '%s\n' "${SOURCE_LINE}"
} >> "${ZSHRC_PATH}"

echo "已更新 ${ZSHRC_PATH}"
echo "已添加: ${SOURCE_LINE}"
echo "下一步:"
echo "  1. 执行 'source ${ZSHRC_PATH}'，或重新打开一个终端。"
echo "  2. 输入 'ccapi' 进入交互式配置选择。"
echo "  3. 输入 'ccapi help' 查看完整用法。"
