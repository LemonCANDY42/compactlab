# compactlab 评估与 menu bar 应用设计（草案）

状态：2026-11-23 起草；Phase 0 已完成（v0.1.0）；Phase 1 的只读应用在 [app/](../app/README.md)（2026-11-25，已合并）；Phase 2、3 的功能 2026-11-26 做完，发布和 7 天验收待办（见 §5）。§6 的前三项（Codex 解析与时间模型、空闲压缩建模、`verify` 误判）已在引擎里修完。数字来自本机真实日志（单人、单机、list price），不是基准。

## 0. 结论

- **效果是真的，但只在 Opus 主会话上站得住。** 10-29 把阈值改到 650k 后，Opus 主会话每千轮成本 −21%（80% 区间 −24%～−17%，已补上日志里没有的压缩请求费用）。同一时期 Claude Code 的空闲压缩也上线了；把两者分开后，回放认为阈值本身贡献 −6.5%～−15%，其余来自空闲压缩。
- **空闲压缩建议保持开启。** 按现在的 650k，关掉它每天 list price 多约 9%、耗时多约 4 分钟，压缩少 3 次。它在符合条件的空闲间隔里只有 36% 触发，与上下文大小无关，多半取决于应用开着、机器醒着。
- **工具的闭环没有转起来。** 18 天没跑过分析；`serve`、`schedule`、`apply`、lens mod 都没在用；阈值是手改的，新模型要手补。
- **能做成 menu bar 应用，也值得做，** 但价值要来自持续功能（活跃会话离压缩多远、缓存冷热、设置漂移、改后验证），不是给 CLI 套壳。
- **先改引擎再做应用。** 一次分析 2 分 39 秒、约 1 GB 内存，缓存 231 MB 单文件整写，旧缓存 257 MB 没清。这些不改，后台常驻会比它省下的东西更烦人。
- **Codex 的 bug 已修：** 原来算出每天多花 4826 分钟，根因是适配器漏掉了九成工具调用（`custom_tool_call`），再加上找回步长单位不一致；修完后该组找回时间从 134 小时降到 0.04 小时（§6.1）。

## 1. 现状评估

### 1.1 效果（真实日志）

`compactlab verify --applied-at 2026-10-29T21:05 --new 650k --old 967k`（修复后重跑）：

| 分组 | 前 / 后（会话 / 活跃天） | 每千轮成本 | 回放预测（前 / 后） | 每千轮阈值压缩 | 每千轮空闲压缩 | 阈值压缩点中位数 |
| --- | --- | --- | --- | --- | --- | --- |
| Opus 5.5 主会话 | 125/21 → 86/25 | **−21.0%**（−24～−17） | −6.5% / −15.3% | 0.47 → 1.68 | 0.04 → 1.73 | 618k ✓ |
| Sonnet 5.5 主会话 | 41/19 → 22/15 | −38.8% | −3.8% / −4.0% | 0.49 → 0.29 | 0 → 2.86 | 617k ✓ |
| Sonnet subagent | — | +51% | 0% | 0 | — | 结论：阈值没碰到，与设置无关 |

怎么读：

- Opus 主会话是大头（按默认阈值回放约 $14k list price，占 Claude 总量八成），结果可信：改后已有 86 个会话、25 个活跃天，阈值压缩点就在 650k 附近。
- 之前“压缩次数是预测的 2～3 倍”，多出来的就是空闲压缩：分开计数后，阈值压缩和预测接近，空闲压缩单独一行。
- Sonnet 主会话：10-29 当天改过好几次（400k → 450k → 625k → 650k），起点时间不对，`verify` 会直接提示改用更早的时间。之前“压缩点 327k、可能被覆盖”的警告是空闲压缩造成的误报，已消除。
- subagent 两侧都不压缩，现在给出“阈值没碰到，成本变化来自工作内容”，不再说“省得比预测少”。

修复后的 `simulate --since-days 30`（balanced）：Opus 主会话选出 550k，比现在的 650k 每天省约 $12.5（成本 −5%），但把时间折成钱后综合得分只好约 1%，在 2% 容差内，结论是“保持当前”；Sonnet 主会话“无需调整”（空闲压缩开着时，它的会话从来到不了默认阈值）；Fable 5.2 原来按 Fable 5 的价格算（缓存读贵 5 倍），改按自己的价格后均衡方案是 750k，比你现在的 650k 还略差（成本 +4%），现在同样给出“保持当前”。之前的 450k / 475k 建议偏激进，原因正是没算空闲压缩。

