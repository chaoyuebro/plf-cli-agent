# 通用调用和响应

## 安装目录与身份校验

首次加载且没有用户给出的目录或本副本有效配置时，按[安装目录发现](root-config.md)自动搜索本机。
找到且确认成功后仅显示“当前盘立方安装目录：`<实际目录>`。”和“如需更改安装目录，请直接在对话框输入新的目录。”，不展示进程、连接/引擎状态或功能可用清单。唯一有效候选可直接保存；多份无法唯一选择时列出供用户选择。
未找到时说明未找到并请用户手动输入。文档示例或 Skill 所在目录不是安装证据；
后续使用已保存配置，不因一次 IPC/权限失败重新全盘搜索或更换安装目录。

`--root` 是盘立方安装目录，所有命令都支持；本 Skill 的每次调用都要带上它，
取值来自 `paths.ps1` 的 `$RootArgs`（即 `@('--root', $Root)`），
必须在子命令之后插入；使用 `--out` 时放在它之前，且与 `--root` 的值分成两个独立数组元素：

```powershell
$CliArguments = @('compile', '--source', $Source) + $RootArgs + @('--out', $Output)
```

CLI 用 `--root` 校验 IPC 命名管道的归属方就是该安装目录的 EJClient。实测行为：

```text
--root 正确且该目录的 EJClient 在运行   → exit 0，data.install_root == $Root
--root 指向不存在的目录                 → exit 70，SERVER_IDENTITY_FAILED
--root 指向另一个存在的安装目录         → exit 70，SERVER_IDENTITY_FAILED
不传 --root                             → 默认按 plf-cli.exe 自身所在目录推断
```

`SERVER_IDENTITY_FAILED` 的含义是“管道归属方不是预期的 EJClient 安装”，不是公式错误：
此时先核对 `$Root`（是否已由用户确认、是否等于用户安装盘立方的那个目录），
按 [首次加载确认安装目录](root-config.md) 处理——若客户端其实在别处，请用户直接给出路径后
`set` 覆盖配置，**不代为查找**；不要改公式继续重试。

成功的 `status` / `compile` 响应都带 `data.install_root`，它是本次校验通过的安装目录，
必须与 `$Root` 一致。

## Windows 命令执行约束

- 本机 Bash 缺少 `ls`、`dirname` 等 coreutils，调用会退出 127；本 Skill 全程使用 PowerShell，不降级到 Bash。
- `history` / `indicator` 仅在内存中直接捕获 UTF-8 标准输出并在同一次调用内解析，不传 `--out`，详见历史 K 线取数与历史指标值输出。
  其他命令每次传一个尚不存在的 `--out` JSON 路径，该文件是其响应的权威来源；标准输出仅作辅助。
- 可执行文件和参数必须分离。中文显示名先放入变量，再作为参数数组中的一个完整元素传递：

运行前，先用文件编辑能力创建 UTF-8 编码的 `$DisplayNameFile`，内容例如
`布林带策略(BollingerBand)`；不要在无 BOM 的 PowerShell 5.1 脚本里直接写这段中文。

```powershell
# Create DisplayNameFile as UTF-8 before running this ASCII-only script.
$DisplayName = [IO.File]::ReadAllText(
  $DisplayNameFile, [Text.Encoding]::UTF8
).Trim()
$Arguments = @(
  'compile',
  '--source', $Source,
  '--name', $Name,
  '--display-name', $DisplayName,
  '--source-encoding', 'utf8',
  '--editor', 'ejia',
  '--pid', [string]$ClientPid
) + $RootArgs + @('--out', $Output)
& $Cli @Arguments
try {
  $Result = Get-Content -Raw -Encoding UTF8 $Output | ConvertFrom-Json
} finally {
  foreach ($Path in @($Output, $DisplayNameFile)) {
    if ([IO.File]::Exists($Path)) {
      [IO.File]::Delete($Path)
    }
  }
}
```

