# 策略回测与顺序调参

## 单组参数回测调用

`--contract` 使用 QuoteDataCenter 的原生三段式 key：`交易所 品种 合约号`。分隔符是单个
ASCII 空格，整个 key 必须作为参数数组中的一个元素，例如：

```powershell
'--contract', 'ZCE AP IDX'
'--contract', 'ZCE AP MI'
'--contract', 'DCE LG 2611'
```

第三段含义固定如下：用户指定“主连”时使用 `MI`；用户指定“指数”时使用 `IDX`；
指定具体月份时使用 QDC 合约号。比如“苹果主连”是 `ZCE AP MI`，“苹果指数”是
`ZCE AP IDX`。

不支持 `ZCE|AP|IDX`、`ZCE.AP.IDX`、`ZCE_AP_IDX`、`APIDX` 等自行拼接形式。
中文名称先通过
`scripts/contract-catalog.ps1 -Action Resolve -Query <名称> -OutFile <全新临时 JSON>` 解析。
该脚本每天首次使用 `instrument-list` 刷新品种/股票最小目录；期货指数和主连可自动生成标准
三段 key。郑商所月份可输入三位或四位，四位删除首位；其他交易所使用四位年月。
用户没给月份时不得猜测或批量盲试。
`status.logged_in` 当前可能固定为 `null`，不能把它当作未登录或合约表为空的证据。

`run` 每次代表一次完整回测。`--params` 的逗号分隔字段属于**同一组参数**，例如：

```powershell
$RunArguments = @(
  'run',
  '--source', $Source,
  '--name', $Name,
  '--display-name', $DisplayName,
  '--source-encoding', 'utf8',
  '--editor', 'ejia',
  '--replace-existing',
  '--contract', $Contract,
  '--period', $Period,
  '--start', $StartTradeDate,
  '--end', $EndTradeDate,
  '--params', 'M=10,N=20,StopPoint=30',
  '--timeout', '600',
  '--pid', [string]$ClientPid
) + $RootArgs + @('--out', $Output)
& $Cli @RunArguments
```

### 实际 K 线取数

`--start` / `--end` 使用 `yyyymmdd`。保持用户给出的合约、周期和日期范围，按实际返回且位于
指定范围内的 K 线回测。新客户端返回 `data_range_policy=actual_bars`；CLI 取数规划与结果判定
不读取交易日历，也不返回 `calendar_diagnostics` 或日历辅助提示。

- 日线直接使用实际日线；分钟/小时沿用 QDC 的基础分钟取数和周期合成规则，小时规范化为分钟。
- 窗口按自然日期、时段密度和根数上限划分，直接请求窗口截止日期，不要求下一交易日锚点。
- 不要求区间起止当天或日历所列日期有 K 线。空窗口可以继续；整个范围无 K 线时返回 `NO_HISTORY_DATA`。
- 下载失败、超时、取消、回调元数据错误和无效/乱序 K 线仍失败。分钟/小时因根数限制未取到左侧时，
  保留有界扩容及拆窗；`DATA_RANGE_INCOMPLETE` 不再表示逐日交易日历校验失败。
- `calendar_source` / `calendar_range_policy` / `calendar_boundary_policy` 是周/月自然周期合成信息，
  不表示交易日历检查，也不能用来要求用户补齐休市日 K 线。

请求截止日为今天时，`mutable_right_edge=true` 表示当前尾部可能变化，该任务不写入或复用
进程内不可变行情快照。这个字段不证明已经取到数据，仍需依据终态和真实报告判断成功。
不得因为尾部仍在变化、周末或节假日而自动回退用户给出的日期。

取数失败的解释必须有证据：纯取数命令不涉及公式，但仍走同一取数通道，不能单凭区间失败推断
真实日线断档。`bar_count=0` 是最终输入数量，失败时数据可能已清理；最后一次回调的首尾时间
也只描述该次回调，不能据此宣称整个范围一根未取到或某日期之后全无数据。

