# 回测资金曲线

### 资金曲线字段

资金曲线只使用完整终态中的以下路径：

```text
data.response.data.backtest.report.headless_report_available
data.response.data.backtest.report.headless_report_error
data.response.data.backtest.report.equity_curve
data.response.data.backtest.report.equity_curve_meta
```

当 `headless_report_available == true` 时，`equity_curve[]` 每个点包含：

```text
time, bar_id, dynamic_equity, static_equity, available,
long_margin, short_margin, cost, total_return
```

- `static_equity` 是静态权益，最接近 DlgBP 的“初始资金 + 已实现盈亏 - 手续费”口径，作为默认资金曲线和分析的主要序列。
- `dynamic_equity` 包含持仓浮动盈亏，只在用户明确要求动态权益、浮动盈亏或两种口径对比时作为辅助序列。
- **`statistics.max_drawdown` 走的是「含持仓浮盈」口径，不是 `static_equity` 口径，两者不可混写。**
  实测（TurtleTrend / ZCE AP IDX / 1d，2026-09-22）：报告给 `max_drawdown = -41700`
  （`max_drawdown_prior_high_ratio = -0.03836`，反推前高约 1,087,000），
  而按 `static_equity` 平台值逐段算出的最大回撤只有 **23,228.75**（峰值 1,068,478.75 → 谷底 1,045,250，-2.17%）。
  `static_equity` 序列里根本不存在 4.17 万的峰谷落差，所以报告值是含浮盈算出来的。
  **画 `static_equity` 曲线时，不要把报告的 `max_drawdown` 直接标成这条曲线的回撤**；
  要么并列标注两个口径并写清来源，要么按 `static_equity` 平台值自己重算（平台值是阶梯函数的全部极值，
  逐段跑峰谷即精确值，不需要插值）。
- 交叉验证技巧：`trade_parse.lose_max_consecutive_pnl` 与按 `static_equity` 算出的连亏段峰谷落差应当吻合
  （同上例，x=589 处落差 23,148.75 == 报告 -23148.75），可用它反证自己的回撤算法没写错。
- `available`、多空保证金和 `cost` 用于解释权益变化与资金占用。
- `equity_curve_meta` 的 `source_record_count` 是源记录数，`point_count` 是实际返回点数，
  `stride` 是抽样步长，`sampled` 表示是否抽样；抽样曲线仍保留最后一点。

**提取手法（本机踩过两次，务必照做）**：`equity_curve` 是**对象数组（`System.Object[]`）**，
不是单个对象。在 PowerShell 里对它直接取 `$eq.PSObject.Properties` 只会得到数组自身的
`Count/Length/Rank/SyncRoot/...` 元数据，**拿不到元素字段**；必须先 `$eq[0].PSObject.Properties`
看元素字段名。一次解析响应后应当**把所有需要的字段一次性抽成独立数组**再落盘，例如：

```powershell
$eq = $rep.equity_curve                 # Object[]，$eq[0] 才是第一个点
$se = foreach ($e in $eq) { [double]$e.static_equity }
$tm = foreach ($e in $eq) { [double]$e.time }
```

不要为了“取另一个字段”再读一次响应 JSON。另外本机 executor 会吞掉子进程 stderr，
`.ps1` 报错时只看到一个 `exit code 1` 而没有任何信息；捕获错误的唯一办法是
`powershell -NoProfile -ExecutionPolicy Bypass -File x.ps1 2>&1 | Out-File y.txt -Encoding utf8`，
脚本内部再套 `try { } catch { $_.Exception.Message + $_.InvocationInfo.PositionMessage }`。

### 资金曲线绘图

用户要求“资金曲线”时，交付物必须包含真实折线图，而不是资金点清单、CSV 截图或只有文字的
走势描述。一次解析终态 JSON 后，直接使用内存中的 `equity_curve` 绘制：

