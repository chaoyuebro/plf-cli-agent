# 指数、期权及套利命令

## 盘立方指数目录

plf-cli instrument-list --asset-type index 实时列出当前客户端 YJZS 板块已加载的盘立方指数，
可用 --pid 固定客户端。目录请求只接受 asset_type，不接受期权筛选和分页参数。
响应的 data.schema 为 plf-instrument-catalog/1，data.asset_type 为 index，data.scope 为
loaded_contracts，同时返回 count、instruments 和 selected_pid。每个条目包含 asset_type、name 和 key。

plf-cli version 的 data.index_catalog_implemented 应为 true，data.index_catalog_version 应为 1。
plf-cli status 的对应字段位于 status.data.status.index_catalog_implemented 和
status.data.status.index_catalog_version。CLI 在发送目录 IPC 前检查客户端能力。

| 错误码 | 退出码 | 含义 |
| --- | --- | --- |
| INVALID_INSTRUMENT_REQUEST | 10 | 指数目录带有额外参数，或显式指数解析参数无效 |
| INDEX_CATALOG_UNSUPPORTED | 32 | 所选客户端缺少兼容的指数目录能力 |
| INDEX_CATALOG_EMPTY | 3 | 客户端目录尚未就绪或没有有效指数条目 |
| INDEX_NOT_IN_LOADED_CATALOG | 3 | 解析脚本在已加载的非空指数目录中未找到匹配 |
| INDEX_BACKTEST_UNSUPPORTED | 32 | 指数支持取数及已加载策略输出 |

INDEX_CATALOG_UNSUPPORTED、INDEX_CATALOG_EMPTY、INDEX_NOT_IN_LOADED_CATALOG 和
INDEX_BACKTEST_UNSUPPORTED 指数错误均为 retryable=false。退出 3 时读取 CLI 的 error.code，
或解析脚本的 code。若为 INDEX_CATALOG_EMPTY，必须原样转达服务端提示，不能改写为「标的不存在」。
直接取数请求若提交未加载的合约或非规范 key，则返回现有 CONTRACT_NOT_FOUND。

## 当前挂牌期权目录

不传新增参数时，`instrument-list` 仍返回原来的期货品种和股票目录。
显式 `--asset-type option` 返回 `plf-instrument-catalog/1`，附加 `asset_type=option`、
`scope=currently_listed`、`total`、`snapshot`、`offset`、`limit`、`next_offset`。
`count` 表示本页条数；末页 `next_offset=null`；没有合约为成功且 `instruments=[]`。
每项提供 `asset_type/name/key/exchange/commodity/commodity_name/month/call_put/strike_price/expiry_date/underlying_key`。
其中 `call_put` 为 C/P，行权价保留元数据字符串，到期日为整数，标的缺失时 key 为空；
不得凭空补齐元数据。月份及品种代码严格按 QDC 原值，不改写期权 key。

默认 offset=0、limit=200，上限 500；offset 为非负整数，正 offset 必须带快照。
筛选参数仅用于期权查询；空值、重复参数、未知参数或非法分页返回 `INVALID_INSTRUMENT_REQUEST`。
快照由服务端 GUI 线程一次取数、去重、排序后创建，后续页不重扫 QDC。
自创建完成起有效 60 秒，最多两份。每页必须使用相同 root、PID、筛选条件、limit 和 snapshot。
服务端状态与 CLI version 均须具备 `option_catalog_implemented=true`、`option_catalog_version=1`。

- `OPTION_SNAPSHOT_EXPIRED`：快照未知、跨客户端或已过期，结束本次解析，需要重新查询时从首页开始。
- `OPTION_SNAPSHOT_MISMATCH`：筛选或 limit 与首页不符，修正输入，不盲目重试。
- `OPTION_SNAPSHOT_BUSY`：两份快照尚有效，等待过期后才发起新查询，不驱逐有效快照。
- `OPTION_OFFSET_INVALID`：offset 大于快照条数。
- `OPTION_CATALOG_NORMAL_MODE_REQUIRED`：当前处于回放或历史时间态；本期不自动改变客户端状态。