旧客户端若仍返回 `TRADE_CALENDAR_NOT_READY` 或因日历校验返回 `DATA_RANGE_INCOMPLETE`，
如实报告该客户端的取数/日历故障，不宣称新逻辑已在旧版本生效。没有实际数据内容证据时，
不得认定本地历史没下载全或断档；不要把重新下载、缩区间或换合约当作已经证实的修复。
变更区间/合约仍需用户明确授权；输入和外部状态未变化时不重复提交同一回测。

上述命令只运行 `(M=10,N=20,StopPoint=30)` 这一组，不得把各字段拆成取值列表，不得生成
笛卡尔积。下一组参数只能在读取本轮 `data.response.data.backtest.report` 后由 Agent 给出，再单独调用一次 `run`。

`--params` 中的每个名称都必须已经存在于当前公式 `Params` 声明并编译进当前 DLL。
若响应为退出码 34 + `FORMULA_PARAMETER_INVALID`：

1. 不用相同参数重试；
2. 不把它计为一轮有效回测；
3. 不得为使该参数生效而擅自新增参数、修改交易逻辑或重新定义策略；
4. 只能改用已存在的参数继续，或先向用户提出源码变更；用户确认后结束旧批次、重新编译并
   从新基准轮开始。

同一批顺序回测的可比性条件是公式源码和 DLL 逻辑保持不变。入场条件、出场条件、参数声明
或默认计算逻辑只要发生变化，就必须建立新的批次；修改前后的结果不得放在同一“最优参数”
排名中。回测中通过 `--params MidExit=0` 得到的最优结果也不会自动把源码里的默认值从 1
改成 0；只有用户明确要求固化最优参数时才修改源码默认值、重新编译，并以不传 `--params`
的回测确认默认结果可复现。**若优化期间改动过默认值，优化结束后必须改回原值并重新编译**，
把公式还原到用户拿到时的状态。

### 轮次授权边界

`run` 的轮次数由用户决定，不由 Agent 按结果好坏决定：

- **用户没要求优化时**：只跑基准轮一次。生成公式 → 编译注册 → 跑一次回测 → 展示结果，
  任务即结束。首轮亏损、胜率低、回撤大、样本偏少都**不构成**继续调参的理由；
  要改参数必须先说明理由并取得用户同意。
- **用户要求优化 N 轮时**：总运行数恰好是 `N + 1`（基准轮 + N 轮调参），
  或用户另行指定的口径。跑满即停，**不得追加“验证轮”“收敛轮”**。
- **任何情况下都不得**把未经用户要求的调参轮次当作「顺手做了」而一并提交。

用户明确要求任务级费率或滑点时，在同一个 `$RunArguments` 数组中追加：

```powershell
'--fee-mode', 'ratio',
'--open-fee', '0.0001',
'--close-fee', '0.0001',
'--slippage-ticks', '1'
```

`fixed` 是每手固定金额，`ratio` 是 0—1 的小数比例。只设置滑点时可以省略
`--fee-mode`；只要传了 `--open-fee` 或 `--close-fee`，就必须同时传 `--fee-mode`。
未传的费率侧继续使用 QuoteDataCenter 合约默认值，覆盖只在当前回测任务内生效。

成功回测至少验证：

```text
exit_code == 0
success == true
data.phase == "completed"
data.execution_binding.verified_in_engine == true
data.response.data.state == "completed"
data.response.data.backtest.engine_return == 1
data.response.data.backtest.report 存在
```

### 任务清理与重启判定

`run` 的 `--timeout` 是提交和等待回测终态共享的预算，从提交开始计时，包含取数、排队和实际回测；
编译、终态后的删除任务不计入这项预算。`history` / `indicator` / `run` / `history-submit` / `backtest-submit` / `job-wait`
接受 1～600 秒，CLI 默认仍为 300 秒；本 Skill 的回测命令显式使用 `--timeout 600`，用户指定更短时使用用户值。
超过 600 秒的参数会被拒绝。上限增加需要同时更新 `plf-cli.exe` 与 `EJClient.exe`，不改变 QDC 的底层下载等待限制。
**2026-10-08 本机实测：`--timeout 600` 已被接受**（`run` 返回 `exit_code=0`、`success=true`）；
若某台机器仍拒绝 600，说明该机的 CLI/EJClient 版本偏旧，按上一段的排查手法确认 `error.code`
后再提示升级，不要据旧经验对外宣称"上限是 300 秒"。
报告完成后，即使删除任务失败，`run` 仍返回 `success == true`，并设置 `data.cleanup_failed == true`
及 `data.cleanup_error`。必须另查 `data.cleanup.data.deleted`：