- 对使用 `--out` 的命令，本机执行器可能吞掉 PowerShell 子进程标准输出；调用后读取本次响应文件。
  `history` / `indicator` 按专节在进程内直接捕获、解析 stdout，不把执行器回显当作数据源，也不自动落盘重试。
- PowerShell 5.1 读取响应 JSON 文件时必须显式使用 `Get-Content -Raw -Encoding UTF8`。省略 `-Encoding UTF8` 可能只让中文 `data.display_name` 显示成乱码；JSON 文件本身仍可能完全正确，不能据此误判为 CLI 写错显示名或重新注册公式。
- 不得在 `& $Cli @Arguments` 后添加 `| Out-Null`、重定向到管道或其他 PowerShell 管道操作。本机实测带管道时 `$LASTEXITCODE` 会错误地变成 70，而 JSON `exit_code` 仍为真实的 0。
- JSON 内的 `success`、`exit_code` 和结构化字段是唯一判定依据；不得使用 `$LASTEXITCODE`，也不得只凭执行器显示的退出码作成功判断。
- 不得把含中文公式名的整条命令拼成一个 shell 字符串，避免管道、引号、代码页或 shell 转义改变 `--display-name`。
- JSON 读取、解析并保存为内存对象后，立即用 `[System.IO.File]::Delete()` 删除对应中间文件；显示名辅助文件、探测脚本及 `_plf_*`/`_probe*` 文件也在使用后直接删除。错误结果同样清理，不保留到下一轮。本机 `Remove-Item` 会被 safe-delete 包装器拦截并抛出 `trash-failed / Some operations were aborted`，不得再用它清理；`Remove-Item -LiteralPath @($a,$b)` 这类多路径数组写法更会**静默失效**（加了 `-ErrorAction SilentlyContinue` 也不报错），把 `--out` JSON 残留在临时目录。收尾统一做法：`Get-ChildItem -LiteralPath $env:TEMP -Filter '_plf*' -File` 枚举后对每个路径调用 `[IO.File]::Delete()`，并再枚举一次确认剩余为 0。删除前必须确认目标就是本轮创建的明确文件路径。

## 通用响应

```text
schema
success
exit_code
stage
duration_ms
error.code
error.message
data
```

只使用 JSON 的 `success`、`exit_code` 和对应结构化字段判断调用结果。

## 账号权限拒绝

当前账号需要独立的 `plf_gn_cli` 功能授权才能调用业务 IPC。`status` 是诊断豁免请求，
其成功及 `doctor` 的文件/能力就绪结果都不能证明权限已开通。无需为此增加单独预检。

解析 JSON 时优先检查 `error.code == "PERMISSION_DENIED"`，服务端返回 `retryable=false`。
下表描述权限拒绝时的 CLI JSON `exit_code`，不用于替代错误码判断：

| 路径 | exit_code |
| --- | --- |
| `compile` 运行时注册 | 32 |
| `history`、`indicator`、`run` 提交阶段、`history-submit`、`backtest-submit` | 32 |
| 通用 `job-status` / `job-wait` / `job-cancel` / `job-delete` | 32 |
| `executor-*` | 32 |
| `alert-*` | 32 |
| `run` 内部等待阶段的 `job.status` | 34 |