Skill 解析入口为 `contract-catalog.ps1 -Action Resolve -AssetType option`，支持 `-Query` 完整 key、
精确名称或“豆粕2612认购3000”格式，也支持 `-Commodity M -Month 2612 -CallPut C -StrikePrice 3000`
及 `-Exchange DCE`、`-ClientPid`。示例仅说明格式，不保证对应合约实际挂牌。
仅唯一命中才返回 resolved；多命中返回 `OPTION_CONTRACT_REQUIRED` 和候选；未命中为
`OPTION_NOT_IN_CURRENT_CATALOG`，不代表合约从未存在。CLI/服务端能力不足返回
`OPTION_CATALOG_UNSUPPORTED`。失败不回退到猜测的期货合约。

### 期权解析缓存（客户端侧，按交易日）

快照在服务端只活约 60 秒、且只允许两份，因此**同一问题在一个交易日内不允许问第二遍**。
`contract-catalog.ps1` 在查目录前先读 `usr\option-cache.json`：

| 项 | 规则 |
| --- | --- |
| 失效边界 | 交易日，21:00 起算（到次日 15:00，周末归下周一）；与 `Ensure` 的期货/股票缓存同一口径 |
| 缓存键 | `option|交易所|品种|月份|C或P|行权价|Query`，全部小写去空格；空条件留空段 |
| 可缓存结果 | `resolved`（含 `key`/`name`/`expiry_date`）与目录查询成功后的 `not_found` |
| 不缓存 | `OPTION_SNAPSHOT_BUSY`、`OPTION_SNAPSHOT_EXPIRED`、`OPTION_CATALOG_UNSUPPORTED`、权限拒绝及任何 `error` |
| 过期合约 | 条目 `expiry_date < 今天` 时即使同日也不返回，强制重查 |
| 命中标记 | 返回体带 `cached=true`、`trade_day`、`resolved_at`，其余字段与实时查询一致 |
| 强制复核 | `-Force` 跳过读取，查询成功后覆盖该条目；仅在临到期换月或怀疑目录变更时使用 |

缓存只省目录查询，不改变 `history` / `run` 入参：完整 key 仍原样透传。实测同一条目
首次 479 ms、命中 61 ms，且命中过程不建快照、不占两份名额。期权目录仍不进入
期货/股票每日缓存文件，两套缓存互不影响。
正常模式当前挂牌范围以外的已摘牌合约，目录标记“超出本期目录范围”，历史验证记录“数据不足”。
本期不增加历史交易日目录参数，也不支持以回放状态替代正常目录查询。

### 期权目录诊断与已核实案例

按以下顺序排查，不以试错 key 数量替代目录查询：

1. 默认 `instrument-list` 只有期货品种和股票，不包含期权。即使返回“143 个期货品种＋8205 只股票＝8348 条”，也不能推断 QDC 期权为 0。
2. 固定实际 root 和客户端 PID，先读 CLI `version` 与服务端 `status` 的独立期权能力，再调用 `instrument-list --asset-type option`，按需传交易所、品种和月份。使用 `contract-catalog.ps1 -Action Resolve -AssetType option -Query <用户名称> -ClientPid <PID>`，或以 `-Exchange ZCE -Commodity SR -Month 701 -CallPut C -StrikePrice 5700` 明确条件；月份保持目录原值，不能套用期货月份规则。
3. 合约 key 必须精确取自期权目录，可能采用 `交易所 品种|月份|C或P|行权价` 格式，不能套用 `交易所 品种 月份` 期货三段式。不要尝试一串变体后就宣称行情缺失；已有正确 key 时直接按授权执行取数。
4. 能力明确缺失时才报告版本不支持。如果 status 已声明 `option_catalog_implemented=true`、`option_catalog_version=1`，但目录仍报 `OPTION_CATALOG_UNSUPPORTED`，记录为程序能力校验矛盾；不要归因于 QDC 没有期权。已确认的旧版缺陷：JsonCpp 将小整数解析为 intValue，新增代码仅用 `isUInt()` 校验版本号及分页字段，导致误拒绝。须更新包含整数兼容修复的 PlfCli 和 EJClient；Skill 不自行编译，不循环重试，也不自动改用底层 IPC 绕过正常入口。
5. 专用目录成功但没有匹配项时，只报告“当前挂牌期权目录未找到”，不得推广成“QDC 未下发期权”“没有商品期权”或“需要单独开通期权行情”。结合完整筛选条件、正常/回放状态和当前挂牌范围继续判断；若确需人工核对，只请求必要的合约信息。未经用户明确要求，不改用标的期货或其他期权作替代。

