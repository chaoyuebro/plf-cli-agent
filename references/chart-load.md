# 图表加载

## 图表加载命令

```text
plf-cli chart-load --formula <注册内部名> --contract <合约标识> [--period <周期>]
plf-cli chart-load-status --request <operation_id>
```

- 确认 CLI 的 `version.data` 和目标客户端的 `status.data.status` 均报告 `chart_load_implemented=true`、`chart_load_version=1`。加载与查询沿用同一 `--root`、`--pid` 和各自全新的 `--out <文件.json>`。使用 UTF-8 读取 JSON，按既有规则清理临时输出。
- `compile --chart main|sub` 在编译注册时声明公式属于主图或副图。`chart-load --contract ... [--period ...]` 把已注册公式挂到指定合约图，主副图落点按注册信息和客户端规则确定。副图原有指标可能被替换，只有主图时会新增副图。
- `--period` 接受 `1m`、`3m`、`5m` 至 `1440m` 的 5 分钟整数倍、`1h` 至 `24h` 的整数小时，以及 `1d`、`1w`、`1mo`。`1h` 与 `60m` 等价。省略周期时优先用活动匹配图，其次用唯一匹配图。无匹配时新建标签页并沿用新图默认周期。
- `chart-load-status` 退出码 `0` 表示查询成功。只有 `data.state=completed` 才表示挂载完成，此时结果包含 `formula`、`contract`、`period`、`created_tab` 和 `already_loaded`。脚本收到 `queued` 或 `executing` 时须继续查询原操作。新页的控件或布局未就绪时，服务端在 30 秒操作期限内继续检查原标签页，重试间隔至少 100 ms。

| 错误码 | 处理方式 |
|---|---|
| `CHART_LOAD_PENDING` | 退出码 34，约 5 秒内还未到终态。用原 PID 和 `data.operation_id` 续查。 |
| `CHART_LOAD_RESULT_UNKNOWN` | 受理结果未知。先在同一 PID 查询原操作 ID。 |
| `CHART_LOAD_BUSY` | 本次未入队，`retryable=true`。稍后可重新提交，并使用新的输出路径。 |
| `CHART_LOAD_ID_CONFLICT` | 同一操作 ID 对应不同参数。查原 ID 取得原操作状态。 |
| `CHART_LOAD_REQUEST_NOT_FOUND` | 当前 PID 没有该操作记录，可能未受理或终态回执已清理。报告实际查询结果，避免自动重复提交。 |
| `CHART_NOT_READY` | 操作期限已到。检查窗口布局和 `data.created_tab`，由当前请求的实际结果决定后续操作。 |
| `CHART_TARGET_NOT_READY` | 目标控件、合约或周期校验失败。核对当前窗格状态。 |
| `FORMULA_NAME_AMBIGUOUS` | 注册表中有仅大小写不同的公式名。检查 `data.candidate_formulas`，先解决注册名冲突。 |
| `CHART_TARGET_AMBIGUOUS` | 从 `data.candidate_periods` 选择目标周期，再带 `--period` 重新调用。该周期仍对应多个窗格时，先选中目标窗格。 |
| `CHART_TAB_SWITCH_BLOCKED` | 当前工作区禁止切页，例如正在交易。待允许切页后再调用。 |

例如，候选周期为 `5m` 和 `1d`，目标是 5 分钟图时，重试时添加 `'--period', '5m'`。状态查询应把带花括号的操作 ID 作为一个带引号的字符串或参数数组元素传入。

```powershell
$OperationId = '{00000000-0000-0000-0000-000000000000}' # 用实际回执中的 ID 替换
& $PlfCli @('chart-load-status', '--root', $Root, '--pid', $ClientPid, '--request', $OperationId, '--out', $NewStatusJson)
```