- 保留 `equity_curve` 的返回顺序，不按真实时间间隔分配横向宽度；横坐标使用从 0 开始的记录
  顺序号，各点等距。`time` 只用于抽样刻度和悬停提示，转换为 Asia/Shanghai（北京时间）；
  跨度较长时按成交记录所在年月分组标注，较短时显示日期或时分。重复或仅相差一秒的时间点也
  必须保持独立等距位置，避免同一根 K 线内的资金变化被挤成垂直线。
- 纵坐标是资金金额，默认范围覆盖 `static_equity` 和初始资金的最小值、最大值，并在上下各留
  约 10% 边距。用户要求同时展示动态权益时，再把 `dynamic_equity` 纳入范围。不得为了视觉
  夸张截断数据或改变数值关系。
- 默认只用红色主线绘制 `static_equity`，图例写“资金曲线（已实现权益）”。只有用户明确要求
  动态权益、浮动盈亏或两种口径对比时，才增加较淡的 `dynamic_equity` 辅助线并明确标注，不能
  把动态权益冒充 DlgBP 资金曲线。
- 绘制初始资金水平参考线，并在曲线开头加入初始资金起点（仅当报告存在可靠的初始资金字段；
  不得从首个权益点或最终净利润反推）。主线使用形状保持的平滑连续插值：经过原始资金点、相邻
  等值区间保持水平、不得超过相邻点及全局原始高低值。**禁止使用阶梯线。** 平滑方法固定为
  下一条的「控制点降采样 + 单调样条」，**不存在降级为普通连续折线的退路**；不要为了“更平滑”
  修改、移动或虚构资金点。
- **阶梯数据无法靠 `tension` 平滑，必须降采样为控制点再做单调样条插值**。`static_equity` 是
  「长平台 + 瞬时跳变」的阶梯序列，典型回测中真实变化点极少（实测 616 点中仅 21 处变化、
  22 个平台段，单段长 1–185 根，段间跳变只占 1 根 K 线）。此时：
  - `tension` 只作用于相邻两点连线。平台内相邻点等值（斜率 0），平滑后仍是直线；跳变处只有
    1 根 K 线的过渡空间，平滑被压缩到不可见。**因此不论 `tension` 取 0.2/0.4/0.5，画出来
    都还是直角台阶。**
  - `cubicInterpolationMode: 'monotone'` 是单调保形插值，**本身不产生弯曲**，且会覆盖
    `tension` 的效果。
  - **正确做法**：① 扫描曲线，把连续等值的点归为平台段，记录 `(start, end, value)`；
    ② 取每段**中点**作为控制点 `((start+end)/2, value)`，并补首尾点
    `(0, first_value)`、`(n-1, last_value)`；③ 对控制点做 Fritsch–Carlson 单调立方样条
    （保证不越过原始高低点）；④ 对 `i = 0..n-1` 逐点求值后喂给图表库，最终渲染
    `tension: 0`（插值已由控制点完成）。控制点间距大，样条才有空间产生可见弯曲。
  - 反复微调 `tension` 无效时，先停下检查参数是否适用于当前数据结构，不要继续试数值。
- 内联展示的图表（对话内直接渲染的 widget）**必须把曲线数据完全内联**在脚本内，
  不得引用同目录外部 `.js` 数据文件——相对路径加载会静默失败，导致图区空白、只剩文字框架。
- **独立 HTML 文件也必须把数据内联。** 早期版本允许 HTML 引用同目录 `equity_data.js`，
  本机实测不可靠且极易出错：数据文件当时只写了一部分（`n=991` 但 `static` 数组被截断），
  页面加载后 `EQUITY.ticks` 为 `undefined`，**横轴刻度全部空白、只剩一根红线和纵轴**。
  一律用 `[IO.File]::WriteAllText()` 把完整 `var EQUITY = {...};` 拼进 HTML，
  写完必须回读校验：文件字节数 > 15 KB、包含 `var EQUITY = {"n"`、无 U+FFFD。
