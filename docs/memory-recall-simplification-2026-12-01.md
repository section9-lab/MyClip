# Memory 召回简化：触发器、新近度、重要性、MMR 与 RRF

状态：已实施（2026-12-01）。本文是执行前的方案，执行结果与验证见文末。

## 一句话

把召回从“两路分数手工归一化 + 两跳图传播 + 11 个常量”收敛为
**RRF 融合（页 / 段落）+ 新近度 × 重要性 + MMR + 触发器召回**，
删掉图传播与 `via`，排序 / 召回常量压到 7 个。

## 一、目标与非目标

### 目标

1. **Trigger 召回**：用固定词表命中用户的日常说法，返回少量常驻要点（curated 层）。
2. **新近度**：Daily 按 30 天半衰期衰减；根文件与 Wiki 页常青。
3. **重要性**：事实行可标注 `<!-- importance: 1..10 -->`，作为排序乘数；缺失中性。
4. **MMR**：λ=0.7 的 Jaccard 去重，避免同一件事的多条近重复片段占满结果。
5. **RRF + 删图传播**：页 BM25 与段落 BM25 各按名次贡献分数；删掉 `GraphConstants`、
   `GraphEdge`、种子/一/二跳、`activation`、`MemoryHop`、`via`。

### 非目标

- **不接 QMD**。OpenClaw 已移除 QMD（`docs.openclaw.ai/concepts/memory-qmd`：“QMD has been removed”），
  且 QMD 本身是 BM25 + 向量 + HyDE + RRF + LLM 重排，比现状更重。
- **不引入向量**。`docs/memory-vector-retrieval-design-2026-09-23.md` 第十节：LoCoMo 测试集多跳未过门槛。
- **不做客户端 hook 注入**。见第二节的硬约束。

## 二、硬约束：MCP 拓扑下做不到“自动注入”

OpenClaw 的 trigger 注入发生在**它自己的回复链路**里：每条入站消息先过一遍 trigger 预筛，
命中后把 ≤3 条要点塞进隐藏上下文。MyClip 是一个 stdio MCP server：

- 客户端只在 `initialize` 和 `tools/call` 时说话（`MyClip/Core/MCP/MemoryMCP.swift:89-131`）；
- server 看不到用户的原始消息，也没有“每条消息”这个事件。

因此本方案实现的是**可达的等价物**：

| OpenClaw | MyClip 本方案 |
|---|---|
| 每条消息自动预筛、自动注入 | `memory_recall(message)` 工具：Agent 把用户原话传进来，返回 ≤3 条命中要点 |
| 只能注入 curated 层 | 只返回根文件 `Memory.md` / `Profile.md` / `Now.md` |
| 阈值 0.65、最多 3 条 | 同左 |

**限制**：效果取决于客户端是否按 instructions 调用 `memory_recall`。
真正的自动注入需要客户端 hook（Claude Code 的 `UserPromptSubmit` 可做，Codex 没有等价面），
不在本次范围内。

## 三、设计

### 3.1 标注格式

沿用 `<!-- myclip-event ... -->` 的注释风格，新增两种行内/独立注释：

```markdown
<!-- trigger: 发布流程, release checklist, 上线前检查 -->
- 发布前必须跑 benchmark 和 lint。 <!-- importance: 9 -->
```

- `trigger`：逗号或分号分隔，最多 12 个，单个 ≤80 字；丢弃 1 字词。
- `importance`：1–10 的整数，越界忽略。
- 两者都不进入全文索引、不出现在片段里（用等长空格抹掉，保持 `startOffset` 语义）。
- 独立成行时，标注作用于**下一段**；行尾时作用于**当前段**。

### 3.2 Trigger 匹配

- 大小写不敏感。
- 拉丁词：按分词后的完整词匹配，覆盖率达到 0.65 即命中。
- CJK（Han / Hiragana / Katakana / Hangul）：按子串匹配（与 OpenClaw 的规则一致，中文不用空格分词）。
- 条目内多个 trigger 取最高分；跨段取最高分的那一段作为返回的 `fact`。

### 3.3 排序

