---
name: plf-cli-agent
description: 使用盘立方 CLI 在 K 线图上画支撑压力线、趋势线和指定线段，编写、编译和加载公式，运行策略回测，查询历史行情、指标值与持仓，解析合约，管理皮肤、预警和后台执行器。首次使用自动发现盘立方安装目录。
---

# 盘立方 CLI

使用当前运行中的盘立方客户端进行智策画线，编写、注册和加载公式，执行回测，读取行情、指标和持仓，管理皮肤、预警及后台执行器。

## 启动和客户端身份

1. 在 PowerShell 中点调用本副本的 [paths.ps1](paths.ps1)。核对 `RootConfirmed`、`CliFound`、`RootReady`。用户明确给目录时直接用 `scripts/plf-root.ps1 -Action set` 校验并保存；已有有效确认目录直接复用；首次无有效配置时走 `-Action discover`。发现结果、目录变更、固定确认文案及失败处置见[安装目录](references/root-config.md)。
2. 每个连接客户端的 CLI 调用带已确认的 `$RootArgs`。用 `status` 选定并核对实际安装目录和客户端 `data.selected_pid`，后续固定使用同一 `--pid`。只有无法唯一识别或身份校验失败时才请用户选择。能力、权限、冷启动和 Windows 调用约定见[通用调用](references/cli-runtime.md)。
3. 业务 IPC 若返回 `PERMISSION_DENIED`，立即停止，不换 PID、账号或目录绕过。注册、加载和后台运行均按实际响应报告。提示文案及磁盘已注册、运行时被拒等分支见[权限处理](references/cli-runtime.md#账号权限拒绝)。

## 按任务读参考

| 用户任务 | 入口与取用说明 |
| --- | --- |
| 写、改或编译公式 | [公式编写与注册](references/compile.md)。先读[语法红线](references/formula-functions.md#语法红线)，按需查函数签名和[策略](references/examples-strategies.md)、[指标](references/examples-indicators.md)案例。 |
| 查询当前合约、周期或窗格状态 | [当前窗格查询](references/chart-draw.md#当前窗格只读查询)。用 `chart-current` 只读查询。当前图画线前必须先查询，无需截图。 |
| 在 K 线主图画支撑、压力、趋势线或指定坐标的线 | [智策画线](references/chart-draw.md)。用 `chart-draw` 添加原生画线，按请求 ID 核对新增和跳过结果。 |
| 把已注册策略挂到指定合约图 | [图表加载](references/chart-load.md)。新公式先成功注册，再用响应里的实际注册名和原 PID 加载。 |
| 新建分屏工作区并逐格加载已注册策略 | [分屏工作区加载](references/workspace-load.md)。按布局新建标签页，一格一份已注册公式。 |
| 单次回测或多轮调参 | [回测](references/backtest.md)。每轮一组参数，先验证 `doctor.data.ready_for_backtest`。 |
| 画资金曲线 | [资金曲线](references/equity-curve.md)。用真实权益序列和 `scripts/verify_render.js`，按专节交付。 |
| 取历史 K 线 / 指标值 | [历史取数](references/history-data.md)。包括双方能力、周期、额度、响应校验和清理。 |
| 解析合约或查指数、期权、套利 | [合约解析](references/contract-resolution.md)、[目录接口](references/instrument-catalog.md)、[命令细节](references/instrument-commands.md)。 |
| 查当前账户持仓 | [持仓](references/positions.md)。直接读取现有窗口选中的账户，按请求导出。 |
| 查、改或切换皮肤 | [皮肤](references/skin.md)。包括十字光标和客户端截图。 |
| 添加行情预警或指标预警 | [预警](references/alerts.md)。按预警类型选择 `quote-alert-add` 或 `alert-add`。 |
| 添加、启动、查询或停止后台策略 | [后台执行器](references/executor.md)。添加默认不启动，写操作按原操作 ID 对账。 |
| 验证公式编译闭环 | [纯 CLI 编译循环测试](references/test-method.md)。 |

## 授权和实际执行

- 按用户明确请求选业务入口。只取数、读状态或解释时保持对应的只读范围。针对已注册公式的图表、预警或执行器操作，只执行用户指定的动作；未经明确授权不重新编译、回测、启动、停止、删除或替换。
- 用户要求生成、编译、测试或修复公式时，在工作目录实际写入或修改同一 `.fml`，实调 `compile` 并验证注册。只有明确要求回测时才实际提交 `run`；单轮读完报告后结束，用户明确要求优化才进入多轮。指定优化 N 轮时，按基准 1 轮加 N 轮执行，或遵从用户另定的口径。禁止 `optimize`、`--grid` 和未经授权的追加验证轮。
- 多轮参数只通过 `--params` 临时覆盖。用户明确要求固化前保持源码默认值。若已越权，先如实告知并等待用户决定；优化过程中若已更改默认值，按约定恢复用户原版并重新编译。
- 除终态数据清理的明确例外，回测只走 `run`，不自行编排底层作业。写操作结果未知时优先对账原操作；已知任务的清理范围和重启判据按各专节执行。
- 用户只问方案、解释或明确要求不执行时，交付文字。`plf-cli compile` 仅用于已授权的公式闭环，项目 C++ 编译仍遵守工作区指示。

## 文件与输出边界

- 运行时只读本技能资料、用户明确点名或附带的单个 `.fml`、当前工作公式和 CLI 响应。公式语法以本技能为依据。安装目录发现由 `plf-root.ps1` 执行；其余业务不扫描工作区或安装目录，不读安装目录的公式、编辑器或引擎源码、历史配置和合约数据文件。缺少技能资源时报出实际路径。
- 只写本技能的工作公式、合约缓存、本轮临时非行情 JSON 或用户明确要求的报告和图表。安装目录配置只能用 `plf-root.ps1` 写，不直接编辑安装版源码、DLL 或 `usr/_user_meta.json`。清理本轮明确创建的中间文件，并确认已清除；工作公式和正式交付不属于中间文件。
- `history`、`indicator` 的逐根行情只在同一次调用中捕获并解析 stdout，不传 `--out`，不落盘、导出、展示、抽样或回显。用户请求具体 K 线数据时，固定回复“具体 K 线数据仅供 agent 内部分析，不支持保存或展示。”和该请求无关的操作保持原授权边界。额度拒绝和未知结果按[取数额度](references/history-data.md#历史行情与指标取数额度)处理。
- 业务调用用 PowerShell 参数数组，读取 UTF-8 JSON 结构化字段判断结果。每次命令需要落盘时使用新输出路径；`compile` 和 `run` 将调用与解析分两次执行。详见[Windows 调用](references/cli-runtime.md#windows-命令执行约束)。
- 用户未要求可视化时，输出文字结果。资金曲线使用本技能绘图及交付规范，锚文本保留完整品种及合约名。用户明确要求保留的正式报告须另外保存到工作区或指定目录；交付使用这份副本。公式编译成功默认简洁报告结果，只有用户明确要求查看或下载时才提供源码。
