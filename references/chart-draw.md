# 盘立方智策画线

用户要求在客户端 K 线主图添加可保存的原生画线时使用 `chart-draw`。只问支撑压力如何判断时先回答问题。要用公式逐根输出指标线时走[公式编写](compile.md)，要画回测权益曲线时走[资金曲线](equity-curve.md)。

## 当前窗格只读查询

用户只问当前合约、周期或窗格状态时，只查询并回答。用户要求画在当前图上时，提交前必须先查询。明确指定其他合约或周期的画线仍按原有目标选择流程处理。全程不截图。

按[通用调用](cli-runtime.md)确认安装目录和 PID。检查 CLI 的 `version.data` 和客户端的 `status.data.status` 都有 `chart_current_implemented=true`、`chart_current_version=1`。缺失或返回 `CHART_CURRENT_UNSUPPORTED` 时提示升级对应组件并停止，不盲画。

```powershell
$Current = @('chart-current','--pid',"$ClientPid") + $RootArgs + @('--out',$CurrentOutput)
& $Cli @Current
```

每次调用使用新的输出路径。命令成功仅表示已取得快照。读取 `data.contract`、`period`、`chart_type`、`mode`、`minimized`、`visible`、`data_ready`，空值表示无法取得。分时图没有 K 线周期，可能同时处于回放。即使数据已就绪，窗口最小化时也不能提交。

- 当前图画线仅在查询成功且 `data.drawing_allowed=true` 时提交。沿用同一 PID 和安装目录，省略 `contract` 和 `period`。快照不锁定目标，执行时可能已切换窗格，最终按画线回执反馈。
- 仅当 `data.reason=CHART_NOT_READY` 时每秒重新查询一次，从首次等待起最多 30 秒。到期停止，不提交画线。若原因变化，立即按新结果处理。
- `CHART_MINIMIZED` 提示恢复窗口，`CHART_NOT_VISIBLE` 提示显示图表，`CHART_EMPTY_VIEW` 说明当前可见区间没有有效 K 线。以上均立即停止，不轮询、不提交。
- 分时、训练、复盘、推演、外部数据、无有效行情窗格等其他阻断情况按 `reason` 说明原因并停止。查询失败或超时也停止，不切换页面，不创建标签，不调用画线。

## 确认目标