- 为 `true`：任务生命周期完整，继续分析报告。
- 不为 `true`，但响应中有已知终态 `job_id`：保存已经读取的报告，只对该 ID 补调用一次
  `plf-cli job-delete --job <id>`；禁止重跑相同参数。
- 补删失败：保留原始清理错误码并停止自动处理。不得用新回测、反复删除或重启来掩盖失败。

`status.data.status.job_counts.completed` 和 `job_table_size` 是保留的终态数量，不是 IPC 卡死证据。
任务表容量为 `job_table_capacity`，服务端达到容量时会优先淘汰最旧终态。满足以下条件时必须判定
服务健康，不得请求用户重启：

```text
status.success == true
status.data.status.ready == true
status.data.status.engine_coordinator_ready == true
status.data.status.engine_shutting_down == false
status.data.status.job_counts.active == 0
status.data.status.job_counts.queued == 0
status.data.status.pending_queue_depth == 0
```

只有具有直接证据时才可请求重启，并在回复中只说一次具体异常：`ready == false`、
`engine_shutting_down == true`、同一 EJClient PID 在外部状态未变化时连续两次 IPC 超时，或同一任务
超过自身 `--timeout` 且 `job-cancel` 和 `job-delete` 都失败。标准输出为空、零成交、完成任务数量非零、
`logged_in == null` 都不是重启条件。

### IPC 终态报告异常

`exit_code == 70` 且 `error.code == "INVALID_IPC_RESPONSE"` 只说明 CLI 已读取到的终态响应未通过
有界 UTF-8、严格 JSON 或 `plf-ipc/1` 信封校验。CLI 随后写入 `--out` 的约 2—3 KB 错误对象是
本地重新包装的错误信封，不是 EJClient 原始响应，不能用其大小推断“报告超过 IPC 上限”。一笔成交也
可能因统计值出现 `NaN`/`Infinity` 而使严格 JSON 解析失败，因此禁止采用以下规避动作：

- 调整 ATR、止损止盈或其他策略参数来减少成交；
- 改成零成交窗口、更换 `IDX`/`MI`/月份合约或关闭报告字段；
- 在输入和客户端状态未变化时重复提交同一回测；
- 因任务已经完成就直接要求用户重启 EJClient。

遇到该错误时只调用一次 `status`。若 IPC 本身可达且服务状态健康，删除本轮临时错误 JSON，明确报告
“回测计算可能已经完成，但终态报告协议/序列化失败”，然后停止本轮参数优化；该轮没有可用于分析的
真实报告。只有 `status` 同时满足上节的真实重启条件时，才请求重启。

新运行时会在最终序列化前清洗遗漏的非有限浮点数。成功响应出现
`data.response.data.numeric_fields_sanitized > 0` 时，报告仍是真实终态，但对应的异常数值已经被替换为
0。记录该数量并完成任务清理，不把该轮用于参数排名，也不继续自动调参；字段不存在或为 0 时正常分析。

零成交时保持用户指定的合约、周期和日期不变，先分析信号和参数。`IDX` 可能不适合实盘下单，
但这不等于不能用于模拟回测。把 `IDX` 改成 `MI` 或月份合约属于新的数据口径，只能在用户确认后
作为独立对照轮运行，不能悄悄回退或覆盖原回测结论。

传了任务成本时还要验证 `data.response.data.cost_source` 与
`data.response.data.cost_overrides`；下一个未传成本的任务必须恢复 `qdc_default`。

报告分析使用 `report.profit`、`report.statistics`、`report.trade_pairs`、
`report.equity_curve`、`report.year_month` 和 `report.trade_parse`。每轮解析后立即删除对应
`--out` JSON；需要留档时使用正式报告导出文件，不保留临时响应文件。

### 报告字段名对照（防误取，2026-09-23 实测踩过）

报告顶层键固定为：
`close_at_end, cost_source, equity_curve, equity_curve_meta, headless_report_available,
headless_report_schema, monthly, open_positions, profit, statistics, trade_pairs, trade_parse,
year_month, yearly`。

