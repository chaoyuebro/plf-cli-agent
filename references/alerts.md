# 行情预警与指标预警

## 行情预警命令

`quote-alert-add` 在运行中的盘立方客户端保存一条行情预警，对应客户端条件面板中的一条记录。执行前核对 CLI `version` 的 `data` 和目标客户端 `status` 的 `data.status`。两端的 `quote_alert_add_version` 均须为 `2`。沿用已确认的安装目录和 PID，合约使用目录唯一解析得到的完整 key。

| 条件 | 参数 |
|---|---|
| 价格上限 1、下限 1、上限 2、下限 2 | `--above <价>`、`--below <价>`、`--above2 <价>`、`--below2 <价>` |
| 现手、成交量 | `--last-qty <整数>`、`--volume <整数>` |
| 持仓量上限、下限 | `--position-above <整数>`、`--position-below <整数>` |
| 涨幅、跌幅阈值 | `--rise-pct <百分数>`、`--fall-pct <百分数>`，都填正数，`2.5` 表示 2.5% |
| 涨停价、跌停价 | `--limit-up`、`--limit-down` |
| 时间预警、备注 | `--at <YYYY-MM-DDTHH:MM:SS>`、`--note <文本>`，北京时间验收时，先确认客户端所在 Windows 使用 UTC+08:00，再按北京时间填写。备注随时间条件保存 |

```text
plf-cli quote-alert-add --contract "<合约 key>" --above 3000 --below 2950 --volume 10000 --times 2
plf-cli quote-alert-add --contract "<合约 key>" --at "<交易日 YYYY-MM-DD>T14:30:00" --note "检查行情"
```

- 至少传一个条件，同一条规则可以同时设置多个条件，每个参数传一次。价格必须为有限正数，按合约 tick 向下归一。数量是正整数。`--times` 支持 1 至 3，默认 1。同一规则的所有条件共享触发次数。行情处理在检查各条件前核对次数。同一笔行情命中多个条件时会分别触发并计数，所以 `--times 1` 也可能在同一笔行情上产生多条预警。
- 时间条件由通过交易时段检查的行情更新驱动，没有独立时钟。到点时没有符合要求的行情更新，可能在之后的合格行情更新到来时才触发。验收时将示例中的日期换成目标合约的实际交易日，并确认 14:30 是尚未到达的交易时段时间。单独测试时间条件时，只设 `--at` 和可选备注。
- 时间条件只在规则触发次数尚为零时生效。同一笔行情先检查行情条件，所以行情条件先触发会使该规则的时间条件失效。时间条件先触发会消耗一次共享次数，后续行情条件在仍有剩余次数时可以触发。
- `--at` 按目标客户端所在 Windows 的本地时区转换为时间戳，再与盘立方服务器时间比较。Windows 时区偏离 UTC+08:00 时，直接填写北京时间会产生偏移。
- 使用 PowerShell 参数数组传命令、`--root`、已确认的 `--pid` 和业务参数。需要落盘时，`--out` 用新的 JSON 路径。
- 成功响应的 `data` 包含 `alert_id`、`contract`、`times`、`created`、`subscribed`。所有条件统一放在 `conditions` 中，价格字段返回按 tick 归一后的值。完整条件和次数相同时复用原规则，返回 `created=false`，保留触发次数。`subscribed=false` 表示配置已保存，行情订阅尚未成功。
- `QUOTE_ALERT_SAVE_FAILED` 表示本次新增项没有保存。遇到 `QUOTE_ALERT_RESULT_UNKNOWN`，可在同一客户端会话用相同参数重试核对。客户端重启时清理已触发规则，跨重启核对时先查看客户端的行情预警列表。
- CLI 退出后由客户端继续监控。触发时写入本地预警列表，盘信通投递取决于账号的 `imEnabled`。预警保存和订阅结果只代表添加阶段的状态。

### 行情预警错误码

| 错误码 | 处理 |
| --- | --- |
| `INVALID_QUOTE_ALERT_PRICE` | 价格或合约 tick 未通过校验。已确认价格有效、合约正确时，若出现这次实测的 v2 合约 tick 元数据未加载现象，重启盘立方，重新确认新 PID，再按原参数提交。避免通过换价、换合约或删除价格条件来掩盖该问题。若重启后仍报错，再核对价格为有限正数、tick 有效且价格在可换算范围内。 |
| `QUOTE_ALERT_SAVE_FAILED` | 新增项没有保存。 |
| `QUOTE_ALERT_RESULT_UNKNOWN` | 在同一客户端会话用相同参数核对。跨重启先查看客户端行情预警列表。 |

## 指标一键加入预警通（alert v1）

用户要求把**已注册且带预警条件**的指标加入“智选预警通 → 指标预警”时才进入本节。它复用
EJClient 现有的指标预警任务、计算、提醒和窗口生命周期，**不是** `run` 回测，也**不调用**
`executor-*` 或后台策略执行器。一次只添加一个指标、合约、周期和触发条件；首版不含批量添加、
修改删除、自动补写公式，也不支持关闭预警通后继续运行。

### 先确认双端能力

按 SKILL.md 的安装目录、`--root`、`--pid` 和全新 `--out` 规则定位同一 EJClient，再核验：

1. `status.data.status.alert_implemented == true`、`alert_api_version == 1`；`alert_ready`
   表示预警通容器是否已就绪（false 时仍可添加，服务端会自动打开窗口）。