```text
pageRank    = 按页 BM25 的名次（1 起）
passageRank = 按最佳段落 BM25 的名次（1 起）
rrf         = 0.6/(60+pageRank) + 0.4/(60+passageRank)
score       = rrf × recency × importance
order       = tier（0 标题全等 / 1 别名全等 / 2 标题包含 / 3 正文短语 / 4 其他）→ score ↓ → updatedAt ↓
```

| 常量 | 值 | 理由 |
|---|---:|---|
| `rrfK` | 60 | RRF 常用值，压住名次差 |
| 页 / 段权重 | 0.6 / 0.4 | 与旧实现的 0.5/0.5 接近；段落在长页里救回单条事实 |
| 词覆盖乘数 | `0.5 + 0.5 × 命中词/查询词` | 避免短页面靠单个高频词压过命中两个词的页面；有界，不取代 RRF |
| 半衰期 | 30 天 | 与 OpenClaw 固定值一致 |
| importance 乘数 | `1 + (n-5)×0.05`，夹在 0.8…1.25 | 有界，不会让标注压过相关性 |
| MMR λ | 0.7 | 与 OpenClaw 一致：相关性偏置 |
| 片段预算 | 2 × 300 字 | 沿用 09-23 评测选定值 |

常青规则：根文件与 `Wiki/**` 不衰减；`Daily/**` 从文件名 `YYYY-MM-DD` 取日期，
缺失时退回 `observed_at`，再退回 `updated_at`。

tier 没有压成两档：标题全等、别名全等、标题包含、正文短语四个信号各有稳定语义，
其中短语命中是 `testCompleteBodyPhraseOutranksRepeatedScatteredWords` 的回归点，删掉会让重复词压过整句。

### 3.4 MMR

候选池取 `max(limit×3, 20)`，为每个候选生成片段后贪心选择：

```text
pick = argmax( λ × score/maxScore − (1−λ) × maxJaccard(pick, selected) )
```

Jaccard 用片段的分词集合；不改分数、不改阈值。

## 四、接口与兼容性

| 变化 | 影响 |
|---|---|
| `memory_search` 删除 `via` 字段 | MCP 输出变更；`Prompts/recall/tools-read.json`、`Prompts/recall/mcp.md`、测试同步 |
| 新增 `memory_recall(message, limit≤3)` | 只读；与 `memory_search` 共享触发器索引 |
| `memory_passages` 增加 `triggers` / `importance` | schema `user_version 17 → 18`，首次同步自动重建派生表 |
| `links` 保留 | 多跳改由 Agent 跟 `memory_get` 的 links/backlinks（`MemoryGraphSearch.swift` 的 `shownLinks` 不依赖图传播） |
| 图传播删除 | `memorySearch` 不再返回链接扩展结果；评测 09-23 已证明无收益 |

## 五、改动清单

| 文件 | 内容 |
|---|---|
| `MyClip/Core/Memory/MemoryPassage.swift` | 标注解析、抹除、`triggers`/`importance` 字段 |
| `MyClip/Core/Storage/LibrarySchema.swift` | v18 迁移 + 建表列 |
| `MyClip/Core/Memory/MemorySearch.swift` | 删 `RankingConstants`；RRF 排序 |
| `MyClip/Core/Memory/MemoryRecall.swift`（原 `MemoryGraphSearch.swift`） | 删图传播/`MemoryHop`；新增触发召回；MMR |
| `MyClip/Core/Memory/MemoryRanking.swift` | 常量、衰减、重要性、MMR |
| `MyClip/Core/Memory/MemoryTrigger.swift` | 触发器匹配与 `memory_recall` 查询 |
| `MyClip/Core/MCP/MemoryMCP.swift` | 新工具、删 `via`/`hop` |
| `Prompts/recall/*`、`Prompts/shared/review-writing.md` | 工具描述、instructions、写入标注规则 |
| `MyClip/Core/Prompt/*` | `GraphConstants` → `RecallConstants` |
| `Tests/...` | 更新 `via` 断言，新增触发器/衰减/重要性/MMR 测试 |

## 六、验收

```bash
swift build
bash Scripts/test.sh lint
bash Scripts/test.sh core
bash Scripts/test.sh benchmark
```

