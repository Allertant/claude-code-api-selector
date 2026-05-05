# Claude Code API Switcher

这个脚本不会读取或展示你的 secrets 内容，只会让你在当前 shell 里选择并激活其中一个配置文件。

## 已知配置

- `official` -> `~/.zsh_secrets`
- `deepseek` -> `~/.zsh_secrets_claude_deepseek`
- `xiaomi` -> `~/.zsh_secrets_claude_xiaomi`

## 用法

进入仓库目录后执行：

```zsh
source ./claude-api-switch.zsh
```

然后会出现交互式选项框，你选中一个配置后，脚本会把对应文件 `source` 到当前 shell。

## 设计约束

这个需求只能通过 `source` 实现。

原因是：

- `./script.sh` 只会在子进程里运行，没法修改你当前终端的环境变量
- `source ./script.sh` 才能把选中的配置加载到当前 shell

所以这个脚本明确只支持：

```zsh
source ./claude-api-switch.zsh
```

不支持：

```zsh
./claude-api-switch.zsh
```

## 说明

脚本只影响当前 shell，不会写软链，不会改下一个终端，不会覆盖原始 secrets 文件。

另外有一个现实限制：

- 如果不同 secrets 文件里除了 Claude Code 相关变量之外，还定义了各自独有的其他环境变量，那么切换时这些“旧变量”不会自动清空
- 如果 3 个文件里导出的变量集合基本一致，那么重新 `source` 新文件就足够了