- **横轴刻度必须覆盖整个时间跨度，但也不能太密。** 用 `autoSkip: false` + `maxRotation: 0`，
  并在 `ticks.callback` 里按索引查表返回 `YYYY/MM`，其余返回空串：
  `var idx = Number(this.getLabelForValue(v)); return LB_SHOW[idx] ? tickMap[idx] : '';`
  不要用 `maxTicksLimit` 配“最近邻匹配”的近似算法——索引对不齐时会整批吞掉刻度。
- **【最高优先级 · 血泪教训】`EQUITY.ticks` 里的月份标签必须带引号。**
  JSON 拼接时如果写成 `"ticks":[0,2023/01,17,2023/02,...]`，**在 JS 里 `2023/01` 是除法表达式
  （2023÷1=2023），不是字符串**，整个数组退化成数字数组。
  后果：任何 `typeof lbl !== 'string'` 或 `^\d{4}/\d{2}$` 校验会把**全部 45 个标签拒掉**，
  `LB_TOTAL` 变成 0，于是 `LB_SHOWN`/`LB_PICK` 全空 → **横轴一个刻度都没有**。
  正确写法：`"ticks":[0,"2023/01",17,"2023/02",...]`，即**每个标签都用引号包起来**。
  自检：写完后正则 `"ticks":\[([^\]]*)\]` 取出内容，确认每个偶数位都是纯数字、奇数位都是带引号字符串。
  另可在解析处加一道兜底 `lbl = String(lbl);` 再校验，防止历史上已生成的数据文件带病。
- **【必做】生成 HTML/图表后必须真机渲染验证，不能只靠读代码判断。**
  本项目连错**四轮**（全空 → 全密 → 重叠 → 又全空）都是因为「看代码觉得对」就交付。
  **本 skill 已内置脚本 `scripts/verify_render.js`，直接跑它，不要另写。**
  ```powershell
  Set-Location 'C:\Users\Mayn\.workbuddy\binaries\node\workspace'
  $env:NODE_PATH='C:\Users\Mayn\.workbuddy\binaries\node\workspace\node_modules'
  & 'C:\Users\Mayn\.workbuddy\binaries\node\versions\22.22.2-3\node.exe' `
    '<本skill>\scripts\verify_render.js' '<图表HTML>' '<截图.png>' [canvasId] `
    2>&1 | Out-File -FilePath '<结果>.txt' -Encoding utf8
  ```
  脚本内部用 Playwright 挂本机已装的 Chrome 跑 headless，直接问 Chart.js 它**实际渲染**了哪些刻度：
  ```js
  // 挂本机 Chrome，免下载 Chromium（npx playwright install chromium 极慢，实测 4 分钟未完成）
  const browser = await chromium.launch({
    executablePath: 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe'
  });
  // 关键：遍历 scales.x.ticks，调用户 callback 拿真实文案，非空才算数
  const cb = c.options.scales.x.ticks.callback;
  for (const t of c.scales.x.ticks) {
    const txt = cb.call({ getLabelForValue: x => c.scales.x.getLabelForValue(x) }, t.value);
    if (txt !== '' && txt != null) rendered.push(txt);
  }
  // 相邻标签索引差 → 真实像素间距，取最小值即重叠判据
  const span = xRight - xLeft, realSpan = lastIdx - firstIdx;
  minGap = min(相邻索引差 / realSpan * span);
  ```
  脚本输出 `verdict`（`PASS`/`FAIL`/`WARN`）、`rendered[]`、`minGap`、`logs`、`hasYTitle`。
  判据：`renderedCount > 0` 且 `minGap` **大于 40px**（小于则视觉上会碰）。
  `logs` 含页面 `console.log` 与 `PAGEERROR`，截图用于存档复核。
  实测通过：`months=45 chartW=1144 shown=16 minGap=47.4 verdict=PASS`。
  首次使用需 `npm i playwright`（**仅装库，不下载浏览器**），详见 ../README.md「图表真机渲染验证」。
