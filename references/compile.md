# 公式编写与注册

## 主图与副图指标生成

`compile` 和 `run` 支持 `--chart main|sub`，仅用于 `--editor ejia`。
生成或修改指标时，按以下顺序确定主副图：

1. **用户明确指定时以用户为准。** “主图/叠加主图”对应 `--chart main`，
   “副图/独立窗口”对应 `--chart sub`，不再用自动判断覆盖用户选择。
2. **用户未指定时，按指标实际用途及绘图输出自动判断。** 与价格共用坐标、叠加在 K 线上的
   均线、布林带、价格通道和买卖点标记等选主图；需要独立量纲或坐标的动量、振荡、成交量等
   指标（如常规 MACD、RSI、KDJ、成交量柱）选副图。结合用户描述、公式输出和已有实现判断，
   名称只作线索；自定义变体、混合价格与振荡输出或用途不清时，不强行套用名称分类。
3. **无法可靠判断时，询问一次用户主图还是副图，并说明“未回复将默认主图”。** 使用非阻塞
   选择问题，先继续与显示位置无关的工作；在提交依赖该选择的编译前，给予合理回复时间
   （简单二选一至少 60 秒）。期间收到明确选择就采用；仍未回复则默认主图继续，简短说明
   已采用主图。此默认仅适用于显示位置偏好，不代表其他授权或缺失信息也可默认处理。

自动判断为副图时传 `--chart sub`；自动判断为主图或询问未获回复而默认主图时，不传
`--chart`，并且不向编辑器追加 `/chart`，以保留旧版 EjiaEditor 的默认主图兼容性。
用户明确指定主图时传 `--chart main`。选定后，在同一公式的错误修复和重编译过程中保持该
选择；用户后来明确指定不同位置时，以新的明确选择为准。
显式传入 `--chart`（包括自动判定的 `sub`）需要更新后的编辑器；旧编辑器拒绝选项时明确
报告失败，不得擅自改成主图或将失败当作生成成功。

CLI `version` 的 `compile_chart_implemented=true` 表示 CLI 支持此参数；该字段不保证已安装的
编辑器也已更新，仍须核验实际编译结果。编译结果的 `chart` 为 `main` 或 `sub`，`run` 中位于
`data.compile.chart`。成功时 DLL 的主副图标记与 `sysfml.dat` 的 `<ismain>` 一致。
`--replace-existing` 同步更新目标记录的类型；沿用旧指标的既有用途和输出作为判断依据，
仍遵循用户指定优先及无法判断时询问的规则。CLI 本身未收到 `--chart` 时仍按主图处理。
旧记录缺失或损坏 `<ismain>` 时注册明确失败，不静默跳过。公式生成后由用户在图表中加载，
本选项不自动打开图表或加载副图。`optimize` 不接受 `--chart`。

## 生成源码

