# 当前账户持仓

## 当前账户持仓

`positions` 一次读取客户端当前选中交易账户的 F5 持仓明细快照，返回 `plf-trade-positions/1`。
只读客户端已有快照，不向柜台发起刷新、不切换账户，也不依赖持仓窗口是否打开；`snapshot_at` 表示客户端读取时间。
仅支持普通实盘和模拟账户；组合持仓页、持仓合计行、历史持仓和复盘训练账户均在范围之外。
服务端 `status` 与 CLI `version` 均须具备 `trade_positions_implemented=true`、`trade_positions_version=1`；旧客户端缺失时返回 `TRADE_POSITIONS_UNSUPPORTED`。

默认执行 `plf-cli positions`，捕获标准输出并先检查外层 `success` 和退出码，再读取 `data.account`、`data.positions`。用户要求保存时执行 `plf-cli positions --out <新的.json路径>`，文件与标准输出均为完整的 `plf-cli/1` 响应，已有文件保留。多实例时沿用已确认的 `--pid`，本命令读取该客户端当前选中的账户；更换账户由用户在客户端完成。持仓查询不消耗历史行情与指标取数额度。


标准输出与 `--out` 文件均为 UTF-8。PowerShell 捕获原生命令输出前显式设置 `[Console]::OutputEncoding`，完成捕获后恢复；先完成解码再解析 JSON。保存文件时用 `Get-Content -Raw -Encoding UTF8` 读取。默认调用片段如下。

```powershell
$PositionsArguments = @('positions') + $RootArgs + @('--pid', [string]$ClientPid)
$PositionsPreviousEncoding = [Console]::OutputEncoding
try {
  [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
  $PositionsRaw = & $Cli @PositionsArguments
} finally {
  [Console]::OutputEncoding = $PositionsPreviousEncoding
}
$PositionsJson = $PositionsRaw -join [Environment]::NewLine
if ([string]::IsNullOrWhiteSpace($PositionsJson)) {
  throw 'positions returned no JSON on stdout.'
}
$PositionsResult = ConvertFrom-Json -InputObject $PositionsJson -ErrorAction Stop
```

按 `$PositionsResult.success`、`exit_code` 和结构化错误判断成功与否。JSON 解析成功并不能证明中文解码正确，UTF-8 字节按 GBK 读取后仍可能形成合法 JSON。已解码成乱码时应修正捕获方式后重新读取。Python 调用时设置 `subprocess.run(..., capture_output=True, text=True, encoding="utf-8")`，或对捕获的字节执行 `.decode("utf-8")` 再解析。

- `data.account`：`account_no`、`broker_id`（字符串，保留前导零）、`is_simulated`（布尔）。
- `data.snapshot_at`：本次读取快照的时间，ISO 8601 带时区。
- `data.positions[]`：按客户端 F5 持仓行输出，同一持仓行的多头、空头方向各成一条记录。
  - `contract_key`（完整 `ci.key`）、`contract_name`（合约名，UTF-8）、`side`（`long`/`short`）、`hedge_flag`（该 F5 持仓行的投保标志字符）。同合约同方向的投机仓与套保仓可能已被交易接口合并为一行、仅保留一个 `hedge_flag`，因此不承诺按投保标志拆分成独立行，`hedge_flag` 以 F5 持仓行原值为准。
  - `quantity`、`today_quantity`、`yesterday_quantity`：均为 JSON 整数；`yesterday_quantity = 该方向总仓 − 今仓`，故 `今仓 + 昨仓 = 总仓`。底层数量是 32 位 `int`，零值为数值 `0`，脚本直接按整数处理。
  - `open_cost_price`（开仓成本价）、`position_cost_price`（持仓成本价）、`floating_pnl`（浮动盈亏）、`position_pnl`（持仓盈亏）、`margin`（保证金）：均为 JSON 数值，保留界面显示位数之外的精度。
- `data.count`：本次方向记录条数。

成本、盈亏和保证金按 `double` 原值输出为 JSON 数值，沿用 JsonCpp 的 16 位有效数字写出。历史 K 线 64 位整数字段的十进制字符串规则只适用于对应历史数据字段；本命令的数量和金额直接按 JSON 数值解析。


成功读取且没有符合 F5 口径的记录时，返回 `success=true`、账户信息和 `positions=[]`。读取前使用原有 `IsLogining()` 预检；手动刷新进行中返回可重试的 `TRADE_POSITIONS_REFRESHING`。通过预检后仅调用一次 `GetPosition()`。直连自动查询回填期间仍以该次读取为准，结果可能瞬时为空或不完整；`[]` 不能单独作为已平仓的依据，必要时重新读取。
失败时 `success=false` 且退出码非零，按 `error.code` 判断原因，不把失败解释为空仓：

- `TRADE_POSITIONS_MODE_UNSUPPORTED`：当前为复盘训练账户，本期不支持。
- `TRADE_ACCOUNT_INVALID`：未选中有效交易账户。
- `TRADE_NOT_LOGGED_IN`：账户未登录或已断线。
- `TRADE_ACCOUNT_CHANGED`：读取过程中账户切换或断线，可重试一次。
- `TRADE_POSITIONS_REFRESHING`：原有 `IsLogining()` 状态为真，本次未读取持仓，可稍后重试。响应中的 `retryable=true`；需要重试时沿用同一客户端，持续刷新则提示用户稍后查询，避免紧密循环。
- `TRADE_API_UNAVAILABLE`：交易接口不可用。
- `PERMISSION_DENIED`：当前账号无 plf-cli 权限，按账号权限拒绝规则停止业务调用。