Codex 从没设过阈值。修复后（GPT-6 原来全按兜底价 $3/$15 算，现按各自价格，含 272k 以上的长上下文加价）`gpt-6.1-sol` 主会话 balanced 仍是 175k、成本 −48%、每天省 64 分钟；省时这么多来自“上下文越小单轮越快”的拟合，只有一个用户的数据，建议先小步试（例如 300k）再用 `verify` 看。

### 1.2 实际使用情况（本机证据）

| 证据 | 说明 |
| --- | --- |
| 扫描缓存最后写入 11-05 | 18 天没跑分析；期间新增或改动 1195 个 Claude 日志 |
| 没有 `~/.compactlab/service/`，LaunchAgents 里没有 `com.compactlab.agent` | `serve`、`schedule`、auto-apply 从未启用 |
| 没有 apply manifest；`settings.json` 三个模型都是手填 650k | `apply` / `revert` 没用过 |
| `claude-fable-5-2` 的设置 11-13 才手动补上 | 新模型上线要靠人记得 |
| `lens.json` 里只剩一个 dsh 分组 | 最后一次跑的是 dsh，把 Claude 分组覆盖掉了；装了 lens mod 也看不到 Claude 数据 |
| lens mod 未安装 | 会话内提示没在用 |
| 仓库 1 star、0 fork；PR #5 开了 3 周（CI 绿）；两个 Dependabot PR 未处理；没有 tag，没上 PyPI | 目前只有维护者自己用 |

### 1.3 规模与资源

| 项 | 数值 |
| --- | --- |
| 近 30 天 Claude Code 日志 | 1889 个文件，11 GB |
| 近 30 天 Codex rollout | 757 个 |
| 最近 15 分钟在写的 Claude 日志 | 38 个（含 subagent） |
| 一次 `simulate --since-days 30` | 隔 18 天后增量：2 分 39 秒；缓存全命中：26 秒、峰值 1.66 GB；解析器升版本后全量重解析：97 秒、峰值 3.09 GB |
| 扫描缓存 | 单个 JSON 231 MB，有变化就整文件重写；旧版本 v1/v2 共 257 MB 没删 |

### 1.4 工程质量

约 9.1k 行 Python，约 200 个测试，CI 绿，零运行时依赖，方法、安全、威胁模型文档齐全。`apply` 是唯一写配置的代码，有备份、manifest、按键回滚，应用要保持这个边界。弱点集中在后台场景：缓存设计（已修，见 §5 Phase 0 第 3 项）、跨进程单飞（`Calibrator` 的锁只在进程内；已修，见 §5 Phase 0 第 5 项）、结果文件按“最后一次运行”整体覆盖（已修，见 §5 Phase 0 第 6 项），以及时间模型对异常输入没有合理性检查。

## 2. 同类应用调研（2026-11-23）