- **`trade_parse` 没有 `total` / `win` / `lose` / `win_rate`**：它只有 `all_*`、`win_*`、`lose_*`
  三组前缀字段（`all_trade_lots`、`all_avg_profit`、`all_avg_hold_period`、
  `win_trade_lots`、`win_avg_profit`、`win_avg_hold_period`、`win_avg_float_pnl`、
  `win_max_consecutive_pnl`、`win_max_trade_pnl`，`lose_*` 同构）。
  取不存在的字段 PowerShell **不报错**，只会静默得到空值 —— 打印出来就是一行 `trades=` 空白，
  别以为是回测没出成交。**笔数与胜率的权威位置是 `statistics.kind_total`**：
  `trade_lots` / `win_lots` / `lose_lots` / `win_rate` / `win_lose_ratio`（＝均盈÷均亏）/
  `avg_win` / `avg_lose` / `avg_win_period` / `avg_lose_period` / `max_consecutive_lose` /
  `max_consecutive_win` / `max_win` / `max_lose` / `total_win` / `total_lose` / `total_cost` /
  `net_profit` / `max_used_fund`；分方向看 `statistics.kind_long.*` 与 `statistics.kind_short.*`（同构）。
- `profit` 侧常用：`start_fund` / `last_assets` / `total_profit` / `profit`（比率看 `statistics.profit_ratio`）、
  `total_win` / `total_lose` / `cost` / `all_times` / `win_times` / `lose_times` /
  `max_assets` / `min_assets` / `max_retracement`（＝最大回撤，含浮盈口径）/ `liquidated_profit`
  （＝不含手续费净额，`liquidated_profit - cost == total_profit`，可自检）/ `hold_profit`。
- `statistics` 侧常用：`max_drawdown`、`max_drawdown_prior_high_ratio`、`sharpe_ratio`、
  `annual_profit_ratio`、`profit_ratio`、`hold_time` / `hold_time_ratio`、`net_profit_drawdown_ratio`、
  `max_premium_prior_low_ratio`、`monthly_avg_profit`、`max_empty_days`、`total_hold_period`、
  `total_trade_time`；**`annual_return` 不存在**（曾误取为空），年化看 `annual_profit_ratio`。
- **`year_month` 实测返回空对象**（唯一属性名为空串，值为空白），月度/年度数据改看 `monthly` 与 `yearly`。
- 一次 `run` 只够解析一轮：**在同一脚本里把所有需要的字段一次性抽完**，不要为补取字段重跑回测。

### 多轮顺序回测的读取状态机

每轮严格按以下顺序执行，完成一步后不回退：

```text
提交一组参数 → 等待终态 → 读取本轮 JSON 一次 → 提取紧凑轮次记录
→ 删除本轮 JSON → 与已有轮次记录比较 → 决定停止或提交下一组
```

紧凑轮次记录至少包含：轮次、实际参数、净利润、最大回撤、交易次数、胜率、盈亏比、
权益曲线评价。它保存在当前任务上下文中，供最终比较使用；不得通过反复读取原始响应来重建。

- 不创建 `_rr.txt`、`summary-current.txt` 等会被下一轮覆盖的摘要文件作为历史轮次来源。
- 不得把同一个响应分别以“解析报告”“提取关键指标”“提取统计指标”等名义读取多次；一次
  `ConvertFrom-Json` 后从同一内存对象提取全部所需字段。
- 不得用当前轮摘要冒充第一轮或其他历史轮。第 N 轮的参数和指标必须来自第 N 次实际回测的
  内存记录。
- 用户要求“基准轮 + N 轮调参”时，总运行数应为 `N + 1`；不能把基准轮计入调参轮数。
- 已有 `job_id` 时只执行等待，不再次提交；同一参数对象完成后不重复运行。
- 相同命令在没有新输入或外部状态变化时不得连续调用；相同错误出现两次即停止自动重试。
- 标准输出为空时只读取本次 `--out` JSON，不重新执行命令。

### 参数优化与源码变更边界

