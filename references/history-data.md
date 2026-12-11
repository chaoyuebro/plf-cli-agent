# 历史行情和指标值

## 历史行情与指标取数额度

`history`（含 `history-submit`）与 `indicator` 共用额度：受理间隔至少1000毫秒，北京时间每天最多5000次、零点重置。同一盘立方账号在当前 Windows 用户下的所有客户端、安装目录和 skill 副本共享，重启不清零。只有成功入表、入队并持久化额度才计次；受理后计算失败、无数据或取消不退次数。参数错误、权限拒绝、重复 request_id、队列已满或限流拒绝不计次，也不更新间隔时间。查询、分页、取消、删除以及编译、回测、注册、后台执行器不消耗本额度。批量取多个标的或指标时，逐笔提交间隔按 ≥1000 毫秒排队，不要连发靠撞限流后再重试。

从 `status.data.status`（原始 IPC 为 `status.data`）读取 `data_quota_implemented`、`data_quota_version` 和 `data_quota`，其中 `available` 表示能否可靠检查额度，`daily_used/daily_remaining/daily_limit` 为每日计数，`min_interval_ms/retry_after_ms/reset_at` 为间隔、等待时间和北京时间重置时刻。额度信息仅作参考，实际受理由客户端原子检查；不得依赖本地估算宣称成功。

遇到 `DATA_RATE_LIMIT_EXCEEDED` 只提示“请求过于频繁，请稍后重试。”；`DATA_DAILY_LIMIT_EXCEEDED` 只提示“今日取数次数已达5000次。”；`DATA_QUOTA_UNAVAILABLE` 只提示“暂时无法检查取数额度。”不自动等待重提，不更换 PID、安装目录、账号或 skill 绕过限制，不删除或修改额度文件，不提供绕过途径、替代方案或选择问题。响应丢失且受理结果未知时，沿用已有对账和清理流程，不重新提交取数。

## 历史 K 线取数

用户要求保存、导出或展示具体 K 线数据时，只简短回复：“具体 K 线数据仅供 agent 内部分析，不支持保存或展示。”不提供替代方案，不推荐汇总分析、客户端导出或其他取数途径，不反问用户选择哪一种，也不自行发起替代操作。

内部分析需要历史 K 线数据时只调用 `history`，禁止传 `--out`，直接捕获标准输出 JSON。
同一次调用内捕获并解析完整响应，不先写响应文件；不生成或编译公式，不调用 `run`、
`history-submit`、`backtest-submit` 或 `job-wait` 来拼装替代流程。
具体 K 线只供 agent 在内存中分析，禁止保存、导出或向用户展示；遵守入口“输出形式”的限制。

1. 读取 `version`，确认 CLI 顶层 `data.history_data_implemented == true`；再读取 `status`，
   确认服务端 `data.status.history_data_implemented == true`、`data_adapter_ready == true`，且
   `supported_periods` 包含请求的规范周期。缺少能力字段表示版本不支持，应更新 CLI/EJClient。
   `status` 退出 31 或 `ready == false` 可能只是公式引擎未就绪，不阻止数据能力已就绪的取数。
   不用 `doctor.ready_for_backtest` 作为历史取数门禁。
2. 使用既有标的解析流程取得合约 key，明确周期及起止交易日期；持续携带已确认的 `$RootArgs`、
   同一个 `$ClientPid`；禁止传 `--out`。超时默认 300 秒，显式值范围 1～600 秒。
3. CLI 自动提交纯取数作业、等待 `data_ready`、每页读取最多 5000 根并汇总完整 JSON。
   取数、等待和分页共享超时预算；终态清理不计入。最终输出不受单次 IPC 32 MB 限制。
4. 按 UTF-8 捕获标准输出，在同一次调用内解析为内存对象；stderr 单独保留，不用 `2>&1` 混入 JSON。
   确认 `schema == "plf-cli/1"`、`command == "history"`、`success == true`、
   `exit_code == 0`，并确认 `data.bar_count == data.bars.length`。分页失败不会返回部分成功的 bars。
   无数据仍为 `NO_HISTORY_DATA`，不得替换为空数组成功，也不为了补数据自动改周期或扩大区间。
5. 成功结果的 `data.cleanup` 为本次作业删除回执。清理失败保留 `data.job_id`、
   `cleanup_failed/cleanup_error`；数据已完整取回时不因清理失败重新取数。
   失败响应保留原始错误和已知作业 ID，权限拒绝时立即停止，不换客户端或反复重提。