- **横轴密度必须「按容量算」，不能「按日历拍」。**
  正确顺序是三步：**① 先统计总月数 → ② 算能放下几个标签 → ③ 在这个数量上均匀取**。
  **禁止**写死「每 3 个月一个」（`月份 % 3 === 0`）这类按日历抽的做法——跨度一变密度就不合适，
  而且遇到短期跨度会抽出 3 个刻度、遇到长期跨度抽出一堆重叠。
  ```js
  // ① 统计跨度内总月数
  var LB_IDX = [], LB_LAB = [];
  for (i=0;i<EQUITY.ticks.length;i+=2){
    var lbi = EQUITY.ticks[i], lbl = String(EQUITY.ticks[i+1]);
    if (!/^\d{4}\/\d{2}$/.test(lbl)) continue;
    LB_IDX.push(lbi); LB_LAB.push(lbl);
  }
  var LB_TOTAL = LB_IDX.length;                       // 本例 = 45 个月
  // ② 能放下几个「YYYY/MM」标签（11px 字体含间隙实测每个约 58px）；容器宽度必须能取到
  var PK_W = 58;
  function measureW(){
    var el = document.querySelector('.wrap') || document.querySelector('canvas');
    var w = el ? el.clientWidth : 0;
    if (!w) { w = window.innerWidth || 900; }         // 布局未完成时的兜底
    return Math.max(320, w - 70);                     // 减去 y 轴宽度
  }
  var CH_W = measureW();
  var LB_SHOWN = Math.max(2, Math.floor(CH_W / PK_W * 0.85));
  if (LB_SHOWN > LB_TOTAL) LB_SHOWN = LB_TOTAL;
  // ③ 均匀取 LB_SHOWN 个。必须用 floor(x+0.5)，不能用 round()：
  //    round() 永远取不到最后一个索引，会再补一个 → 首尾标签重复重叠（踩过）。
  var LB_PICK = [];
  for (i=0;i<LB_SHOWN;i++){
    var pi = Math.floor(i * (LB_TOTAL - 1) / (LB_SHOWN - 1) + 0.5);
    if (pi > LB_TOTAL - 1) pi = LB_TOTAL - 1;
    if (LB_PICK.indexOf(pi) < 0) LB_PICK.push(pi);
  }
  for (i=0;i<LB_PICK.length;i++){ LB_SHOW[LB_IDX[LB_PICK[i]]] = true; }
  ```
  **另外三个必须配齐的点**：
  ① **容器宽度不能早读**。图表创建前 `.wrap.clientWidth` 常为 0，会让 `LB_SHOWN` 塌成 2。
     把抽取逻辑封成 `computePicks()`，在 `onResize`、`requestAnimationFrame`、
     `window.resize` 三处都调一次并 `chart.update('none')`。
  ② **y 轴标题和刻度会重叠**：`y.title.display: true` 配 6 位数刻度（如 `1,020,911`）时标题会压住刻度。
     直接 `y.title: { display: false }`，单位写进 `sub` 副标题或横轴标题里。
     同时给 `y.ticks.padding: 8`。
  ③ 刻度标签字号用 11px（10px 偏小、12px 易挤），`x.ticks.padding: 8`。
  调试时在 `console.log` 打印 `months / chartW / shown / ~stepMonths / labels` 五个值核对。
- **横轴范围用数据自身长度对齐**：`offset: true` 且 `labels` 为 `0..n-1`，
  这样首尾点贴边、每月刻度都落在真实位置上。