- 排序类回归：`MemorySearchTests` 的别名、短语、多词、时间过滤断言保持通过。
- 图传播删除后：`testSearchReachesLinkedMemoriesWithTheirFactLines` 改为“只返回直接命中，
  `links` 指向被链接页”。
- 新测试覆盖：标注不进入全文索引、CJK/英文触发器、根文件限定、Daily 衰减排序、MMR 贪心。

**评测数据不在本机**（`benchmark/data` 为空），本次无法复跑 LoCoMo / LongMemEval；
上线前应在有数据的机器上跑：

```bash
swift build -c release --product myclip-mcp
PYTHONDONTWRITEBYTECODE=1 python3 -m benchmark.retrieval \
  --dataset locomo --data benchmark/data/locomo10.json \
  --costs 5:10 --output benchmark/runs/2026-12-01/locomo-simplified
```

验收线（取自 `benchmark/docs/memory-recall-benchmark-2026-09-23.md` 的“关闭图传播”行）：
整体 all@5 ≥ 80%，MRR ≥ 0.687，多跳不低于噪声范围。

## 七、回滚

单一 commit 可回滚。schema v18 只新增两列，旧版本可忽略；回滚后旧代码读取
`memory_passages` 的 8 列 INSERT 会失败，因此回滚需同时把 `user_version` 保持 ≥18
并重建派生表（`vault_meta.search_rebuild=1`）。

## 八、执行结果（2026-12-01）

### 验证

| 命令 | 结果 |
|---|---|
| `swift build` | Build complete |
| `swift build -c release --product myclip-mcp` | Build complete（21.6s） |
| `swiftlint lint --strict --config .swiftlint.yml` | 0 violations / 189 files |
| `swift test` | **428 tests, 9 skipped, 0 failures** |
| `bash Scripts/test.sh benchmark` | 13 tests, OK |

新增 `Tests/MyClipCoreTests/Memory/MemoryRecallTests.swift` 8 个用例：标注解析与隔离、CJK/英文触发器、只召回根文件、Daily 衰减、importance 上下界、页面最高 importance、MMR 贪心、v17→v18 迁移。

### 端到端（真实 `myclip-mcp` 二进制）

```
memory_recall("我们什么时候走发布流程？")
→ { path: "Memory.md", trigger: "发布流程", importance: 9,
    fact: "- 发布前先跑 benchmark 和 lint。" }

memory_search("发布流程")
→ { path: "Memory.md", snippet: "- 发布前先跑 benchmark 和 lint。", sourceIDs: [] }
```

无 `via` 字段；片段里不含 `<!-- trigger -->` / `<!-- importance -->` / `<!-- myclip-event -->`。

### 与方案的偏差

1. **tier 保留 0–4**：标题全等、别名全等、标题包含、正文短语、其他。原计划压缩到 3 档，
   但 `testCompleteBodyPhraseOutranksRepeatedScatteredWords` 证明短语档不能删。
2. **新增词覆盖乘数**：`0.5 + 0.5 × 命中词/查询词`。纯 RRF 会被短页面上的单个高频词
   压过命中两个词的页面（`testQueryWithSeveralTermsRanksTheMemoryHoldingAllOfThemFirst`）。
3. **Trigger 以工具而非自动注入交付**：MCP server 看不到用户消息，见第二节。

### 未验证

- **LoCoMo / LongMemEval 未复跑**：本机 `benchmark/data` 为空（`ls benchmark/data` 无输出）。
  验收命令与门槛见第六节。
- **Claude Code / Codex 的实际调用行为未测**：需要客户端会话；instructions 已改为先调
  `memory_recall`，但客户端是否遵循不在自动化测试范围内。

### 工作区提示

本次任务没有触碰以下文件，但它们在执行期间出现了未提交改动（时间戳 22:48，早于本方案的
`MemoryRanking.swift`）：`MyClip/App/Model/MyClipModel.swift`、`MyClip/App/MyClipApp.swift`、
`MyClip/App/MyClipRootView.swift`、`MyClip/Features/Memory/KnowledgeLibraryView.swift`。
这些改动把搜索框移进 Memory 目录并删除 `supportsSearch`，与本方案无关；请单独确认保留或回滚。