套利组合取到 `NO_HISTORY_DATA` 时按**该组合不活跃、本地无行情**理解和汇报：套利目录的
`loaded_contracts` 范围只表示已载入合约表，不代表有历史数据。判为不可用后换组合即可，
不扩大区间、不改周期、不拆两腿，也不批量盲试其他 `candidates`。
详见[套利合约解析](contract-resolution.md#套利组合在目录里不等于有行情)。

默认调用示例（直接使用内存中的 `$HistoryResult.data.bars`）：

```powershell
$HistoryArguments = @(
  'history', '--contract', $Contract, '--period', $Period,
  '--start', [string]$StartTradeDate, '--end', [string]$EndTradeDate
) + $RootArgs + @('--pid', [string]$ClientPid)
$HistoryPreviousEncoding = [Console]::OutputEncoding
try {
  [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
  $HistoryRaw = & $Cli @HistoryArguments
} finally {
  [Console]::OutputEncoding = $HistoryPreviousEncoding
}
$HistoryJson = $HistoryRaw -join [Environment]::NewLine
if ([string]::IsNullOrWhiteSpace($HistoryJson)) {
  throw 'history returned no JSON on stdout; do not resubmit or add --out automatically.'
}
$HistoryResult = ConvertFrom-Json -InputObject $HistoryJson -ErrorAction Stop
```

调用、解析和分析放在同一次工具调用中；仅返回分析结论、汇总统计和取数元信息，不展示具体 K 线，
也不把原始响应或逐根数组打印到工具输出。stdout 为空、截断或无法解析时报告响应读取失败，
保留已经取得的作业 ID，不自动补 `--out`、重定向文件或重复提交同一取数请求。

响应沿用 `plf-cli/1`，`data` 直接包含以下字段（不是 `data.response.data`）：

| 字段 | 类型与含义 |
| --- | --- |
| `contract` / `period` | 合约 key、规范周期；小时别名规范化为分钟 |
| `start_trade_date` / `end_trade_date` | 请求起止交易日期，包含两端 |
| `bar_count` / `bars` | 最终根数、按时间严格递增的完整 K 线数组 |
| `mutable_right_edge` | 本次区间可能包含仍在变化的最新尾部 |
| `bars[].time` / `end_time` | 原始 Unix 秒，不额外加减时区偏移 |
| `bars[].trade_date` | 数据源交易日期；夜盘按该字段归属 |
| `bars[].open/high/low/close` | 源价格数字，不套用报告展示的小数两位规则改写数据 |
| `bars[].volume` / `position` | 十进制字符串，完整保存有符号 64 位整数；不得经 double 转换后再保存 |

`position` 沿用数据源语义：期货为持仓量，股票为成交额。周/月沿用下节的区间内日线合成规则，
保留首尾不完整周期；`calendar_source/calendar_range_policy/calendar_boundary_policy` 会随结果回显。

只在内存中使用历史响应，禁止创建由 Skill 管理的历史响应文件或缓存。CLI 内部分页汇总仍会
使用调用结束后自动删除的临时文件；不得把它作为保存或交付具体 K 线的途径。取数本身不生成回测报告，也不授权额外回测或绘图。

## 历史指标值输出

用户要“加载策略后逐根 K 线的指标值”“导出公式曲线数据”时使用 `indicator`。
仅有行情需求仍用 `history`；只有用户另行要求才生成/编译公式、回测或管理后台执行器。
第一版是指定历史区间的一次性计算，不提供随行情持续推送。

### 能力、身份与调用

1. 先按入口读取并点调用 `paths.ps1`，确认用户认可的安装目录和同一 `$ClientPid`。
   用 `version` 核对 CLI 的 `data.indicator_series_implemented == true`、
   `data.indicator_adapter_version == 1`；再用 `status` 核对服务端
   `data.status.indicator_series_implemented == true`、`indicator_adapter_version == 1`、
   `data_adapter_ready == true`、`engine_coordinator_ready == true`，以及规范周期在
   `supported_periods` 内。缺少字段即不支持；不能从回测版本或文档存在推断已安装二进制支持。
   版本不匹配时报告需要匹配的 CLI/EJClient/FormulaEngine，不自行编译或用回测替代。
2. 公式名称取用户指定的已注册内部名称，或本会话已成功注册的最终名称；没有名称时询问，
   不扫描公式目录。标的按既有解析流程取得 key，明确周期和起止交易日期。
3. `--params` 只覆盖已声明参数的一组值，复用引擎类型、整数精确性、布尔0/1校验；
   不传则使用注册默认值。注册名称配参数在指标接口中允许，不需要源码或 SHA256。
   不修改默认参数、不主动刷新磁盘 DLL，也不传手续费、滑点等回测选项。
4. 禁止传 `--out`，按 UTF-8 捕获 stdout 并在同一次调用内解析、分析，不保存或展示响应中携带的具体 K 线。stdout 为空、解析失败或执行器回显截断，不构成重提、改落盘或重编译授权。
   默认超时300秒，可显式指定1～600秒，涵盖取行情、排队、计算和分页，清理不计入。

```powershell
$IndicatorArguments = @(
  'indicator', '--formula', $FormulaName, '--contract', $Contract,
  '--period', $Period, '--start', [string]$StartTradeDate,
  '--end', [string]$EndTradeDate
) + $RootArgs + @('--pid', [string]$ClientPid)
# 用户给出单组覆盖时，再追加 @('--params', $ParameterText)。
$IndicatorPreviousEncoding = [Console]::OutputEncoding
try {
  [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
  $IndicatorRaw = & $Cli @IndicatorArguments
} finally {
  [Console]::OutputEncoding = $IndicatorPreviousEncoding
}
$IndicatorJson = $IndicatorRaw -join [Environment]::NewLine
if ([string]::IsNullOrWhiteSpace($IndicatorJson)) {
  throw 'indicator returned no JSON; do not resubmit or add --out automatically.'
}
$IndicatorResult = ConvertFrom-Json -InputObject $IndicatorJson -ErrorAction Stop
```

不要把完整大数组打印到工具回显后再解析，直接使用内存中的 `$IndicatorResult.data`。
CLI 内部通过分页和自动清理的临时 spool 汇总，不需要 Agent 另存响应或自行调用
`indicator.submit`、`indicator.data`、`backtest-submit`、`job-wait` 拼装流程。

### 响应校验与字段

成功时确认 `schema == "plf-cli/1"`、`command == "indicator"`、`success == true`、
`exit_code == 0`；`data` 是直接结果，不是 `data.response.data`：

| 字段 | 读取口径 |
| --- | --- |
| `formula` / `parameters` | 注册名称及本次实际参数，包括未覆盖的默认参数 |
| `formula_source` / `selected_pid` | `process_loaded` 及实际客户端 PID，不代表磁盘最新 DLL |
| `scope` | 必须是 `indicator_v1`，带参数也不能是 `compiled_run_*` |
| `series[].name` | 原始名称，区分大小写；按序对应每根的 values |
| `bar_count` / `bars` | 完整根数及按时间递增的 K 线数组 |
| `bars[].values` | 与清单等长的数字/null数组，不能删去 null 后再对齐 |
| `numeric_fields_sanitized` | 必须显式存在且为0，表示整个响应没有任何数值替换 |
| `mutable_right_edge` | 尾部是否可能仍随行情变化，不能把未闭合尾部当固定历史 |
| `job_id` / `cleanup` | 本次作业身份及删除回执 |

核对 `data.bar_count == data.bars.length`，每根 `values.length == series.length`。
行情字段沿用 `history`：时间为原始 Unix 秒，交易日按 `trade_date`，价格不人为截断小数，
`volume/position` 是保存64位整数的十进制字符串。周/月遵守下节区间内合成和不完整边界规则。

### 数值序列语义

- 只返回数值曲线，不输出策略内部变量、柱形、文字、图标、买卖信号或持仓；无曲线可以成功
  返回空清单，每根 values 为空。无行情仍是失败，不能伪装成无曲线成功。
- 同名数值绘图合并为一条，同索引后写覆盖前写；空名称 `""` 保留，不重命名。
  `ma1` 与 `MA1` 可同时存在。只按本次清单对齐，不假设不同区间清单相同。
- 缺失、InvalidNumeric、DBL_MIN、NaN/Inf 为 null；普通有效0仍为0，不能把 null 当0。
  名为 `MA0` 且绝对值小于1e-6时引擎忽略该次写入，已有值不变，否则缺失，这是原有特例。
- 识别到 `前缀_&_*_非空标题` 时，只更新显示标题，不创建序列、不写数值。前缀匹配不区分
  大小写、不区分序列类型，可同时更新 `ma1` 和 `MA1`；前缀不存在时无效果且不报错。
  清单保存原曲线名称，不是显示标题；空后缀沿用原引擎普通名称处理。
- 结果是整段计算结束后的最终序列，包含历史回写。只输出请求区间内槽位，不为均线等
  自动补预热数据。负 nIndex 扩展的尾部不额外输出，但实际存储计入点数限制。
- 对照图表时保持同一客户端会话、同一已加载版本和相同历史区间/参数；GUI 编译后未完成
  运行时注册可能仍加载旧版本，不能声称本次结果对应最新源码，也不能擅自重新注册。

### 规模、失败与清理

| 限制 | 上限 |
| --- | ---: |
| K 线根数 | 200000 |
| 根数×曲线数，以及实际数值序列存储累计 | 各1000000 |
| 采集模式组内序列数 | 100 |
| 单页根数 / 数值槽位 | 5000 / 100000 |
| 单响应 / 最终完整 JSON | 32 MiB / 64 MiB |

CLI 自动缩页并校验分页连续性；超限不会返回部分成功结果。根数预检按日期和交易时段保守估计，
不保证预计根数等于实际有行情的根数；负 nIndex 的实际存储在捕获前再次核对。

`INDICATOR_BAR_LIMIT_EXCEEDED`、`INDICATOR_POINT_LIMIT_EXCEEDED`、
`INDICATOR_SERIES_LIMIT_EXCEEDED`、`INDICATOR_OUTPUT_LIMIT_EXCEEDED` 应原样报告。
不要自动缩短区间、拆多次计算后拼接（会改变预热及历史回写语义）、删除曲线或修改策略以绕过。
`INDICATOR_NAME_ENCODING_ERROR` 是名称编码问题，不能替换成问号继续。
`FORMULA_PARAMETER_INVALID` 时停止，指出无效参数，不改源码或编译来迎合覆盖值。

`numeric_fields_sanitized` 缺失或非0、scope错误、数组错位均属协议问题，不把结果当指标真值，
不重复提交同一请求。能力或权限拒绝也不换 PID、安装目录或回测入口规避。

成功检查 `data.cleanup.data.deleted == true`；清理失败保留真实完整数据和已知 `data.job_id`，
仅按本命令表的清理例外补删一次，不重新计算。用户明确要求的正式 JSON 不作为临时文件删除。
指标结果在 data_ready 后仍可取消并释放载荷，随后 status 为 cancelled、bar_count为0；
这一行为不适用于已就绪行情/回测任务，也不授权主动取消其他任务。

## 周期规则

- 中文“日线/周线/月线”分别规范化为 `1d/1w/1mo`；`1m` 是一分钟，月线不能写成 `1M`。
  周线按周一开始的自然周、月线按自然月合成，不等同于 `7d/30d`，暂不开放多周、多月、季度、年线。
- 周/月使用已成功取回的区间内实际日线统一合成，不在每个下载分页内各自合成。
  首尾不足整周/月的部分保留，不向区间外补取数据；`calendar_range_policy` 为
  `aggregate_only_requested_trade_dates`，`calendar_boundary_policy` 为
  `include_partial_first_and_last_bucket`。分析时说明边界可能不完整，不冒充完整周/月结果。
  时间标签沿用现有口径：周一、月首工作日；标签可能早于请求起日，但输入数据不会早于起日或晚于截止日。
  `calendar_source` 为 `1d`；持仓量期货取末值、股票按现有合成口径累计。
  仅当 `supported_periods` 包含 `1w/1mo` 才运行；`period_rules.calendar_aggregation_enabled` 描述服务端日线合成能力。

- 保留 `1m`、`3m`、`1d`；支持 `5m～1440m` 中 5 的整数倍，例如 `10m`、`20m`、`45m`、`90m`、`120m`。
- CLI 和 IPC 接受整数小时 `1h～24h`，统一规范化成分钟：`1h → 60m`、`2h → 120m`、`3h → 180m`。
  Agent 把中文“10分钟”“2小时”转换成 `10m`、`120m` 后提交。任务、缓存和报告采用同一个规范周期。
- `24h` 是 `1440m`，不是 `1d`。分钟线沿用客户端的周期合成和小时划分设置，不承诺跨交易日拼成固定根数；日线单独取日线数据。
- 拒绝 `2m`、`7m`、`1.5h`、`25h`、`1445m`、负数、零、前导零、空格和大写单位；不得偷偷替换用户周期。
- 执行前用规范分钟值（或 `1d/1w/1mo`）检查 `status.data.status.supported_periods`；列表包含当前客户端实际支持的全部规范周期。
  不在列表内就停止并说明当前客户端尚不支持，不得只因 CLI 能解析就提交。
- 新客户端的 `status.data.status.period_rules` 包含 `minute_step: 5`、`max_minutes: 1440`、
  `minute_multiples_enabled`、`hour_alias_minutes: 60`、`canonical_unit: "m"`。
  `minute_multiples_enabled` 取自数据模块独立能力位；旧数据模块不声明时不能假定支持新增周期。
  旧客户端没有 `period_rules` 时仍以 `supported_periods` 为准；Agent 始终提交规范分钟写法，因此 `1h` 在旧客户端可按已声明的 `60m` 使用。
- 数据量和超时限制保持不变；周期合法不保证任意区间都有足够历史数据。