- **推荐做法（2026-09-22 实测通过，兼具「零手抄」与「零乱码」）**：① 用 Write 工具直接把 HTML 写到目标路径，
  正文里留两个占位符，例如 `var RAW = [__RAW_DATA__];`、`var TICKS = [__TICKS_DATA__];`，库位置留 `//__CHARTJS_LIB__`；
  ② 用 PowerShell `[IO.File]::ReadAllText($html, UTF8)` 读入，配合 `.Replace()` 做**字面替换**
  （`String.Replace` 不是正则，不必转义 `$`），再用 `[IO.File]::WriteAllText($html, $h, UTF8-noBOM)` 写回。
  这样 714 个资金点不必手工誊抄（誊抄必错），中文也从不经过 PS 字符串字面量，不会出现 `璧勯噾`。
  ③ Chart.js 也可用同一手法内联（`Invoke-WebRequest` 下载 `chart.umd.js` 到临时目录 → 替换 `//__CHARTJS_LIB__`），
  成品 HTML 约 220 KB 且**完全不依赖外网**，离线双击即可打开。
  ④ 替换后**必须回读校验**：元素个数、首尾值、`__*__` 占位符残留数、U+FFFD 数。
  ⚠️ 校验正则要容忍空格：源码写的是 `var RAW = [`，若用 `var RAW=\[` 去匹配会**全部匹配不到**、
  统计出 `1` 个元素而误判失败（与「数据为空时判据退化成假通过」同源）。
- 生成独立 HTML 的脚本若含中文，`.ps1` 必须存成 **UTF-8 with BOM**：
  PowerShell 5.1 读无 BOM 脚本按 ANSI 解析，here-string 里的中文会整体变成乱码
  （`资金` → `璧勯噾`），并且乱码里的单引号会截断 JS 字符串。更稳的做法是在脚本里
  用码点拼装中文（`[char]0x8D44 + [char]0x91D1`），或先写占位符、再用码点替换。
  写完必须回读确认无 `[\uFFFD]` 且 `<h1>` 等标签完好。
- 资金曲线不绘制数据点标记：关闭 `marker`、圆点、方点、节点描边和逐点数值标签，只保留连续
  线条。交互式图表可以保留不可见的悬停命中区域和 tooltip，但静止画面不得出现点阵。
- 标题、图例、网格和坐标含义必须清楚。横轴标题使用“资金记录顺序（刻度为北京时间）”，不要
  标成连续时间轴。
- 使用返回的全部曲线点；若 `equity_curve_meta.sampled == true`，在图注中写明源记录数、返回点数
  和步长。少于两个有效点时不伪造折线，明确说明数据不足。
- 生成确定性的本地图表（PNG、SVG 或可打开的 HTML），保存到用户指定路径；用户未指定时放到
  本 Skill 的 `usr\work-reports\`，使用不会覆盖旧文件的唯一名称，**并同时另存一份到工作区
  `<工作区>\reports\`**（平台迁移会重建 Skill 根目录并清掉 `usr\`，见 ../README.md）。最终答复给
  用户的是工作区那一份，并按下面「交付形式」给可点击的锚文本链接。不得调用 AI 生图，也不得用
  Mermaid/流程图代替数据图。
- **交付形式固定为「正文里的 md 锚文本链接」，不是文件卡片。** 步骤：① 调 `present_files`；
  ② 从它的返回值里取 `previewed` 字段 —— 那就是客户端给预览用的 http 地址
  `http://127.0.0.1:<port>/static-html/<hash>/<url编码文件名>`（实测 `HEAD` 返回 200、
  `Content-Type: text/html`），只有这种 http 地址才会被聊天窗口渲染成可点链接；
  ③ 正文两行交付：**第一行用普通文本**写 `<品种><合约>资金曲线已生成。`（完整名称必须出现在
  普通文本里，理由见下）；**第二行**给 `[白糖指数资金曲线](<previewed url>)`，独占一个段落。
  本地路径默认不列，仅用户追问离线副本时再给。
  硬约束：锚文本 = `<品种><合约>资金曲线`，**一律写全**。品种用中文名（与用户原话一致，
  如 `白糖` / `铸造铝合金`），合约用盘立方口径的合约标识（`指数` / `主连` / 具体月份如 `2501`），
  末尾固定拼 `资金曲线`。例：`白糖指数资金曲线`、`铸造铝合金指数资金曲线`、`螺纹钢主连资金曲线`。
  **不对锚文本做任何长度判断、截短、缩写或改写**：不许删品种名、不许把品种换成行业简称
  （`铸造铝合金` → `铝合金` 这类），**也不许在规则或交付文本里出现“字数／几个字／长度上限”这类口径**。
  锚文本多长只由品种名与合约名决定，不由任何规则约束。
  **锚文本里只放名称，不塞周期、策略名、回测区间**（三者写进图内标题与副标题）。
  **链接卡片宽度有限，锚文本会被卡片裁切显示**。⇒ 所以完整名称必须**再用普通文本写一遍**
  （普通文本正常折行，不受卡片宽度限制）；锚文本一律写全，卡内被裁属渲染行为、与内容无关，
  **不要据此改动锚文本**。
  交付格式固定两行：`<品种><合约>资金曲线已生成。` + 独占一段的锚文本链接。
  **不得只给文件名、裸路径或裸地址**；
  `file:///` 与裸路径在该聊天窗口不渲染为链接，只会原样显示成文本；**不得用文件卡片替代链接**
  （用户会判定"这不还是文件"），**也不要为了"能点"自己起 `python -m http.server`**（用户明确不要服务）。
  该地址绑在当前客户端进程上（端口与 hash 会变），关掉客户端即失效；**交付正文不写这条提醒**
  ，只在用户追问地址长期有效性时再说明，或改给工作区那份本地路径。
  在 PowerShell 里拼含中文的 URL 时用 `[Uri]::EscapeDataString($fileName)` 现场拼，
  **不要直接粘 `%XX` 字面量**（沙箱会误判成 cmd 的 `%VAR%` 语法并拦掉整条命令）。