2. CLI 端 `version.data.alert_implemented == true`、`alert_api_version == 1`。

任一端不满足就报告“不支持指标一键加入预警通”，停止该流程；不能用 `run`、`executor-*`
或 GUI 模拟代替。能力检查成功不等于账号已授权；遇到 `PERMISSION_DENIED` 按[账号权限拒绝](cli-runtime.md#账号权限拒绝)停止。

### 输入与身份

- `--formula` 使用指标的**内部简称**（编译响应的 `data.name`），且该指标必须已注册预警条件。
  先用 `alert-info --formula <内部简称>` 只读查询：返回指标名称、已注册的预警条件
  （`reasons`）、默认参数（`parameters`）和预警通支持的周期（`periods`），**不打开窗口**。
- `--contract` 按[标的解析](contract-resolution.md)取得规范 key，不能猜月份；`--period`
  按[周期规则](history-data.md#周期规则)规范化，且必须落在 `alert-info` 返回的 `periods` 内（预警通允许的
  周期以该列表为准，不用历史取数周期列表代替）。
- **触发条件 `--reason`**：指标只有一个预警条件时可省略，服务端自动采用；有多个条件时必须
  用 `--reason` 指定其一，否则返回 `ALERT_REASON_REQUIRED` 和候选条件 `data.candidates`。
  指定的条件不在已注册列表内时返回 `ALERT_REASON_INVALID` 和候选，不要自行改写条件文本。
- `--params` 是单个 `Name=Value,...` 数值对象，只覆盖该任务的私有参数副本，复用现有数值参数
  校验；未要求覆盖就省略。复用已有任务时只校验显式参数是否与任务现有值一致，不一致返回
  `ALERT_PARAMETERS_CONFLICT`，**不覆盖已有配置**。
- `alert_id` 使用任务的持久化 GUID（`data.alert_id` / `task.alert_id`），不是行号或运行 ID；
  重新打开预警通后同一任务的 `alert_id` 不变。

### 显式启动与默认行为

- `alert-add` **默认只添加并保存配置，不启动监控**；只有用户明确要求立即运行时才带 `--start`。
- 新任务默认触发上限 **1 次**、达到上限后自动停止，名称固定为“指标预警_合约名”。
- 添加会自动打开预警通并选中对应任务；相同“指标＋合约＋周期＋条件”复用已有任务，保留其原
  名称、参数、已触发次数和上限，不新增、不清零。匹配到多条时返回 `ALERT_AMBIGUOUS` 和
  `data.matches`，须按 `alert_id` 操作。新增仍受现有 **200 条**总量限制，超出返回
  `ALERT_CAPACITY_EXCEEDED`。
- 关闭预警通仍会停止任务；重新打开恢复配置，但**不自动启动**。`alert-add --start` 只对
  `idle/stopped` 任务发起启动；`loading/running` 的复用项不重复启动；已达触发上限时拒绝启动
  （`ALERT_TRIGGER_LIMIT`）且不清零计数。

### 结果字段与保存事实

`alert-add` 成功响应的 `data` 含 `operation_id`、`alert_id`、`created`、`reused`、
`persisted`、`start_requested`、`state` 和任务快照 `task`：

- `created` / `reused`：本次是新增还是复用已有任务，二者互斥；不要把“成功”一律表述为新建。
- `persisted == true` 表示配置已通过可返回结果的保存入口确认落盘（新增和复用都走该入口）。
  保存失败返回 `SAVE_FAILED`：新增项被回滚（`created=false`、无有效 `alert_id`），复用项保持
  原样，均不发起启动。
- `start_requested` 只表达“调用方请求了启动”（即是否带 `--start`），不代表已启动。
- `state` 是操作后的**真实快照**（`idle/loading/running/stopped`），不是把 `--start` 直接当成
  `running`。`started` 为 true 才表示启动调用成功；启动失败返回 `ALERT_START_FAILED` 或
  `ALERT_START_CLEANUP_FAILED`，此时 `persisted` 仍为 true（配置已保存），据实报告“已保存、
  启动失败”，不宣称任务在运行。

### 写操作回执与未知结果对账

`alert-add` 先经过 `alert.prepare` 取得 `operation_id`，再按该 `operation_id` 提交一次
`alert.add`；输出 JSON 的 `data.operation_id`、`server_instance_id`、`action`、`arguments`、
`phase` 是对账依据。首版**不提供 `--wait`**；异步状态用 `alert-status --id <alert_id>` 查询
（查询不主动重开窗口，窗口关闭时返回 `ALERT_CONTAINER_CLOSED`）。

若超时、IPC 中断、返回 `result_unknown == true`，或 `phase` 仍在 `queued/executing`：
**保留 `operation_id`，只用 `alert-request-status --request <operation_id>` 查询同一操作的回执**，
必要时再用 `alert-status` 查任务快照。**在确认未生效之前不得重复 `prepare` 或重复 `alert-add`**。
`ALERT_REQUEST_EXPIRED`（回执过期）、`ALERT_REQUEST_NOT_FOUND`、`ALERT_SERVER_EXPIRED`
（服务重启导致实例标识变化）均表示无法确认结果，须按当前 `alert-status` 快照重新核对，
禁止自动重新准备并添加；首版不做跨进程回执持久化。终态回执至少保留 30 分钟。

每次读取本轮 `--out` JSON 后按 SKILL.md 的临时文件规则清理；不得删除预警任务配置、已注册公式
或用户未授权清理的任务。
