# 分屏工作区加载

## 命令

```text
plf-cli workspace-load --layout <layout.json> [--request <operation_id>]
plf-cli workspace-load-status --request <operation_id>
```

- 先确认 CLI `version.data` 和目标客户端 `status.data.status` 都有 `workspace_load_implemented=true`、`workspace_load_version=1`。沿用同一 `--root` 和 `--pid`。`version` 里这两个字段在 `data` 下；`status` 里客户端字段在 `data.status` 下，`data.selected_pid` 仍在外层。
- `--layout` 是 UTF-8 JSON，包含 `rows`、`cols` 和 `panes`。窗格坐标从 1 开始，不能重复，不能超出行列，至少 1 格，并且 `rows * cols` 不超过 18。4 行 6 列是 24 格，会在连接客户端前被拒绝。
- 每个窗格有一个 `contract` 和一个已注册公式 `formula`。`period` 可省略；写出的周期使用 `1m`、`3m`、5 的倍数直到 `1440m`、`1h` 到 `24h`、`1d`、`1w`、`1mo`。`1h` 会规范成 `60m`。
- 布局文件不存在、不是 JSON、不是 UTF-8，或行列坐标不合法，退出码 10，错误码 `INVALID_LAYOUT`。显式周期不合法是退出码 10、`INVALID_PERIOD`。这两种错误发生在预留 `--out` 之前，不会改已有输出文件，也不会留下 0 字节文件。
- `--request` 在提交时可省略，省略时 CLI 生成操作 ID。查询命令必须带 `--request`，否则退出码 10、`INVALID_ARGUMENT`，并且不会连接客户端。
- 每次需要落盘时使用新的 `--out <文件.json>`。提交会先独占创建该文件。文件已存在则退出码 10、`INVALID_OUTPUT`，原文件保持不变。查询不预留文件；把提交刚写好的同一个路径再传给查询，会得到退出码 70、`OUTPUT_WRITE_FAILED`。查询请换新路径，或不用 `--out` 直接读标准输出。

## 结果

- 提交后前台最多等约 5 秒。仍是 `queued` 或 `executing` 时，退出码 34、`WORKSPACE_LOAD_PENDING`，`retryable=true`。输出里有 `operation_id`、`selected_pid` 和 `state`。之后用原 PID 和原操作 ID 查询。
- 查询看到 `queued` 或 `executing` 时退出码是 0，不代表每格都已挂上。`completed` 也是 0，并且每个已配置窗格都是 `succeeded`。`partial_failed` 是 35。没有任何窗格成功时，包括全部因周期不被 CLI 识别而失败，结果是 `failed`，退出码 32。
- 同一客户端、同一操作 ID、同一份规范化参数会返回原来的回执，不会再开一页。参数不同是 `WORKSPACE_LOAD_ID_CONFLICT`，退出码 32，`retryable=false`。未知操作 ID 是 `WORKSPACE_LOAD_REQUEST_NOT_FOUND`，同样不可重试。
- 共享 UI 写队列已满时不保存回执。响应 `data.state` 是 `busy`，错误码 `WORKSPACE_LOAD_BUSY`，退出码 32，`retryable=true`。
- 新 CLI 连上没有这两个能力字段的旧客户端时，退出码 32、`WORKSPACE_LOAD_UNSUPPORTED`，不发送工作区 IPC，标签页数量不变。
- 服务端从受理时起算期限：30 秒加 1.5 秒乘以（已配置格数减 1）。18 格是 55.5 秒。未配置的空格不计入。最小化不会暂停这个期限，恢复窗口也不会让同一次操作继续完成；期限到达时还没刷新的格子记为 `interrupted`。
- 回执缺少约定字段，或字段类型不对，退出码 70、`INVALID_IPC_RESPONSE`。布局绑定失败时错误码是 `WORKSPACE_LAYOUT_BIND_FAILED`，并带有 `expected_panes`、`actual_panes` 和 `attempts`。

```powershell
& $PlfCli @('workspace-load', '--root', $Root, '--pid', $ClientPid, '--layout', '.\layout.json', '--request', 'compare-001', '--out', '.\submit.json')
& $PlfCli @('workspace-load-status', '--root', $Root, '--pid', $ClientPid, '--request', 'compare-001', '--out', '.\status-001.json')
```
