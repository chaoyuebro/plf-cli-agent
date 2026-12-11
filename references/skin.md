# 皮肤与客户端窗口

## 皮肤命令

使用正在运行的 EJClient。先检查 `version.data` 与 `status.data.status` 均提供 `skin_implemented=true`、`skin_version=1` 和 `kline_width_implemented=true`，锁定已确认的 `--root` 和 `--pid`。任一侧没有 `kline_width_implemented` 时，不要发送 `--kline-width`，提示更新对应程序。皮肤命令要求已登录且账号具有 `EJP_PLF_CLI` 权限，无需行情连接。能力不支持返回 `SKIN_UNSUPPORTED`（退出码 32）；账号权限以操作返回的 `PERMISSION_DENIED` 为准，`status` 可以在未登录时探测能力。

- `skin-list` 返回 `data.skins` 与 `data.current`。每项含 `name`、`type`（`system` 或 `custom`）、`selected` 和 `kline_width`。
- `skin-get` 返回 `data.skin` 和 `data.colors`，后者每项含 `key`、`display_name` 和 `value`。`data.skin.kline_width` 是 `wide` 或 `narrow`，没有单独的顶层字段。以返回的颜色目录为准，按精确名称和键值调用。目标或颜色对应关系有歧义时先让用户明确。
- `skin-create` 复制指定 `--base` 或当前方案，默认保存并切换；仅保存时传 `--no-apply`。可额外带 `--kline-width wide|narrow`，省略时沿用底方案的宽度。新名称须唯一、可无损转换到客户端字符集，转换后最多 64 字节。
- `skin-update` 可以只改颜色、只改 `--kline-width wide|narrow`，或两者一起改。不传 `--kline-width` 表示保持原宽度。只在用户同时要求切换时传 `--apply`。当前是系统方案且用户要求改色或改宽度时，用 `skin-create` 创建副本。
- `skin-apply`、`skin-create` 和 `skin-update` 回显 `data.target`、`data.current`、`data.changed` 和 `data.persisted`。重复切换或其他无变化请求成功返回，两个布尔字段均为 `false`。

PowerShell 传入完整的带引号配色参数，例如 `--colors 'DiSe=#19212E,ZiFuXianShi=#DCE6F0'`。CLI 先校验格式，客户端校验合法键。收到 `SKIN_UNKNOWN_COLOR_KEY` 时，整批未写入，应重新查询颜色目录并使用实际返回的键。颜色操作不消耗历史行情及指标取数额度。

| 错误码 | 处理 |
| --- | --- |
| `SKIN_TIMEOUT` | 服务端确认请求在执行前已取消。可对同一 PID 重发原请求一次。 |
| `SKIN_RESULT_UNKNOWN` | 用同一 PID 的 `skin-list`、`skin-get` 核对目标方案、指定颜色和预期选中项。核对只能说明当前状态。即使目标状态暂时未出现，也不得自动重发写请求。 |
| `SKIN_BUSY` | 待执行槽已满，本请求未入队。核实查询遇到此码时每隔 500 ms 重试，最多两次，仍无法核实时保留结果未知。 |
| `SKIN_SETTINGS_BUSY` | 系统设置窗口占用，写请求被拒绝，查询仍可执行。先关闭该窗口。模态窗口不易定位时，可按相同 PID 使用 [close-settings.ps1](../scripts/close-settings.ps1)，确认关闭后再提交。 |

### 十字光标线与客户端截图

- 十字光标用纯白点线画笔 `RGB(255,255,255)` 和 `R2_XORPEN` 绘制，显示色等于底色 XOR 白，逐通道反色。浅底上通常近黑，深底上通常呈浅灰或近白。皮肤目录没有独立的十字光标颜色键，调整底色会间接改变对比度。
- 需要检查客户端皮肤或控件外观时，使用 [capture-client.ps1](../scripts/capture-client.ps1)。脚本通过 `PrintWindow` 截取选定 PID 的客户端窗口，自动加载 `System.Drawing` 并在窗口最小化时先恢复。网页 Chart.js 图表仍使用 `verify_render.js`。截图遵守本技能的行情数据展示约束。
- [close-settings.ps1](../scripts/close-settings.ps1) 按 PID 枚举顶层和子窗口，仅对唯一匹配的「系统设置」对话框发送普通关闭消息。先运行 `-WhatIf` 核对目标。关闭前确认是否有未保存的设置；出现确认框时由用户处理。

```powershell
& $CloseSettingsScript -ClientPid $ClientPid -WhatIf
& $CloseSettingsScript -ClientPid $ClientPid
& $CaptureClientScript -ClientPid $ClientPid -Output $NewPng
```

`$CloseSettingsScript`、`$CaptureClientScript` 指向当前技能目录的对应脚本，`$NewPng` 使用全新的 PNG 路径。

### PowerShell 示例

以下命令使用 `paths.ps1` 提供的 `$Cli`、`$RootArgs`，以及已确认的 `$ClientPid`。

```powershell
$target = $RootArgs + @('--pid', [string]$ClientPid)
& $Cli version
& $Cli status @target
& $Cli skin-list @target
& $Cli skin-get @target
& $Cli skin-apply @target --name '典雅深灰'
& $Cli skin-create @target --base '典雅深灰' --name '我的深灰' --colors 'DiSe=#19212E,ZiFuXianShi=#DCE6F0'
& $Cli skin-update @target --name '我的深灰' --colors 'DiSe=#151B26'
& $Cli skin-update @target --name '我的深灰' --kline-width narrow
```

`wide` 是原来的 K 线，`narrow` 是窄。没有保存过该选项时默认为 `narrow`。执行写命令前以当前客户端返回的方案名和颜色键为准。只想保存新方案时，在 `skin-create` 命令末尾加 `--no-apply`。客户端或 CLI 未声明皮肤能力时，提示更新对应程序，停止皮肤操作。设置已打开时，关闭设置窗口后才能执行写命令。旧客户端不能读取版本 2 的 `config\skin_task.dat`，降级会静默丢失颜色。回滚时用同目录的 `skin_task.dat.v1` 换回 `skin_task.dat`。该备份只在第一次写成版本 2 之前生成，之后不会被覆盖。
