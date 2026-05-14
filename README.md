# Claude Code API Switcher

给当前 shell 提供 `ccapi` 命令，在多个 Claude Code API 配置之间切换，并自动在 Claude Code 底部状态栏展示各 provider 的剩余用量。

脚本不会读取或展示你的 secrets 内容，只会按文件路径加载对应配置。

## 当前配置映射

| Profile | Secrets 文件 | 用量 API |
|---------|-------------|---------|
| `glm` | `~/.zsh_secrets` | GLM monitor API（quota/limit + model-usage） |
| `deepseek` | `~/.zsh_secrets_claude_deepseek` | DeepSeek /user/balance |
| `xiaomi` | `~/.zsh_secrets_claude_xiaomi` | 无公开 API，读用户配置文件 |

## 文件说明

### 项目目录

| 文件 | 用途 |
|------|------|
| `claude-api-switch.zsh` | 主脚本。定义 `ccapi` 函数、轮询控制、切换逻辑，供 `~/.zshrc` 加载 |
| `ccapi-usage-providers.zsh` | 各 provider 的用量查询实现和 quota 文件写入逻辑 |
| `install-ccapi-to-zshrc.zsh` | 安装脚本。把 `source` 语句追加到 `~/.zshrc` |

### 运行时目录 `~/.ccapi/`

| 文件 | 用途 | 生命周期 |
|------|------|---------|
| `quota-{tty}.txt` | statusline 读取的用量数据。由轮询进程写入 | 关终端时自动删除 |
| `deepseek-balance.json` | DeepSeek 余额快照，用于计算今日消费差额 | 持久保存，每日自动更新 |
| `xiaomi.conf` | Xiaomi 月限额和刷新日配置（用户手动创建） | 持久保存 |
| `xiaomi.conf.example` | Xiaomi 配置模板 | 持久保存 |

### 外部文件

| 文件 | 用途 |
|------|------|
| `~/.claude/statusline.sh` | Claude Code 状态栏脚本。读取 quota 文件并展示 |

## 安装方式

```zsh
zsh ./install-ccapi-to-zshrc.zsh
source ~/.zshrc
```

安装脚本会检查 `~/.zshrc` 是否已存在相同配置，避免重复注入。

## 使用方式

```zsh
ccapi              # 交互式菜单选择配置
ccapi glm          # 直接切换到指定配置
ccapi usage        # 查询当前 provider 的剩余容量（终端详细输出）
ccapi list         # 列出所有配置
ccapi current      # 显示当前激活的配置
ccapi help         # 帮助
```

## 用量监控机制

### 整体数据流

```
ccapi glm
  → source secrets（加载环境变量）
  → 写入 quota-{tty}.txt: "glm,--"
  → 启动后台轮询进程
      → 每 30s 调用 GLM API
      → 写入 quota-{tty}.txt: "glm, 95%, 【今日 0, 5h@18:50】, 【7d 119.9M, 30d 1099.6M】"
      → 数据无变化则逐步拉长间隔（30s → 1min → 5min）

  → 用户启动 claude
      → Claude Code 定期执行 statusline.sh
      → statusline.sh 读取 $CCAPI_QUOTA_FILE
      → 底部状态栏显示: "glm: 95%, 【今日 0, 5h@18:50】, 【7d 119.9M, 30d 1099.6M】"
```

### 三个 Provider 的展示效果

| Provider | statusline 展示 | 数据来源 |
|----------|---------------|---------|
| GLM | `glm: 95%, 【今日 0, 5h@18:50】, 【7d 119.9M, 30d 1099.6M】` | API 实时查询 |
| DeepSeek | `deepseek: 今日 -¥1.23, 余额 ¥108.77` | API 余额 + 快照差额 |
| Xiaomi | `xiaomi: 月限 700.0M, 06/01 刷新` | 用户配置文件 |

百分比颜色：<=30% 黄色，<=10% 红色，其余绿色。

### 各 Provider 详细说明

#### GLM

调用四个端点：
- `GET {base}/monitor/usage/quota/limit` — 配额余量（5h 窗口）
- `GET {base}/monitor/usage/model-usage?startTime=...&endTime=...` — 今日 token 用量
- `GET {base}/monitor/usage/model-usage?startTime=...&endTime=...` — 近 7 天 token 用量
- `GET {base}/monitor/usage/model-usage?startTime=...&endTime=...` — 近 30 天 token 用量

base URL 从 `ANTHROPIC_BASE_URL` 去掉 `/anthropic` 后缀推导。

#### DeepSeek

- `GET {base}/user/balance` — 账户余额（base URL 同样去掉 `/anthropic`）
- 今日消费通过**余额差额法**计算：`今日消费 = 当天首次余额 - 当前余额`
- 首次余额快照保存在 `~/.ccapi/deepseek-balance.json`，每天自动更新

DeepSeek 无公开的用量/账单 API，无法直接获取今日消费金额。

#### Xiaomi

MiMo 无公开的用量/配额 API。数据来自用户配置文件 `~/.ccapi/xiaomi.conf`：

```
monthly_limit_tokens=700000000
reset_day=1
```