权限拒绝时立即停止业务调用；不能修公式、调参数、换安装目录、换 PID、反复发请求或请求重启来规避。
权限不足时对用户提示：“当前账号没有盘立方智策权限，请前往[盘立方会员](https://www.ejia7.net/ngpip/web/client-web/member/pc/index.html#/package)或联系你的客服获取权限。”
必须保留上述可点击的会员链接。若公式已写好但运行时注册被拒，先写“<用户所需策略名称>公式已写好，但运行时注册被拒。”，
再接会员/客服提示；不得宣称已加载，也不附加路径、参数或编译注册预告。
下面的产物与任务状态说明只用于内部判断。授权恢复、刷新账号权限且用户要求继续后才恢复调用。

`compile` 在本地编译和磁盘注册后才请求运行时注册。因此权限拒绝时可能已有
`disk_registered=true`、`runtime_registered=false`；保留工作源码和已有产物，不宣称已加载，
也不要为了“清理失败”自行删除安装目录产物或生成 `_2` 等新公式。

`run` 内部等待被拒时，现有 CLI 会自行尝试一次 `job.cancel`；若授权仍未恢复，它也会被拒。
这不代表已受理任务已停止，Agent 不追加取消/删除重试，也不提交第二个回测。
若报告已返回、随后清理被拒，保留真实报告，并停止自动补删及下一轮回测。

`contract-catalog.ps1` 在刷新 `instrument-list` 时以 `code=PERMISSION_DENIED`、
`retryable=false` 保留该错误；不能将它误判为“没有该标的”或自行换合约。

## 启动与调用速查

- 客户端由用户启动。刚启动且 `status` 返回 `IPC_UNREACHABLE` 时，等待后仅重试一次 `status`。业务写操作结果未知时按原操作对账。
- `compile` / `run` 的调用和 UTF-8 JSON 解析必须分两次执行。后续 PID 变量使用 `$ClientPid`。按 JSON 的 `error.code`、`success`、`exit_code` 和业务字段判断结果。参数校验失败可能只输出 stdout JSON，`--out` 缺失时先检查本次调用的内存捕获。
- 只清理本轮明确创建的临时路径，逐个删除并复验。行情响应按取数专节仅在内存中解析。

## 命令签名速查

本 Skill 只使用以下命令：

```text
plf-cli version [--out <new-output.json>]
plf-cli help [--out <new-output.json>]
plf-cli status [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli doctor [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli instrument-list [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli instrument-list --asset-type option [--exchange <exchange>] [--commodity <code>]
    [--month <month>] [--offset <N>] [--limit <1..500>] [--snapshot <token>]
    [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli positions [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli skin-list [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli skin-get [--name <name>] [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli skin-apply --name <name> [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli skin-create --name <name> [--base <name>] --colors <key=#RRGGBB,...> [--kline-width wide|narrow] [--no-apply]
    [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli skin-update --name <name> [--colors <key=#RRGGBB,...>] [--kline-width wide|narrow] [--apply]
    [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli history --contract <contract> --period <规范分钟周期|1d|1w|1mo>
    --start <yyyymmdd> --end <yyyymmdd>
    [--timeout <1..600>] [--root <install-root>] [--pid <pid>]
plf-cli indicator --formula <registered-name> --contract <contract>
    --period <规范分钟周期|1d|1w|1mo> --start <yyyymmdd> --end <yyyymmdd>
    [--params Name=Value,...] [--timeout <1..600>]
    [--root <install-root>] [--pid <pid>]
plf-cli compile --source <source.fml> --name <internal-name>
    --display-name <display-name>
    [--source-encoding utf8|cp936]
    [--editor ejia|mylang]
    [--chart main|sub]
    [--replace-existing]
    [--root <install-root>]
    [--pid <pid>]
    [--out <new-output.json>]
plf-cli run --source <source.fml> --name <internal-name>
    --display-name <display-name>
    --contract <contract> --period <规范分钟周期|1d|1w|1mo>
    --start <yyyymmdd> --end <yyyymmdd>
    [--params Name=Value,...]
    [--fee-mode fixed|ratio]
    [--open-fee <non-negative-number>]
    [--close-fee <non-negative-number>]
    [--slippage-ticks <non-negative-number>]
    [--source-encoding utf8|cp936]
    [--editor ejia|mylang]
    [--chart main|sub]
    [--replace-existing]
    [--root <install-root>]
    [--pid <pid>]
    [--timeout <1..600>]
    [--out <new-output.json>]
plf-cli alert-info --formula <internal-name>
    [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli alert-add --formula <internal-name> --contract <contract>
    --period <周期> [--reason <触发条件>] [--params Name=Value,...] [--start]
    [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli alert-status --id <alert_id>
    [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
plf-cli alert-request-status --request <operation_id>
    [--root <install-root>] [--pid <pid>] [--out <new-output.json>]
```

禁止调用 `optimize`、`--grid`，也禁止直接编排 `backtest-submit`、`job-wait` 等底层任务命令。
本 Skill 的回测入口只有 `run`，且每次只传一个 `--params` 对象。清理例外：`run` 已取得终态报告，或 `history` / `indicator` 已取得完整数据，但
`data.cleanup.data.deleted != true` 时，可对响应中同一个已知终态 `job_id` 补调用一次 `job-delete`。
`history` / `indicator` 的 ID 位于 `data.job_id`；服务端返回 `JOB_NOT_FOUND` 表示该作业已不存在，无须重试。
不得提交新任务或自行列举、清理其他任务；权限拒绝时按账号权限拒绝规则停止业务调用。

## 公式调用辅助脚本

[`formula-cli.ps1`](../scripts/formula-cli.ps1) 封装 `compile` 和 `run` 的参数数组、同一 PID 和唯一临时 JSON 路径。此辅助脚本适用于已经选定客户端和业务参数的公式流程。其他 CLI 命令使用各自专节的调用模板。

第一条工具调用执行公式命令。`$FormulaArgs` 只包含公式业务参数，安装目录、PID 和输出路径由脚本处理。输出只有用于后续解析的路径和是否生成文件，参数校验未产生文件时另含捕获的 stdout。

```powershell
& (Join-Path $SkillRoot 'scripts/formula-cli.ps1') -Command compile -ClientPid $ClientPid -CommandArguments $FormulaArgs
```

第二条独立工具调用解析本次返回的 `$ResultPath`。在同一内存对象中完成字段提取与核验。需要导出正式报告时，先完成导出，再清理。

```powershell
$FormulaCli = Join-Path $SkillRoot 'scripts/formula-cli.ps1'
try {
    $Result = & $FormulaCli -ReadPath $ResultPath
    # Inspect the required fields here, without echoing the entire response.
} finally {
    & $FormulaCli -CleanupPath $ResultPath
}
```

只清理当前任务实际获得的脚本路径。一次调用得到结果未知时按具体命令对账，不凭文件为空直接重发。


## 已实测的踩坑与规避（PowerShell 5.1 + 本机 CLI 0.14.0）

1. **执行器脚本必须保持纯 ASCII。** PowerShell 5.1 读取**不带 BOM** 的 `.ps1` 时按系统
   ANSI 代码页解析（本机 `[Text.Encoding]::Default` 为 `gb2312`），脚本里的中文串会被解成
   乱码并原样传给 CLI，CLI 随即返回退出码 10、`error.code == "INVALID_ARGUMENT"`、
   `message == "Invalid formula name, display name or editor (ejia/mylang)."`。
   —— 这个报错**不代表公式名或显示名格式有问题**，先核对“传给进程的字符串”再动公式。
   本机实测的两种可靠做法：
   - 把中文显示名放在独立的 UTF-8 文本文件里，用
     `[IO.File]::ReadAllText($path, [Text.Encoding]::UTF8).Trim()` 读出；
   - 或在纯 ASCII 脚本里用码点拼装，例如
     `$cn = [string]([char]0x5E03) + [char]0x6797 + [char]0x5E26 + [char]0x7B56 + [char]0x7565`
     （即“布林带策略”），再 `$cn + '(BollingerBand)'`。
   自检方式：读字节确认脚本无 >127 的字节，或输出该字符串的码点（应当是 `5E03 6797 ...`）。
2. **`--opt=value` 等号形式不被支持**：`--display-name=xxx` 会直接得到退出码 10；必须把
   `--display-name` 与值作为参数数组里两个独立元素传递。
3. **不要用 `$Pid`、`$Args`、`$Input` 等 PowerShell 只读自动变量**：赋值会抛出
   “无法覆盖变量 PID，因为该变量为只读变量或常量”，探测脚本会整体中断。客户端 PID 一律叫
   `$ClientPid`。
4. **纯 ASCII + 已有中文名的情况下，`--pid` 不是必须的**：`status` 返回唯一
   `data.selected_pid` 时，不带 `--pid` 的 `compile` 同样成功，且响应里回填了同一个
   `data.selected_pid`，可据此确认客户端身份。带 `--pid` 的调用在本机也验证通过。
5. **`data.template_metadata_filled` 可以为 `false`**：它表示 CLI 无需替源码补填头部占位符
   （源码头部已手写完整），与注册成功无关，不得据此判定失败。
6. **不要把整份响应原样落盘后按行读取。** 响应 JSON 是**单行超长文本**（`compile` 成功响应
   约 3 KB 以上），按行读取的工具会在 2000 字符处截断，`data.strategy_source` 等排在末尾的
   字段直接看不到，容易被误判成“无法核验”。正确做法：`ConvertFrom-Json` 后只把需要的字段
   抽成几行简短文本再读，例如
   `$j.data.strategy_source.Length`、`$j.data.editor_result.sha256.Length`。
7. **`--out` 必须是每轮全新的路径，且必须确认上一轮的 JSON 已真的删除。** 清理静默失效时，
   残留的旧 JSON 会被下一轮当成当前结果读取（`success`、`exit_code` 往往长得一样，很难发现）；
   每轮调用前先确认目标路径不存在，收尾按上一条复验剩余为 0。调用协议本身的失败判定顺序是：
   先看 `--out` JSON 是否存在并可解析，再看 `success`、`exit_code` 和结构化字段；标准输出为空、
   执行器不显示输出、`$LASTEXITCODE` 异常都不构成失败证据。
8. **`--root` 必须等于用户安装盘立方的那个目录，且填安装目录本身而不是它的
   `Skills\` 子目录。** 本机实测：`--root D:\Release` 时 `status`/`compile` 都正常，响应回填
   `data.install_root == "D:\Release"`；`--root D:\BaiduSyncdisk\MFC\pcclient\Release`
   （另一个确实存在的安装目录）或 `--root D:\NoSuchDir` 都返回退出码 70 +
   `SERVER_IDENTITY_FAILED`。该报错与公式源码无关，先核对安装目录再动公式；
   首次加载按[安装目录发现](root-config.md)自动搜索本机，成功后只按两句模板显示当前目录和修改方式；未找到再请用户手动输入。
   发现目录后仍需核对运行中的客户端身份，不通过反复执行业务命令猜目录。
9. **`--root` 正确但该目录的 EJClient 没在运行**，也会返回 `SERVER_IDENTITY_FAILED`。
   先请用户启动该目录的客户端，不因一次身份错误重新全盘搜索或换 PID。
   保存的目录失效且用户没有给出新路径时，按[安装目录发现](root-config.md)重新发现；
   找不到则明确说明并请用户手动输入。仅在用户确认未安装时给[官网](https://www.ejia7.net)。

10. **执行器不回显标准输出时，把结果落盘再读，不要指望命令回显。** 调用
    `scripts\contract-catalog.ps1 -Action Resolve -Query <中文名> -OutFile <全新临时 JSON>`，
    从 `OutFile` 读取结构化结果后立即删除；不得用管道捕获脚本输出，也不得绕过脚本自行解析缓存。
    **回显为空不是失败证据**，判定只看落盘 JSON 与文件内容。
    同理，需要看 `status`/`doctor`/`run` 的字段时，一律从各自的 `--out` JSON 里
    用 `ConvertFrom-Json` 抽字段后写成短文本再读。