2026-10-27 已在 `D:\Release` 的客户端核实：白糖专用目录有 172 个期权；
“白糖701C5700”的真实 key 是 `ZCE SR|701|C|5700`，标的为 `ZCE SR 701`。
使用该 key 调用 `history`，周期 1d、交易日期 20261001..20261026，成功得到 13 根，任务清理成功。
这是该次环境和区间的取数证据，不能当作当前固定合约清单，也不能推广为分钟线、指标或回测均已验证。
取数仍遵守仅在内存解析、不保存或展示具体 K 线的限制。

## 套利合约

用户明确查询套利/组合/价差合约时，使用 `scripts/contract-catalog.ps1 -Action Resolve -AssetType arbitrage`。
`-Query` 传入用户明确给出的完整 key（如 `DCE a2701&a2705`）或目录中的精确名称；
可选 `-ClientPid` 锁定目标客户端。套利分支不接受 `-Exchange/-Commodity/-Month/-CallPut/-StrikePrice`。

按需读取 `instrument-list --asset-type arbitrage`，不写入每日期货/股票缓存；
套利目录读的是客户端已加载合约，随时可查且无快照限制，因此**不做缓存**——
会话中加载/卸载合约会让清单变化，缓存反而会返回过时的 `not_found`。
先核验 CLI `version` 与客户端 `status` 的 `arbitrage_catalog_implemented == true`、
`arbitrage_catalog_version == 1`。能力不足时停止，不降级成普通期货查询。

套利目录 scope 为 `loaded_contracts`，仅含当前客户端已加载的四个板块
（`SP_DCE / SP_ZCE / SP_SHFE / SP_GFEX`）。某板块为空不等于接口故障。
当前目录约 2060 条，无需分页参数；加 `--limit` 会报参数错误。

套利 key 是价差合约，形如 `ZCE SR&SR 611&701`、`DCE a2701&a2705`，中间用 `&` 连接。
不能当作期货三段式使用，不得拆解两腿、拼接月份或套用期货归一化规则。

仅唯一命中才使用返回的完整 key；多命中展示候选让用户选择。完整套利 key 原样传入
`history` / `run`，不得拆解两腿、拼接月份或套用期货归一化规则。

**取数注意：** 套利目录的 `loaded_contracts` 只表示组合已载入合约表，**不代表本地有历史行情**。
取到 `NO_HISTORY_DATA` 就是**该组合不活跃、本地没有对应行情**，按此结论汇报：不当作接口故障，
也不推断成目录错误或 QDC 缺少套利行情。

判为不可用后换一个组合，但要说明换成哪个并取得用户同意，不批量遍历候选盲试，
也不靠扩大区间、改周期、拆两腿去“试出”数据。

实测（2026-11-06，`D:\Release`，日线 20260901–20261106）：`ZCE SR&SR 701&703` 有 43 根；
`DCE A&A 2609&2701`、`DCE M&M 2609&2701` 均返回 `NO_HISTORY_DATA`。该记录只是当次证据，
不代表这些组合永久不可用，也不代表其他大商所组合都没有行情。

**套利查询不能使用默认目录作否定依据。** 不带 `--asset-type arbitrage` 的 `instrument-list`
只返回期货品种和股票，不包含套利合约。

调用约定：
```powershell
# $Query 来自用户明确指定的名称/完整 key，或实际目录候选；不拼接合约。
& $CatalogScript -Action Resolve -AssetType arbitrage -Query $Query -ClientPid $ClientPid
# 后续 history/run 只使用 resolved.key，并沿用 resolved.selected_pid。
```