- 图表之外可以附简短曲线解读，但文字说明和逐点数据都不能代替图表本身。

一次 `ConvertFrom-Json` 后从同一内存对象提取曲线及其他指标，不得为分析曲线再次读取响应
JSON。`headless_report_available == false` 时记录 `headless_report_error.code/message`，不得从
成交对、净利润或首尾资金反推并冒充 GUI 口径资金曲线。

用户明确要求资金曲线数据或 CSV 时，在删除本轮临时响应前执行：

```powershell
$ExportArgs = @(
    'report-export',
    '--input', $RunResultJson,
    '--output', $EquityCsv,
    '--section', 'equity'
)
& $Cli @ExportArgs
```

约束如下：

- `$RunResultJson` 必须是仍然存在的完整 `run` 终态 JSON，扩展名为 `.json`，大小小于 64 MiB；
  其中必须存在 `data.response.data.backtest.report`。
- `$EquityCsv` 使用全新、可写且尚不存在的 `.csv` 路径。导出器使用 `CREATE_NEW`，不会覆盖旧文件。
- `--section equity` 只对 CSV 生效；CSV 还支持 `summary` 和 `trades`。`.html` 输出完整报告，
  `.json` 输出输入 JSON。
- `report-export` 是纯本地后处理，不连接 EJClient，禁止传 `--root`、`--pid`。
- **禁止同时传 `--output` 和 `--out`。** 当前实现让两者共用输出路径状态；`--output` 是正式
  产物路径，再传 `--out` 会触发重复参数错误。此子命令也没有单独的响应 JSON 路径。
- 本机标准输出可能被执行器吞掉。标准输出为空不代表未实现；调用后以 `$EquityCsv` 已创建、
  文件非空、UTF-8 CSV 表头为
  `time,bar_id,static_equity,dynamic_equity,available,total_return,cost,long_margin,short_margin`
  且至少有一行数据作为成功判定。
- 没有生成文件时先检查是否误传 `--out`、输入 JSON 是否仍存在、目标路径是否已存在以及
  `equity_curve` 是否存在；不得在未检查这些条件时声称本机 CLI 没有实现 `report-export`。

导出成功后再删除临时响应 JSON；正式 CSV 是用户要求的数据附件，不属于中间文件，但不能替代
上面的资金曲线图。用户没有要求 CSV 时不调用 `report-export`，直接使用内存中的曲线绘图和分析。