先核对 [公式语法红线](formula-functions.md#语法红线) 和 [副图量级](formula-functions.md#副图量级)。新公式使用块式条件、`&&` 和先声明后使用的变量。同一副图共享纵轴，绘图输出的量级应接近。

生成或修改指标时，先按[主图与副图指标生成](compile.md#主图与副图指标生成)
确定显示位置：用户明确指定优先；未指定时按实际用途和输出判断；无法可靠判断时询问用户，
给予合理回复时间，仍未回复则默认主图并继续。不得因为没有明确指定就跳过自动判断。

1. 先读[语法红线](formula-functions.md#语法红线)，按需用[函数表](formula-functions.md)核对用到的签名。
2. 用户给出策略规则时，先查[策略案例库](examples-strategies.md)与
   [指标案例库](examples-indicators.md)，挑结构最接近的真实源码作骨架改造；
   两个案例库里没有覆盖的结构再自行按函数表编写。写入 `usr\work-formulas\<英文简称>.fml`。
   用户明确给出旧公式时，修改该公式的工作副本，不修改 EJClient 安装副本。
3. 用户只要求演示但没有给出策略规则时，优先取案例库中的**无副作用指标**（只画线、不下单、
   不弹窗，见指标案例库第 1、2、4、5、6 类），复制 Skill 的成功模板到工作目录并生成唯一名称
   `AgentFormula_yyyyMMdd_HHmmss`。
4. 工作源码保存为 UTF-8，调用 CLI 时使用 `--source-encoding utf8`。只有用户明确给出的源文件确认为 CP936 时才传 `cp936`。
5. 新建公式时同时确定两个名称：
   - 内部简称：1–64 位 ASCII 字母、数字或下划线，不能以数字开头，例如 `TrendBreakout`；它必须与文件名和 CLI `--name` 完全一致。
   - 显示名称：固定写成 `中文名称(英文简称)`，例如 `趋势突破(TrendBreakout)`，并通过 CLI `--display-name` 传递。英文半角括号 `()` 和中文全角括号 `（）` 均受接口支持，本 Skill 默认使用英文半角括号。
   - CLI 会在编译前检查公式注册表、源码和 DLL。简称重名时自动选择 `_2`、`_3` 等第一个可用名称，并同步更新显示名称括号内的英文简称；禁止把自动改名误判为失败。
   - 每轮响应后以 `data.name` 和 `data.display_name` 作为最终身份。若 `data.name_auto_renamed == true`，立即把当前工作源码的文件名和头部名称同步为最终身份，后续修复轮次固定使用该最终名称。
   - 只有用户明确要求修改已存在的旧公式时才传 `--replace-existing`；新建公式和普通演示禁止传该参数。
6. 每个 Ejia 公式必须填写头部名称信息，不能保留模板占位符：

```text
// 简称:TrendBreakout
// 名称:趋势突破(TrendBreakout)
```

   - `简称` 使用简短 ASCII 英文名，并与 `.fml` 文件名、CLI `--name` 和内部公式名完全一致。
   - `名称` 与 CLI `--display-name` 完全一致，默认采用 `中文名称(英文简称)`。
   - EJClient 最终显示该 `--display-name`，不能再次自动附加英文简称。
   - 自动演示公式也必须先把成功模板里的 `FORMULA_SHORT_NAME` 和 `FORMULA_DISPLAY_NAME` 替换掉，再调用 CLI。

## 编译调用

使用上一节的 PowerShell 参数数组形式调用；每轮只替换 `$Output`，
`$Name` 与 `$DisplayName` 保持不变。

只要 `status` 返回唯一有效的 `data.selected_pid`，首次 `status` 就可不传 `--pid`，不受当前 EJClient 进程总数影响；取得该值后，`doctor` 和每次 `compile` 都固定传该 PID。

`--out` 必须是尚不存在的 `.json` 路径。`status`、`doctor` 和每轮 `compile` 都创建新的输出文件，不能覆盖或误读上一轮结果。
解析完成后删除该 JSON；不得删除工作 `.fml`、已注册 `.fml` 或 DLL。

## 编译失败字段

```text
error.code == "COMPILE_FAILED"
data.editor_result.ok == false
data.editor_result.errors[].phase
data.editor_result.errors[].row
data.editor_result.errors[].col
data.editor_result.errors[].msg
data.editor_result.cl_out
```

CLI 退出码 20 表示公式生成、解析、编译或链接失败。Agent 必须使用结构化 `errors[]` 修复工作源码并继续，而不是只把 `cl_out` 原样交给用户。

## 编译成功字段

```text
data.source_encoding
data.editor_source_encoding
data.source_staged
data.template_metadata_filled
data.editor_exit_code
data.install_root
data.editor_result.ok
data.editor_result.stage
data.editor_result.name
data.requested_name
data.requested_display_name
data.name
data.display_name
data.name_auto_renamed
data.replace_existing
data.editor_result.sha256
data.strategy_registered
data.disk_registered
data.runtime_registered
data.strategy_source
data.editor_restart_required
```

成功注册必须同时满足退出码 0、`strategy_registered=true`、
`disk_registered=true`、`runtime_registered=true`、
`editor_restart_required=false`，并取得 64 位 DLL SHA256。磁盘注册成功但运行时注册失败时，
CLI 必须返回非零退出码；Agent 应报告环境/刷新错误，不能把它误报为完整成功。

`--name` 是不含括号的 ASCII 内部简称；`--display-name` 是界面名称，默认采用
`中文名称(英文简称)`。接口同时接受英文半角括号 `()` 和中文全角括号 `（）`。

默认编译会检查 `sysfml.dat`、`fmlGroup.xml`、发布源码和 DLL。请求简称已存在时，
CLI 自动选择 `_2`、`_3` 等第一个可用后缀，并同步改写显示名称中的英文简称。
Agent 必须以响应中的 `data.name`、`data.display_name` 为最终身份；
`data.name_auto_renamed == true` 是正常成功路径。只有用户明确要求修改旧公式时才传
`--replace-existing`，该模式保留原简称及原分组。

## 编译错误诊断

### 可修复的公式错误

当退出码为 20 且 `error.code == "COMPILE_FAILED"`：

1. 立即在 commentary 中回报本轮错误摘要，包括 `phase/row/col/msg`；这是中间进度，不结束任务。
2. 读取 `data.editor_result.errors[]` 和必要的 `cl_out`，定位当前工作源码。
3. 只根据明确诊断和 Skill 函数表修改同一个 `.fml`。
4. 使用同一个公式名、一个新的输出 JSON 路径再次执行 `plf-cli compile`。
5. 最多自动修复 5 轮。

不得因为第一轮编译失败就停在文字说明，也不得新建一串不同名称的公式躲避错误。

### 不可继续的错误

以下情况立即停止并报告，不修改公式掩盖环境问题：

- 管道不可达、客户端身份改变，或 CLI 返回 `SERVER_IDENTITY_FAILED`（退出码 70，通常意味着 `--root` 指向的目录里没有正在运行的 EJClient）。
- `ready_for_compile != true`。
- `STRATEGY_REGISTRY_BUSY`、安装文件缺失、输出协议无效或输出目录不可写。
- 连续 5 轮仍为 `COMPILE_FAILED`。

## 编译门禁

连接并确认 EJClient 后检查 `doctor.data.ready_for_compile == true`。即使 `doctor` 退出 11 或 31，也以该字段判断。公式编译无需行情连接或回测引擎，运行时注册仍要求账号权限。