- `--params` 只能使用当前公式源码 `Params` 中已经声明、且已编译进当前 DLL 的参数名。开始基准轮前先从当前工作源码和 CLI 回显确认可用参数集合；后续轮次不得发明 `BandMax`、`MidExit` 等未声明参数。
- 返回退出码 34 且 `error.code == "FORMULA_PARAMETER_INVALID"` 时，这是参数对象无效，不是策略效果不佳，也不是可通过重复运行解决的瞬时错误。立即停止本次提交，指出无效参数；不得擅自修改源码、增加参数或改变交易规则来让该参数通过。
- 单组参数逐轮优化期间，公式源码、DLL 逻辑、入场/出场条件和参数声明必须保持不变。每轮只改变 `--params` 的值，保证所有轮次属于同一个可比较实验。
- 如果分析发现确实需要新增参数或修改交易逻辑，先结束当前优化批次并向用户说明拟修改内容及其影响。只有用户明确同意源码变更后才能修改并重新编译；编译成功后从新的基准轮重新开始，修改前后的结果分属两个版本，不得放进同一参数排名或声称直接提升。
- “本轮最优参数”不等于“源码默认参数”。**默认参数不得因任何一轮回测结果而被改动**：
  优化期间只通过 `--params` 传临时覆盖，不碰源码 `Params` 默认值，也不为此重新编译。
  最终回复关于改参边界**只保留一句「公式源码默认值一个没动」**，不展开复验明细（不列
  `TrendPeriod(60)` 之类的原值清单）、也不主动列复现所需的参数覆盖；用户点名问复现参数时再给。
  用户明确要求固化时，才修改默认值、重新编译并执行一轮不传 `--params` 的基准验证。
- 若在优化过程中因任何原因改动过默认值（例如中途误把某轮参数写回源码），优化结束后**必须改回原默认值并重新编译**，
  使公式恢复到用户拿到时的状态，然后在回复中说明已还原。禁止把「优化完的默认值」当作遗留结果留在源码里。
- 用户只要求生成 + 回测（没要求优化）时，公式源码从编译到交付全程只写用户的原始策略规则，
  `Params` 默认值不因回测结果调整。回测里可以指出亏损、回撤、交易数不足等客观问题，
  但不据此改参数；要改就先征求用户同意。

### 任务级费率与滑点

- 用户没有明确指定时，不传费率或滑点选项，让 QuoteDataCenter 使用合约默认费率。
- 只有用户明确要求自定义成本时才传 `--fee-mode`、`--open-fee`、`--close-fee` 或 `--slippage-ticks`。
- `fixed` 表示每手货币金额；`ratio` 使用小数比例，例如 `0.0001` 表示万分之一；滑点单位是最小变动价位 tick。
- 只覆盖开仓或平仓一侧时，未指定的一侧继续使用合约默认费率。只设滑点时不需要 `--fee-mode`。
- 传入成本选项前确认 `status.data.status.task_cost_overrides_implemented == true`。必须从终态回显的 `cost_source/cost_overrides` 判定是否生效，不得只根据利润差猜测。

对用户的阶段回报保持简洁：直接说明关键指标变化和下一轮调整理由，不单独报告基准轮完成状态，也不强调未传参数；只有参数覆盖实际影响分析时才提本轮参数。用户要求完整报告时再输出或导出完整报告。
资金曲线绘制、校验和正式 CSV 导出按[资金曲线参考](equity-curve.md#资金曲线绘图)执行。

### 回测前核对

用户明确要求优化时，未指定迭代轮数默认最多 3 轮，整个优化最多 5 个调参轮次；连续两轮核心指标未改善、无交易、参数到达合法边界或无法根据报告提出新参数时，提前停止并说明原因。

确认用户给出的合约、周期、起止日期和 `doctor.data.ready_for_backtest == true`。在状态返回的支持列表中检查规范周期。默认显式传 `--timeout 600`，用户指定更短时按其值。按用户输入保留目标与区间，超时、取数或版本不支持时报告具体原因。

每轮只解析一次完整 JSON，保存参数、核心指标、权益评价和停止原因。若 `data.response.data.numeric_fields_sanitized > 0`，记录清洗数量并停止自动调参，受影响的值不参与排名。零成交只描述该轮结果，更换合约须用户确认。
