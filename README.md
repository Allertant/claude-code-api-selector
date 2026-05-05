# Claude Code API Switcher

这个项目用于给当前 shell 提供一个 `ccapi` 命令，方便在多个 Claude Code API 配置之间切换。

脚本不会读取或展示你的 secrets 内容，只会按文件路径加载对应配置。

## 当前配置映射

- `glm` -> `~/.zsh_secrets`
- `deepseek` -> `~/.zsh_secrets_claude_deepseek`
- `xiaomi` -> `~/.zsh_secrets_claude_xiaomi`

## 文件说明

- [claude-api-switch.zsh](/Users/shiyixi/Documents/my-coding/claude-code-api-selector/claude-api-switch.zsh)
  定义 `ccapi` 函数，供 `~/.zshrc` 加载
- [install-ccapi-to-zshrc.zsh](/Users/shiyixi/Documents/my-coding/claude-code-api-selector/install-ccapi-to-zshrc.zsh)
  自动把 `source /绝对路径/claude-api-switch.zsh` 追加到 `~/.zshrc`

## 安装方式

推荐直接运行安装脚本：

```zsh
zsh ./install-ccapi-to-zshrc.zsh
```

它会检查 `~/.zshrc` 里是否已经存在相同加载配置。

如果不存在，会自动追加：

```zsh
# Claude Code API switcher
source /实际绝对路径/claude-api-switch.zsh
```

安装完成后执行：

```zsh
source ~/.zshrc
```

或者直接重新打开一个终端。

## 使用方式

加载完成后，可以直接在当前 shell 中使用：

```zsh
ccapi
```

这会弹出交互式菜单，让你选择配置。

也支持直接指定配置：

```zsh
ccapi glm
ccapi deepseek
ccapi xiaomi
```

还支持以下辅助命令：

```zsh
ccapi list
ccapi current
ccapi help
```

## 设计说明

这里采用的是“在 `~/.zshrc` 中加载函数脚本”的方式，而不是每次手动执行：

```zsh
source ./claude-api-switch.zsh
```

原因是：

- 普通脚本进程不能修改你当前终端的环境变量
- shell 函数是在当前 shell 内执行的，所以可以直接切换当前终端配置
- 这样日常使用时只需要输入 `ccapi`

## 当前行为

- 切换只影响当前 shell
- 不会创建软链
- 不会改下一个终端的默认配置
- 不会覆盖原始 secrets 文件

## 一个现实限制

脚本切换前会先 `unset` 一组已知的 Claude Code 相关变量，以减少旧值残留。

但如果你的 secrets 文件里还包含其他各自独有的环境变量，而这些变量不在脚本的 `unset` 列表中，那么它们仍然可能残留在当前 shell 中。