| 应用 | Stars / 最近推送 | 技术 | 取数 | 分发 |
| --- | --- | --- | --- | --- |
| [steipete/CodexBar](https://github.com/steipete/CodexBar) | 23.3k / 11-21 | Swift 6.2、SwiftPM、macOS 14+；AppKit status item + SwiftUI 设置 | OAuth、cookie、CLI PTY；本地 JSONL 成本扫描；刷新间隔 1/2/5/15/30 分钟或自适应 | Homebrew cask、Sparkle、CI 公证；`SMAppService.mainApp` 登录项；自带 Swift CLI（`usage`/`cost`/`serve`，JSON）；WidgetKit |
| [Blimp-Labs/claude-usage-bar](https://github.com/Blimp-Labs/claude-usage-bar) | 485 / 11-19 | Swift、macOS 14+ | OAuth，不读日志；5～60 分钟刷新 | DMG，未公证 |
| [uakihir0/CCUsageMenu](https://github.com/uakihir0/CCUsageMenu) | 2 / 09-29 | Swift 6、macOS 14+ | 调用用户自己装的 `ccusage` | zip，ad-hoc 签名 |
| [rub1cc/barcc](https://github.com/rub1cc/barcc) | 0 / 02-06 | Swift、AppKit | Swift 直接解析 `~/.claude/projects`，30 s 轮询 | DMG，脚本公证 |

共同点：Swift 原生，macOS 14 起步，`SMAppService` 登录项，没有额外守护进程；头部应用都签名、公证、Sparkle、Homebrew cask，还有打包后用假 HOME 做启动冒烟测试、主线程卡顿看门狗。没找到把 Python 打进 .app 的同类应用：CodexBar 全部用 Swift 重写，CCUsageMenu 要求用户自己装 CLI。

**分工：** 用量、额度、费用是 CodexBar 的地盘，不去重复。compactlab 应用只做“上下文与压缩”：每个会话在窗口里的位置、缓存冷热、阈值对不对、改了有没有用。

## 3. 用法定义

### 3.1 目标用户与场景

重度 Claude Code / Codex 用户，Mac 上同时开多个会话。

| 场景 | 现在 | 有应用之后 |
| --- | --- | --- |
| 这个会话快压缩了吗 | 只有装了 lens mod 的 Claude Code 会话能看 | 菜单栏看所有活跃会话（Claude Code + Codex）离阈值多远 |
| 离开一小时回来 | 不知道缓存已过期，下一句会重新写入整段上下文 | “已过期：下次发送会重新写入 480k，可先 /compact”，带复制按钮 |
| 阈值该不该调 | 记得才跑 `simulate`，再手改 | 每天后台重算；收益够大且连续两次方向一致才提醒；看 diff，一键应用 |
| 新模型上线 | 手动补 `modelSettings` | 日志出现没设置的模型就提醒，给出借用相近模型的值 |
| 改完有没有用 | 记得才跑 `verify` | 样本够了自动出结论卡片 |
| 设置被覆盖 | 不知道 | 压缩点持续不在设定值附近时提醒可能被 env、项目文件或 CLI 参数覆盖 |

### 3.2 菜单栏图标

- 一个小半圆刻度。默认只有图标；可选在旁边显示“上下文占比最高的活跃会话”的百分比（如 `72%`）。
- 状态：空闲（灰）、有活跃会话（常规）、某会话超过阈值 85%（琥珀）、有待办（小圆点：建议、漂移、验证结论）、引擎出错（感叹号）。
- 没有活跃会话、没有待办时保持安静，不闪、不动画。

### 3.3 弹出面板

```
┌──────────────────────────────────────────────┐
│ compactlab      balanced ▾     2 小时前校准  ⟳ │
├──────────────────────────────────────────────┤
│ 活跃会话                                       │
│  compactlab · opus-5.5   ●●●●●●●○○○ 470k/650k  │
│    距压缩还有 180k · 缓存有效（47 分钟后过期）   │
│  SaySee · sonnet-5.5     ●●●○○○○○○○ 210k/650k  │
│    缓存已过期：下次发送会重新写入 210k [复制 /compact]│
│  + 3 个 subagent                               │
├──────────────────────────────────────────────┤
│ 阈值                                           │
│  opus-5.5    650k  保持（550k 只好 1%，在容差内） │
│  sonnet-5.5  650k  无需调整（到不了默认阈值）     │
│  fable-5.2   650k  样本不足（4 天）               │
│  空闲压缩    开   ✓ 保持（关掉每天 +9%）          │
├──────────────────────────────────────────────┤
│ 上次修改（10-29，967k → 650k）                  │
│  opus 主会话：每千轮成本 −21%，阈值压缩在 618k ✓  │
├──────────────────────────────────────────────┤
│ 打开报告   重新校准   设置…   退出               │
└──────────────────────────────────────────────┘
```

- 项目名（日志里 cwd 的末段）只在本机界面显示，不写进 `result.json`、`share` 或任何文件；设置里可以关。
- “查看”打开审阅页：diff、证据（分组、天数、Δ成本、Δ时间、时间模型来源）、回滚方式；按钮“应用”“一周后再提醒”。
- “打开报告”复用现有离线 HTML 报告（应用内 WKWebView 或默认浏览器），不重写报告。

### 3.4 设置窗口

| 页 | 内容 |
| --- | --- |
| 通用 | 登录时启动；菜单栏显示（仅图标 / 百分比）；语言（跟随系统 / 中 / 英） |
| 数据源 | Claude Code、Codex、dsh 开关与路径（默认自动发现，展示 `doctor` 结果） |
| 档位 | cost / balanced / time，时间价值，最小窗口，等待上限 |
| 自动调整 | 关（默认）/ 先问我 / 自动（在同意范围内）；文件、模型、单步上限、冷却期，对应现有 `consent` |
| 通知 | 每类单独开关；勿扰时段 |
| 隐私 | 缓存位置与大小、清除缓存、不显示项目名 |
| 引擎 | 引擎路径与版本、最近日志、“复制诊断信息”（不含会话内容） |
| 关于 | 版本、检查更新 |

### 3.5 通知（全部限频，默认只开前三类）

1. 有值得应用的建议：收益 ≥ 2%/天 或 ≥ 2 分钟/天，且连续两次校准方向一致。动作：查看 / 稍后。
2. 漂移：日志里有没设置的模型；压缩点持续偏离设定值；设置被别人改了。
3. 验证结论出来了。
4. 引擎连续 3 次失败。
5. （默认关）某会话缓存已过期且上下文超过 X。

不做：每次压缩都通知；任何联网功能；遥测。

### 3.6 自动调整三档

| 档 | 行为 |
| --- | --- |
| 关（默认） | 只提醒，不写 |
| 先问我 | 提醒 → 审阅页 → 用户点“应用”才写；写前校验文件没变、计划和看到的一致 |
| 自动 | 沿用现有 auto-apply 规则：同意范围、单步 ≤ 100k、冷却 7 天、不覆盖别人改过的值；每次写都发通知，带“撤销” |

## 4. 架构

### 4.1 方案比较

| 方案 | 优点 | 问题 |
| --- | --- | --- |
| **A. Swift 原生应用 + 外部 Python 引擎，一次性子进程 + JSON 契约（推荐）** | 解析、价格、回放只有 Python 一份；引擎崩了应用不受影响；重分析跑完就退出，内存还给系统；没有端口和 token | 用户要先装引擎；要处理版本不匹配 |
| B. 应用连现有 `compactlab serve`（localhost HTTP） | 现成，调研子代理也推荐 | 分析在常驻进程里跑，CPython 很少把释放的堆还给系统，峰值内存大概率一直占着（待实测）；多一层端口、token、Host 校验 |
| C. 用 Swift 重写引擎（CodexBar 的做法） | 单语言、最轻、零安装 | 9k 行逻辑和 200 个测试要重写，两份实现会漂移；compactlab 的核心是回放模型，不是简单的用量统计 |
| D. 把 python-build-standalone 打进 .app | 零安装 | 每个嵌套 Mach-O 都要由内到外签名；同类应用里没人这么做；体积和更新成本高。留作 Phase 3 可选项 |

`serve` 继续保留，给只用 CLI、或想让别的工具读 JSON 的人用；应用内部不依赖它。

### 4.2 组成

```
compactlab.app（LSUIElement，无 Dock 图标）
├─ SwiftUI：MenuBarExtra(.window)、Settings、UserNotifications、SMAppService 登录项
├─ EngineSupervisor：发现引擎、握手、调度、超时、取消、退避重启、低优先级
├─ FSEvents：~/.claude/projects、~/.codex/sessions（2 s 去抖）
└─ 不解析 JSONL、不写 settings、不联网
外部引擎：compactlab（uv tool / Homebrew formula 安装）
```

引擎发现顺序：设置里手填的路径 → `PATH` → `~/.local/bin` → `/opt/homebrew/bin` → `uv tool dir`。启动时执行 `compactlab engine hello` 握手，版本不兼容就进入“引擎过旧”状态：只读功能照常，写操作停用，并给出升级命令。

两类引擎调用：

| 调用 | 形态 | 频率 | 内存目标 |
| --- | --- | --- | --- |
| `compactlab engine watch` | 常驻、轻量；只读活跃文件尾部，输出 JSON Lines：会话上下文、模型、生效阈值、最后活动时间、缓存何时变冷 | FSEvents 触发（stdin 发 `refresh`），活跃时最多每 5 s 一次 | < 40 MB（实测峰值 32 MB） |
| `compactlab engine calibrate / result`（已有）；`verify / plan / apply / revert`（Phase 0 第 5 项和 Phase 2） | 一次性子进程，跑完退出 | 定时（默认每天）+ 手动 | 峰值 < 300 MB（已达到：追加日志后约 200 MB，没有变化时 56 MB） |

- 活跃会话放在 Python 里做，是为了让格式知识（resume 复制的历史、fork、subagent 目录、Codex token_count）只有一份。如果 watch 进程的常驻开销实测不达标，退路是只把“读最后一条 usage”这一小段移到 Swift，并用同一套夹具测试。
- 契约：每个输出带 `engine_api` 版本；Python 测试和 Swift 测试共用一套 JSON 夹具（`tests/contract/`）。字段和命令见 [ENGINE_API.md](ENGINE_API.md)。
- 写配置只走 `engine apply`，并带 `--expect-plan <hash>`：引擎重算的计划和用户在审阅页看到的不一致就拒绝写。
- 跨进程单飞：`~/.compactlab/service/lock`（`flock`）。应用、CLI、launchd 定时任务，谁拿到锁谁跑。
- URL scheme 只用于“打开报告 / 打开某页”，不接受任何写操作。

### 4.3 分发与系统集成

- macOS 14+，Swift 6 严格并发；`MenuBarExtra` `.window` 样式，Observation。
- 登录项用 `SMAppService.mainApp`，不另装 LaunchAgent。现有 `compactlab schedule` 留给只用 CLI 的人，两者靠文件锁互斥。
- 不开 App Sandbox（要读 `~/.claude`、`~/.codex`，按同意写 settings），用 Developer ID 签名、Hardened Runtime、公证。
- 发布：DMG + Homebrew cask（`depends_on formula: "compactlab"`，引擎走 formula 安装）+ Sparkle 2（EdDSA）。
- 学 CodexBar：设置里放“安装 CLI”按钮；CI 里做打包后启动冒烟测试（假 HOME、夹具日志）；主线程卡顿看门狗。

### 4.4 稳定性要求

| 项 | 要求 |
| --- | --- |
| 资源 | 应用常驻 < 60 MB；watch < 40 MB；空闲 CPU ≈ 0（不轮询，只靠 FSEvents 和定时器） |
| 电源 | 低电量模式、或用电池且电量 < 20% 时推迟定时重算 |
| 睡眠唤醒 | 唤醒后重排定时器；错过的校准只补一次 |
| 失败 | calibrate 超时 10 分钟；可取消；沿用 5 分钟起翻倍的退避；watch 崩溃自动重启，1 分钟内 3 次就停下并提示 |
| 数据 | 日志目录不存在、没权限、文件截断或轮转、引擎输出乱码，都要有明确状态，不崩 |
| 日志 | 应用用 `os.Logger`；引擎写现有轮转日志；“复制诊断信息”一键导出 |
| 测试 | Python 现有测试 + 契约夹具；Swift 侧 ViewModel 单测（喂夹具）、Supervisor 单测（假引擎：超时、崩溃、乱码）；发布前在真实 11 GB 日志上冒烟 |

## 5. 分阶段计划

每阶段可单独交付，各有验收标准。

### Phase 0：引擎修正与后台化（本仓库，Python）

1. ~~修 §6.1 的时间模型 bug~~（已完成）。
2. ~~空闲压缩分类与建模~~（已完成，§6.2）。
3. ~~缓存重做~~（已完成，PR #13、#14、#18）：扫描缓存改用 SQLite，每个日志一行，只读需要的行；每次扫描后删掉已删除日志的行；版本升级时删旧版本的缓存，不碰更新版本的。缓存只存 token 数、耗时、“用户在纠正”标记、工具调用的哈希和摘要长度，不再存提示词、命令和工具输出；deep 模式需要原文，直接读日志。简版校准先用各日志的身份和其余输入（价格、选项、已配置阈值、引擎代码、时区）算一个键，都没变就直接用上次的结果，输出和完整运行逐字节一致。同一份 30 天日志、`recalibrate` 端到端：没有变化时 0.5–1.3 s CPU、56 MB（原来 20 s 以上、1.2–1.5 GB）；追加日志后峰值约 200 MB（原来 1.2–1.5 GB）；冷启动峰值约 0.3 GB（原来 2.1 GB）。
4. ~~`engine` 子命令组、版本化 JSON 契约、`watch`~~（已完成）：`hello / sessions / watch / result / calibrate`，契约见 [ENGINE_API.md](ENGINE_API.md)。用真实日志（3,200 个文件；83 个活跃会话，外加一个末尾有 20 MB 重写历史的 109 MB 日志）核对：尾部读取的最新请求时间、上下文、模型、会话关系、压缩状态和全量解析逐个一致；Claude Code 在末尾追加旧消息副本（原时间戳）时按时间取最新请求，必要时往前多读，最多 32 MiB；watch 峰值 32 MB（解释器加 CLI 导入约占 28 MB），会话持续写入、每 2 s 一次 `refresh` 时约占单核 1.5%。
5. ~~跨进程文件锁；`apply --expect-plan`~~（已完成）：`<state-dir>/service/lock` 用 `flock`（不等待）把每次校准（`recalibrate`、`engine calibrate`、`serve` 的定时和手动运行）和每次写配置（`apply --write`、`retune`、`revert`）串成一个；拿不到锁的一方什么都不做，立即返回：`engine calibrate` 给 `busy` 错误，命令行打印占锁的任务、pid 和开始时间并以 75 退出，服务的定时运行记日志、一分钟后再试，不算失败。锁随持有进程退出（含崩溃、`kill -9`）由内核释放，不会留下陈旧锁。服务状态在锁内重读，别的进程刚校准过时定时运行直接跳过，别处的失败也照样退避。`apply` 打印计划哈希（覆盖每项改动的工具、文件、键、现值和新值，不含时间），`--expect-plan <hash>` 在锁内重算计划，不一致就拒绝写入（退出 2，`--json` 时给出新计划和 `plan_changed` 错误）。`engine plan / apply` 留到 Phase 2。
6. ~~`lens.json` 和结果按 harness 合并，不再整体覆盖~~（已完成）：`lens.json` 和服务的 `result.json` 保留每个 harness 最近一次的结果。一次运行只替换它扫描的 harness（默认全部，`--harness` 限定时只替换这几个）：窗口内没有日志的 harness 被清掉，日志读不了的保留原样；其他 harness 的分组、会话、Codex 单键决策、空闲压缩结论和模型提示都不动。两个文件和 `engine result` 新增 `harnesses`，记下每个 harness 来自哪次运行（模式、最新数据时间、校准时间）；lens mod 据此显示校准时长，并且只取 Claude Code 的分组。保留下来的分组沿用原来的选择；换方案重新选择、阈值上限都按各 harness 当时那次运行的选项算（别的运行的上限可能低于它的网格起点），顶层的选项、模式等字段取最近一次。写入是原子替换，旁边的锁文件防止 `simulate` 和服务同时写时互相丢数据。`simulate --out` 和 `demo` 仍只写本次运行。
7. ~~日志里出现没设置的模型时，`recommend` / `doctor` 给借用值并提示。~~（已完成）
8. ~~合并 PR #5；处理 Dependabot，打 v0.1.0，出 Homebrew formula~~（已完成）：Dependabot 的 checkout v7 和 setup-uv v7 已合并（#2、#1），share 检查的 workflow 也换成 checkout v7（#16）；v0.1.0 已于 2026-11-25 发布；formula 在 [LemonCANDY42/homebrew-tap](https://github.com/LemonCANDY42/homebrew-tap)，用 `brew install LemonCANDY42/tap/compactlab` 安装（写全名时 Homebrew 只信任这一个 formula），tap 的 CI 在 macOS 和 Linux 上从源码安装、跑测试、做 audit。

### Phase 1：只读 MVP

菜单栏图标与状态、活跃会话、阈值表、重新校准、打开报告、登录启动、基本设置；Developer ID 签名并公证的构建（CI 里做），从第一版起就能发给别人试。
验收：连续运行 7 天不崩；内存和 CPU 达标；活跃会话的上下文数和日志一致（误差 < 1%）。

进展（2026-11-25，[app/](../app/README.md)）：功能都已做完。SwiftPM 包分两层：`CompactlabKit`（契约解码、引擎进程、调度、面板数据，43 个单测：共用 `tests/contract/` 夹具，进程测试用假引擎覆盖超时、取消、崩溃重启、乱码、忙锁）和 SwiftUI 应用。`scripts/package_app.sh` 打包，`--render-panel` 把面板画成 PNG，CI 用它在空 HOME 和 demo 数据上做启动冒烟。本机真实日志（40 个活跃会话）上首屏 2.4 s，应用常驻约 21 MB，watch 约 24 MB（峰值 33 MB）。
还差：
- 签名与公证：`App` workflow 已写好，在仓库加上 Developer ID 证书和 App Store Connect API key（见 app/README.md）后，推到 main 就出公证过的 zip；没有这些 secrets 时出 ad-hoc 构建。
- 验收里的“连续 7 天不崩”要实际跑 7 天；上下文数直接显示引擎的值，引擎已和全量解析逐个核对过（Phase 0 第 4 项）。
- bundle id 先用 `io.github.lemoncandy42.compactlab`（§7 第 5 项待填域名）。

### Phase 2：闭环

审阅页 + 应用 / 撤销、验证卡片、通知、漂移检测、同意与三档自动调整。
验收：在测试用 settings 文件上走完“建议 → 审阅 → 应用 → 撤销”，文件逐字节还原；并发修改时 `--expect-plan` 拒绝写入。

进展（2026-11-26）：做完，两项验收都有测试（`tests/test_engine_settings.py`；`swift test` 里的 `RealEngineTests` 用真引擎走一遍应用 → 撤销）。
- 引擎新增 `engine plan / apply / revert / history / verify / consent`（[ENGINE_API.md](ENGINE_API.md)），契约仍是第 1 版。`plan` 给每项修改的每日影响、数据量和单独的哈希，可以只应用其中一项；`apply` 在锁内重新规划，哈希不符就不写，并像自动应用一样记账（冷却期和“别人改过”的判断都算上它）；`history` 给出每个写过的键现在的值，`changed` 即漂移。
- 应用：面板第一行是建议（几项、每天省多少、“审阅…”）；审阅窗口逐项列出旧值 → 新值、相对现值或默认值的每日金额和分钟、天数和会话数、键和文件、完整 diff，可单项或全部应用，或“一周后再提醒”；面板下方是上次修改（生效中 / 已撤销 / 之后被改过）、验证结论和“撤销”。验证在修改满一天后每天最多跑一次，直到有定论，只扫修改前后的日志。
- 通知（每条只发一次，每类可关）：最近两次校准方向一致、且每天省 ≥ 2% 或 ≥ 2 分钟的建议（带“审阅”）；自动应用写了设置（带“撤销”）；compactlab 写过的值被别人改了；验证结论；连续 3 次校准失败。有待办时菜单栏图标带小圆点。
- 三档简化为两档：默认“先问我”（不点“应用”就不写）；“自动应用”= 引擎的 consent，仅 Claude Code、所有模型，沿用已有规则。“关”和“先问我”的区别只是有没有“应用”按钮，通知开关已经覆盖“只提醒”。
- 没做：压缩点持续偏离设定值的漂移提醒（引擎还不算这个）；在应用里改空闲压缩（`apply` 不写这个键，面板只显示结论）；对手动修改做验证（命令行 `compactlab verify --applied-at` 可以）。

### Phase 3：发布

DMG、Homebrew cask、Sparkle、中英本地化、无障碍检查；可选 WidgetKit 小组件；视需要评估内置 Python。

进展（2026-11-26）：
- 中英本地化：英文即键，`Resources/zh-Hans.lproj/Localizable.strings` 179 条，用语沿用本项目中文文档和 macOS 自己的说法；`app/scripts/check_strings.py` 在 CI 里检查每条界面文字都有译文、占位符个数一致。跟随系统语言，按应用改语言用系统设置，不另做语言菜单。
- 图标由 `scripts/make_icon.swift` 在打包时画出；`scripts/make_dmg.sh` 出磁盘映像；CI 有证书时公证 app 和映像，发布 GitHub release 时把映像和填好的 cask 传上去。cask 模板在 `app/packaging/compactlab-app.rb`（依赖同一 tap 的 compactlab formula）。
- 无障碍：每行合并成一个元素，图标和状态都有文字，状态不只靠颜色，审阅窗口 Esc 关闭。
- 不做：Sparkle（应用不联网，靠 `brew upgrade`）；WidgetKit（需要 app extension，纯 SwiftPM 建不了）；内置 Python（引擎单独安装更小、签名更简单）。
版本号已升到 0.2.0（引擎和应用同一版本号）；`app/scripts/release_check.sh` 检查装好的一对引擎和应用：引擎版本对得上、能改设置，经应用走一遍「审阅 → 应用 → 撤销」后设置文件逐字节复原，打包的应用打开后设置可写。发版顺序见 app/README.md「Releasing」：先 tag 和 release，再更新 tap 的 formula，用干净的 Homebrew 安装跑检查，最后才提交 cask，免得应用先于能改设置的引擎到用户手里。
0.2.0 已于 2026-11-26 发布，tap 的 formula 已更新到 0.2.0；`Release check` workflow 在全新的 runner 上从 tap 装引擎，配上同一 tag 打包的应用，「审阅 → 应用 → 撤销」通过。
签名和公证（2026-11-27）：v0.2.0 release 里已经有公证过的磁盘映像和 cask，cask 也提交到了 tap（`brew install --cask LemonCANDY42/tap/compactlab-app`），tap 的 CI 会安装它并检查 Gatekeeper。还差：用一周验收 Phase 1。
面板改版（2026-12-01）：面板开头显示「与默认阈值相比」最近 7 天或 30 天省了多少（按 list price 的金额和分钟，来自回放），一条累计曲线和每天的柱子；下面是日志里每天的到阈值压缩和空闲压缩，虚线是默认阈值下的次数。活跃会话和阈值表折叠成一行，点开再看；底部改成图标按钮。菜单栏图标旁可以选择不显示、显示最满会话的百分比，或显示每天省下的钱。引擎的 `result` 为此给每组加了 `current_vs_default` 和按天的 `daily`（契约第 1 版，只增字段）。

## 6. 其他优化建议（不做应用也值得做）

按优先级：

1. ~~**Codex 时间模型爆掉。**~~ 已修。根因有三层：适配器不认 `custom_tool_call`/`custom_tool_call_output`（30 天 24,107 次 `exec`），只数到 `{"accepted":true}` 这类小回执；Codex 先写工具输出再写 `token_count`，原来的延迟口径要么是工具运行时间要么是 0；找回时间用“全部工具结果的中位数”去除先验的找回 token，单位不一致。另外加了“收益不超过 2% 容差就保持默认”的规则（和选点规则一致）。
2. ~~**空闲压缩建模。**~~ 已完成：识别、回放（摘要读取与输出计费、回来时更小的上下文、找回成本、没回来的会话白做的摘要）、开/关两种状态的全局建议、`recommend` 片段、`verify` 分开计数。
3. ~~**`verify` 误导结论。**~~ 已修：阈值没碰到时给出 `untouched`；成本里补上日志不记的压缩请求。
4. ~~**缓存。**~~ 已修（Phase 0 第 3 项）：原来 1 GB 峰值、231 MB 单文件整写，旧版 257 MB 没删，`cache clear` 只删当前版本，缓存里有转写片段。现在每个日志一行、增量写入，旧版本自动删除，`cache clear` 删所有版本，缓存里没有对话原文。
5. ~~**`lens.json` 被单 harness 的运行覆盖。**~~ 已修（Phase 0 第 6 项）：原来只剩 dsh。现在每个 harness 保留最近一次的结果，单 harness 的运行只替换它自己。
6. **新模型没有阈值、没有价格。** 已做：模型 ID 按厂商和平台归一（Bedrock / Vertex / OpenRouter / Azure），没有价格时借同族最接近的型号并标注，`pricing auto on` 后后台在出现新模型时自动下载公开价格；`simulate` 列出借用价格的模型，以及没有单独设置、会话又到得了阈值的 Claude Code 模型（数据不足 3 天时给出参照值）。
7. **发布卫生。** PR #5 已绿 3 周没合；Dependabot 两个；v0.1.0 没打；没有 PyPI 和 Homebrew。应用要依赖可安装的引擎，这一步是前置。
8. **测准 recall。** lite 模式的 recall 是假设曲线，仍是可信度最大的缺口。在真实会话样本上跑一次 deep 模式，结果好坏都发布。
9. **订阅用户的口径。** 本机 100% 是 1 小时缓存，大概率是订阅；美元只是尺子。能读到额度窗口时（例如本机装了 CodexBar，读它的 CLI JSON），把影响折算成 5 小时 / 7 天额度的占比，而不是自己再做一遍用量统计。

## 7. 已定与待定

已定（2026-11-23，按推荐）：

1. 引擎分发：v1 要求用户安装 CLI（uv tool / Homebrew formula），应用负责发现与版本握手；内置 Python 留到 Phase 3 再评估。
2. 面板默认显示项目名，设置里可关。
3. Codex 纳入“应用 / 撤销”，只写全局键（`apply` 已支持）；自动调整默认只对 Claude Code 开放。
4. 最低系统 macOS 14。
5. 应用名沿用项目名 compactlab（菜单栏和 Dock 外显示为 “compactlab”），bundle id 形如 `<你的域名>.compactlab`。

6. 有 Apple Developer ID：Phase 1 起用它签名、开 Hardened Runtime 并公证；Sparkle 更新和 Homebrew cask 在 Phase 3 接上。证书和公证凭据只放 CI 的加密变量，不进仓库。

待定：无。