- 按[通用调用](cli-runtime.md)核对安装目录、客户端 PID 和权限。CLI 的 `version.data` 及客户端的 `status.data.status` 都须有 `chart_draw_implemented=true`、`chart_draw_version=1`。缺失或返回 `CHART_DRAW_UNSUPPORTED` 时说明哪一端需要更新，停止提交。
- 先选中正常实时行情的 K 线窗格，保持窗口可见。分时、模拟、回放、外部数据图及打开训练窗口时无法画线。不要代用户关闭训练或切换交易环境。
- 在当前图画线时省略 `contract` 和 `period`。用户指定目标时把[解析后的合约](contract-resolution.md)及[周期](chart-load.md#图表加载命令)写入 JSON。客户端优先匹配当前页活动窗格，其次激活唯一匹配的窗格。多处匹配且活动窗格不匹配时会返回 `CHART_TARGET_AMBIGUOUS`，请用户选中目标或明确周期。
- 无匹配时客户端会新建标签页，未指定周期时用新图默认周期。若用户限定只画在已有图上，先让其选中目标图，再按当前图操作。提交后避免切换标签、窗格、合约或周期。

## 选择画线方式

`--spec` 接收 UTF-8 JSON 文件路径。顶层只允许 `contract`、`period`、`auto`、`lines`，后两项至少指定一项，可合用。文件最多 64 KiB，CLI 重新序列化后最多 15000 字节。下列示例相互独立，价格和日期仅演示格式。

### 自动选择可见波段

用户说“给当前图画支撑和压力”时使用下面的请求，无需另取历史行情。

```json
{"auto":"levels"}
```

| 用户需求 | `auto` |
| --- | --- |
| 只画支撑或只画压力 | `support` 或 `resistance` |
| 同时画支撑和压力 | `levels` |
| 连接最近两个波段高点或低点 | `high_trend` 或 `low_trend` |
| 同时画两条趋势线 | `trends` |
| 同时画上述四种线 | `all` |

客户端按当前可见范围选择已确认的波段点，以可见区最右一根 K 线的收盘价为基准，在其下方找最近的波段低点，在其上方找最近的波段高点。画线结果随视窗和波段密度设置变化。缺少合适点位时按回执说明跳过原因，不自行补造点位。

### 指定价格或时间

```json
{
  "period": "1d",
  "lines": [
    {"type":"horizontal","price":3500},
    {"type":"vertical","points":[{"trade_date":20261201}]},
    {"type":"trend","points":[{"trade_date":20261201,"price":3500},{"trade_date":20261203,"price":3550}]}
  ]
}
```

- `lines` 为 1 至 64 个对象。水平线只写 `type` 和数值 `price`。垂直线只写 `type` 和一个时间点组成的 `points`，点中不填价格。
- 趋势线 `trend`、射线 `ray`、线段 `segment` 均需两个不同的点，每点含数值 `price` 和一个时间字段。射线从第一点指向第二点。样式沿用客户端画笔，不添加颜色、备注或交易字段。
- 每点在 `time` 和 `trade_date` 中二选一。`time` 是与已加载 K 线精确匹配的 Unix 秒正整数，不能传毫秒。`trade_date` 是交易日整数 YYYYMMDD，仅适用于日线及以上周期。可匹配视窗外已加载的 K 线。找不到或有多个匹配时核对周期与时间，不用邻近时间代替。

## 提交和核对

为本次写操作生成一个 GUID。将请求写入本轮新建的临时文件 `$SpecPath`。以下代码展示参数构造，提交和查询分别执行。先按通用调用约定设置下方的文件路径和客户端变量，沿用同一安装目录、PID 和请求 ID。每次调用使用全新的输出路径。

```powershell
$DrawId = [guid]::NewGuid().ToString()
$Submit = @('chart-draw','--spec',$SpecPath,'--request',$DrawId,'--pid',"$ClientPid") + $RootArgs + @('--out',$SubmitOutput)
& $Cli @Submit
```

仅在需要对账时查询。重复查询要为 `$StatusOutput` 换新路径，保留原 `$DrawId`。

```powershell
$Query = @('chart-draw-status','--request',$DrawId,'--pid',"$ClientPid") + $RootArgs + @('--out',$StatusOutput)
& $Cli @Query
```

- 退出码 34、`queued` 或 `executing` 表示未完成。遇到 `CHART_DRAW_RESULT_UNKNOWN`、回执丢失或超时，先按原 ID 查询。客户端处理时限为 30 秒，完成后的回执保留 30 分钟。从提交起等待 35 秒仍无终态，或返回 `CHART_LOAD_REQUEST_NOT_FOUND` 时，告知用户结果待核实并保留 ID，不换 ID 重画。`CHART_LOAD_ID_CONFLICT` 表示同一 ID 已用于不同参数或操作。
- 只有 `success=true`、`data.state=completed` 且 `data.operation_id` 匹配时才报告完成。核对 `contract`、`period`、`created_tab`，检查 `created_count`、`skipped_count` 与各自数组长度一致。按实际新增数、跳过数和原因反馈。全部跳过时明确没有新增。
- `created[]` 包含 `type`、`guid`、`remark_saved`。备注未保存时图形仍在。失败时也要检查已创建项及新标签页，避免重复提交整批。`skipped[].reason` 中 `DUPLICATE` 表示重复线，`NO_ELIGIBLE_LEVEL` 表示没有符合条件的价位，`INSUFFICIENT_PIVOTS` 表示波段点不足。
- `INVALID_DRAW_SPEC` 或 `INVALID_PERIOD` 时检查输入。`CHART_WAVE_NOT_SUPPORTED` 时说明当前图表组件不支持自动波段。`PERMISSION_DENIED` 按[权限处理](cli-runtime.md#账号权限拒绝)停止。核对后清理本次创建的临时请求与回执文件。
