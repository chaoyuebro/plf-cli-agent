# 标的解析

本 Skill 只有一个标的解析入口：

```powershell
scripts\contract-catalog.ps1 -Action Resolve -Query <用户输入> -OutFile <全新临时 JSON>
```

从 `OutFile` 读取 UTF-8 JSON 后立即删除。不要依赖标准输出，也不要用管道捕获结果；
`OutFile` 必须尚不存在。

脚本每天首次使用时通过 `plf-cli instrument-list` 刷新
`usr\instrument-catalog.json`。目录中的期货两段基础 key、股票完整 `ContractID`
是唯一权威来源；`references\contracts.seed.json` 只提供期货别名，不直接产生 key。

## 解析规则

| 输入 | 结果 |
| --- | --- |
| `贵州茅台` | `SSE SHA 600519` |
| `SSE SHA 600519` | 原样返回完整股票 `ContractID` |
| `600519.SH` | `not_found`，不兼容股票显示代码 |
| `苹果指数` | `ZCE AP IDX` |
| `苹果主连` / `苹果主力` / `苹果连续` | `ZCE AP MI` |
| `苹果2610` | `ZCE AP 610` |
| `苹果611` | `ZCE AP 611` |
| `塑料2611` | `DCE L 2611` |
| `ZCE AP` | `need_contract`，询问指数、主连或具体月份 |
| `ZCE AP IDX` / `ZCE AP MI` | 返回完整三段式 key |
| `ZCE AP 2610` | 归一化为 `ZCE AP 610` |

自然语言月份必须由用户明确给出。郑商所 `ZCE` 接受三位或四位，四位输入删除首位；
其他交易所使用四位年月。已经是完整三段式 key 时规则相同。
不得从当前日期、主力月份或候选列表猜测月份。

### 外盘约束

内盘交易所列表定义在 `contracts.seed.json` 的 `domesticExchanges` 字段；
不在此列表中的交易所均属外盘。

外盘期货品种**只有主连 (MI)**，没有指数 (IDX) 和具体月份合约：

| 输入 | 结果 |
| --- | --- |
| `CME CL` | `need_contract`，候选仅 MI |
| `CME CL MI` / `原油主连`（外盘） | `resolved` |
| `CME CL IDX` | `not_found`，code=`FOREIGN_NO_IDX`，候选 MI |
| `CME CL 2601` | `not_found`，code=`FOREIGN_NO_MONTH`，候选 MI |

脚本对三段式 key、Leg 后缀、四位月份和短月份四条路径均做了外盘拦截。

## 状态处理

- `resolved`：唯一可运行 key，才能传给 `--contract`。
- `need_contract`：只识别到期货品种；内盘询问指数、主连或月份，外盘候选仅 MI，不得代选。
- `ambiguous`：展示 `candidates` 让用户选择。
- `not_found`：报告未找到，不试造 key。
- `error`：报告目录刷新或安装目录错误。

只有两段的期货基础 key 永远不能返回 `resolved`。别名表只帮助定位当天目录中的品种行：
例如“螺纹”定位到 `SHFE RB` 后返回 `need_contract`，由用户继续指定指数、主连或月份；
目录没有唯一对应行时返回未找到。

## 数据和维护

- `usr\instrument-catalog.json`：各副本私有，每个**交易日**和安装目录刷新一次
  （交易日 21:00 起算，到次日 15:00，周末归下周一；不建模公共假日）。
- `usr\option-cache.json`：期权解析结果缓存，同一交易日同一组条件只建一次快照；
  条目含 `key`/`name`/`expiry_date`，过期合约不返回，`-Force` 可强制复核。
- `references\contracts.seed.json`：共享的期货别名和类型词，随 Skill 同步。
- 不读取 `all_contract.dat`、`hot_contract_list.dat`，也不维护额外学习缓存。
- 修改解析逻辑后至少验证：股票中文名、完整股票 key、股票旧显示代码、期货两段 key、
  指数、主连、ZCE 三位/四位月份、非 ZCE 四位月份、完整三段式和未知名称。

## 盘立方指数解析

显式查询使用 contract-catalog.ps1 -Action Resolve -AssetType index -Query <显示名或完整 key>，
可带 -ClientPid。若省略 -Action 或使用 -Action Ensure，返回 INVALID_INSTRUMENT_REQUEST、退出 10，
提示为 Explicit index resolution requires -Action Resolve.。显式指数请求不接受
-Exchange、-Commodity、-Month、-CallPut、-StrikePrice。“确保目录”命令仍用于默认目录。

自动模式只对完整三段式 EJIA key、以「指数」结尾或以「盘立方」开头的名称查询指数目录。
脚本比较完整 key 时折叠空白、忽略大小写，并原样返回目录里的规范 key。
名称先按原文精确匹配，再尝试去掉末尾一个「指数」。同名多条时返回候选。
自定义 IndexName 后，自动模式预筛之外的显示名可用显式模式查询。

显式模式直接返回目录错误。自动模式中，目录未命中的普通名称继续既有解析，例如「螺纹钢指数」
仍可解析为期货 IDX。完整 EJIA key 在非空目录中未命中返回 INDEX_NOT_IN_LOADED_CATALOG。
指数目录不可用与合约未命中的错误码不同，见[指数目录命令](instrument-commands.md#盘立方指数目录)。

## 套利合约解析

套利解析使用显式 `-AssetType arbitrage`，与期货/股票/期权路径完全独立：

```powershell
scripts\contract-catalog.ps1 -Action Resolve -AssetType arbitrage -Query <完整key或精确名称> -OutFile <全新临时 JSON>
```

| 输入 | 结果 |
| --- | --- |
| `DCE a2701&a2705` | 精确匹配目录中的 key，返回 `resolved` |
| `豆一2701&豆一2705` | 精确匹配目录中的名称，返回 `resolved` |
| 空 Query | 返回 `candidates`，展示当前已加载套利目录 |
| 未知 key | `not_found`，仅检查了已加载目录 |

套利分支不进入每日期货/股票缓存，也不与期权筛选参数混用。
完整 key 字节原样保留，不得拆解两腿或自行拼接。

### 套利组合在目录里不等于有行情

套利目录的 `scope` 是 `loaded_contracts`，只说明这些组合已被客户端载入合约表，**不保证本地有历史行情**。
同一批目录条目用 `history` 取数时会出现两种终态：

| 终态 | 含义 | 处理 |
| --- | --- | --- |
| `success=true`，`bar_count>0` | 该组合活跃，本地有该区间行情 | 正常使用 |
| `NO_HISTORY_DATA`（退出码 34） | 该组合**不活跃**，本地没有对应行情 | 判为不可用，直接换组合，不补区间、不改周期、不改两腿 |

`NO_HISTORY_DATA` 针对套利组合时按“不活跃”理解和汇报，**不得**推断成目录错误、QDC 缺少套利行情，
也不得为了试出数据去批量遍历 `candidates` 盲试 key。需要换组合时先按品种和月份说明要换哪一个，
取得用户同意后再取一次。

2026-11-06 在 `D:\Release` 实测：`ZCE SR&SR 701&703` 有日线（20260901–20261106 共 43 根）；
`DCE A&A 2609&2701`、`DCE M&M 2609&2701` 均为 `NO_HISTORY_DATA`。目录当时共 2060 条组合。
该记录只是当次证据，不代表这些组合永久不可用，也不代表其他大商所组合都没有行情。