- `monthly_limit_tokens`：月度 token 限额（从 MiMo 控制台 Subscription Management 获取）
- `reset_day`：每月刷新日（从控制台确认）

配置了就展示内容，没配的字段显示 `--`。Xiaomi 不启动轮询（无 API 可调用），切换时写入一次 quota 文件。

### 多终端隔离

每个终端的 quota 文件按 TTY 设备号隔离：

```
终端1 (ttys001): ccapi glm      → quota-ttys001.txt
终端2 (ttys002): ccapi deepseek → quota-ttys002.txt
```

通过 `CCAPI_QUOTA_FILE` 环境变量传递给 Claude Code 的 statusline 子进程，确保每个 Claude Code 实例读取自己终端的数据。

### 生命周期管理

| 事件 | 行为 |
|------|------|
| `ccapi <profile>` | 停止旧轮询 → 清空旧 quota 数据 → source 新 secrets → 启动新轮询 |
| 关闭终端 | EXIT trap → kill 轮询进程 → 删除 quota 文件 |
| shell 异常崩溃 | 轮询进程成为孤儿，下次 curl 失败后自然退出 |

### 轮询间隔（自适应）

数据无变化时逐步拉长间隔，有变化时立刻回到 30s：

| 连续无变化次数 | 间隔 | 约对应空闲时间 |
|-------------|------|-------------|
| 0-19 | 30s | < 10min |
| 20-59 | 1min | 10-30min |
| 60+ | 5min | > 30min |

检测到数据变化时 `no_change_count` 重置为 0，下次循环立即以 30s 间隔轮询。

## 扩展新 Provider

1. 在 `ccapi-usage-providers.zsh` 中实现两个函数：
   - `_ccapi_usage_xxx()` — 详细终端输出（`ccapi usage` 调用）
   - `_ccapi_fetch_quota_xxx()` — 返回格式化字符串（轮询调用）
2. 注册到两个表：
   - `_CCAPI_USAGE_PROVIDERS` — 详细输出函数
   - `_CCAPI_QUOTA_FETCHERS` — quota 获取函数
3. 如果无公开 API，在 `_CCAPI_SKIP_POLLER` 中添加，跳过轮询

## 设计说明

- shell 函数在当前 shell 内执行，可以直接切换环境变量
- 普通脚本进程无法修改父 shell 的环境变量
- 切换只影响当前 shell，不会改下一个终端的默认配置
- 不会覆盖原始 secrets 文件

## 一个现实限制

脚本切换前会先 `unset` 一组已知的 Claude Code 相关变量，以减少旧值残留。

但如果你的 secrets 文件里还包含其他各自独有的环境变量，而这些变量不在脚本的 `unset` 列表中，那么它们仍然可能残留在当前 shell 中。

## FAQ

### Q: `ccapi usage` 提示"配置 'xxx' 暂不支持用量查询"

说明当前激活的 provider 还没有在 `_CCAPI_USAGE_PROVIDERS` 注册表中注册。检查 `ccapi-usage-providers.zsh` 中的注册表。

### Q: 切换到 Xiaomi 后 statusline 显示 `xiaomi: 月限 --, --`

正常行为。Xiaomi 没有公开 API，需要手动创建 `~/.ccapi/xiaomi.conf` 配置月限额和刷新日。参考 `xiaomi.conf.example`。

### Q: DeepSeek 的"今日消费"准确吗

它是通过余额差额估算的：`今日消费 = 当天首次余额 - 当前余额`。如果中途充值，差额会变成负数（显示 `+¥X`）。不涉及实际 API 调用计费，仅供参考。

### Q: 多个终端用不同 provider 会互相干扰吗

不会。每个终端的 quota 文件按 TTY 设备号隔离（`quota-ttys001.txt`、`quota-ttys002.txt`），通过环境变量 `CCAPI_QUOTA_FILE` 传递给各自的 Claude Code 实例。

### Q: 关闭终端后轮询进程会泄漏吗

不会。shell 退出时 EXIT trap 自动 kill 轮询进程并删除 quota 文件。即使 shell 异常崩溃，轮询进程也会在下次 curl 失败后自然退出。

### Q: 为什么 Xiaomi 不轮询

没有公开的 API 可以调用，轮询只会重复读取同一个配置文件，没有意义。切换到 Xiaomi 时只写入一次 quota 文件。

### Q: statusline.sh 是怎么找到 quota 文件的

优先读环境变量 `CCAPI_QUOTA_FILE`（由 ccapi 在激活时 export），fallback 到按当前 TTY 推导文件名。正常情况下环境变量一定存在。

### Q: 依赖什么工具

- `curl` — API 请求
- `jq` — JSON 解析
- `bc` — 浮点计算

macOS 自带 `curl` 和 `bc`，`jq` 需要单独安装：`brew install jq`。

### Q: 轮询会消耗很多资源吗

不会。每次轮询只是两个轻量 HTTP 请求（curl + jq），间隔最短 0s（首次）、默认 30s，空闲后自动拉长到 5 分钟。

### Q: 如何查看 Xiaomi 的配置模板

```zsh
cat ~/.ccapi/xiaomi.conf.example
```

复制为 `~/.ccapi/xiaomi.conf` 并填入实际值即可。
