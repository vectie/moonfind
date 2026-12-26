<img align="right" src="assets/moonfind.svg" width="88" height="88" alt="MoonFind" />

# MoonFind

[English](README.md)

> **通用循证研究领域包 · 交付验证 Alpha 阶段。** 关于数据源许可、恶意文档隔离、闭环路径与发布门禁，请参阅 [产品契约](docs/PRODUCT_CONTRACT.md)。

MoonFind 是 MoonSuite 面向通用循证研究任务的领域包。它的核心目标是将一份研究简报转化为可直接打开使用的交付文件包，并附带来源链接、校验回执与明确缺口说明。通用任务主线负责保存简报、交由 MoonClaw 规划并执行、回收最终产出文件，并在核验字节内容与验收证据后签发交付清单。已有专项主线则围绕研究问题持续追踪并归一化论文，委托 MoonClaw 生成带引用的摘要与可证伪构想，经 MoonTown 组织跨论文书讨论，再将人工评审结论送入 MoonBook Bookkeeper 参与 Three-Gap 学习。路线优先级详见 [实施计划](docs/IMPLEMENTATION_PLAN.md) 与 [ClawsGO 对比说明](docs/CLAWSGO_COMPARISON.md)。

首个垂直方向是基于 arXiv 的人形机器人模型研究。领域语义归入 `humanoid/`，通用任务与交付契约留在 `research/`。整套项目采用原生 MoonBit 编写，前端界面基于 Rabbita，不依赖 Python 运行时，也不引入第二套 Agent 运行时。

## 职责与边界

MoonFind 掌管研究任务接入、输出验收标准、证据准入、基于来源的综合整理、产物装配、交付校验与评审状态管理。具体领域特化留在各自包内。

- **单一执行运行时**：MoonFind 不直接调用模型供应商接口，也不自行安装能力或批准自身产出。MoonClaw 是唯一的 Agent 运行时，模型构想在获得证据与具名人工评审前都只是提案。
- **跨产品分工**：MoonTown 负责跨论文桥接质询与公共条目发布策略，MoonBook 负责已采纳知识与 Bookkeeper 闭环，MoonFlow 负责金丝雀或影子激活与工作流执行，MoonChat 承接负责人与干系人审批决策，MoonGate 与 MoonLib 担任支撑组件，MoonEdit 与 MoonLeaf 保持纯库形态，MoonFish 不纳入机器人研究书范围。
- **文档与数据源安全**：正文全文进入 Agent 数据包前，必须经过许可审查、与 PDF 摘要绑定的离线隔离处理、移除活动内容、通过体积与页数限制，并附带页码或章节定位。仅含摘要的证据不能冒充全文审阅。Crossref、OpenAlex、Semantic Scholar 及授权全文接口默认拒绝，需具名评审录入可用条款后才可放行。
- **本地准备与正式交付的界限**：离线简报编辑、本地导入、表格清洗、JSON 筛选与摘录备忘都属于本地证据准备。它们不会触发远程抓取、供应商调用或自动研究，也不能替代原生交付清单校验与具名科研验收。

## 核心能力

### 通用研究任务与文件交付

通用任务以可读可用文件作为首要交付结果，覆盖文献综合、本地语料分析、方案对比、证据简报与实验规划等形态，并以 `moonfind.research-job.v1` 与 `moonfind.delivery-manifest.v1` 契约约束简报与验收回执。

- 任务目录位于 `.moonsuite/products/moonfind/jobs/<job-id>/`，支持粘贴文本、CSV、JSON、BibTeX，也支持抓取 arXiv 元数据与摘要、捕获公开 HTTPS 页面或 PDF 快照（附检索记录与摘要），或直接将本地文件放入 `input/`。
- MoonClaw 在独立工作区挂载简报与输入并写入 `outputs/`。刷新已完成任务后，界面展示真实文件列表、字节大小、SHA-256 摘要及缺失文件名，支持文本与图片内联预览、PDF 浏览器打开，以及 **Download complete ZIP bundle** 一键打包简报、源快照、产出文件、证据与交付记录。
- **Revise** 会基于上一版产出与原始来源创建子任务，完整保留历史版本。任务在规划前会持久化 Cowork 会话并记录提案与运行 ID，便于重启重连。如果 MoonClaw 因缺少信息暂停，界面会显示等待原因，并通过 **Resume run** 在同一运行上下文中继续。
- **Verify delivery** 会依据 `delivery-evidence.json` 核查文件存在性、证据引用、逐项验收标准及最新文件字节，通过后签发 `delivery-manifest.json`。该清单表示文件包已具备人工审阅条件，而非科学结论已获认可。一旦输出文件改动，界面会标记清单过期。

### 离线研究简报与本地证据工作台

Rabbita 离线工作台位于 `/apps/moonfind/briefs`，支持在不连接供应商的前提下整理多源材料、保存不可变修订并导出完整卷宗（详见 [离线简报指南](docs/OFFLINE_BRIEFS.md)）：

- **文献与书目**：导入本地 [BibTeX](docs/BIBTEX_BIBLIOGRAPHIES.md)、[CSL JSON](docs/CSL_JSON_BIBLIOGRAPHIES.md) 与 [PubMed/MEDLINE NBIB](docs/NBIB_INTAKE.md) 书目卡片，支持按标题、作者、年份、DOI 等检索筛选，并导出阅读清单或带注释的 [阅读报告](docs/ANNOTATED_READING_REPORT.md)。
- **表格证据（CSV）**：支持 [CSV 证据表浏览](docs/CSV_EVIDENCE_TABLES.md)、[单元格修订工作副本](docs/CSV_CELL_CORRECTIONS.md)、[分类值重编码](docs/CSV_CATEGORY_RECODING.md)、[按精确键合并重复记录](docs/CSV_RECORD_CONSOLIDATION.md)、[宽表问卷转长表](docs/CSV_SURVEY_UNPIVOT.md)、[数值列汇总](docs/CSV_NUMERIC_SUMMARIES.md) 以及 [双表精确连接](docs/CSV_EVIDENCE_JOIN.md)，所有派生表均保留原始文件与单元格溯源。
- **结构化记录（JSON / JSONL）**：支持 [JSON 证据浏览](docs/JSON_EVIDENCE_EXPLORER.md)、[嵌套字段透视](docs/JSON_NESTED_FIELD_LENS.md)、[双条件人群筛选](docs/JSON_EVIDENCE_COHORTS.md)、[双快照差异对比](docs/JSON_SNAPSHOT_COMPARISON.md)、[嵌套字段投影为 CSV](docs/JSON_PROJECTED_CSV.md)、[数组与映射展开为 CSV 观测行](docs/JSON_CHILD_OBSERVATIONS.md) 及 [选中记录 NDJSON 导出](docs/SELECTED_NDJSON_OUTPUT.md)，保留原始数字字符串字面量与定位指针。
- **订阅、书签、邮件与聊天记录**：支持本地 [RSS 2.0](docs/LOCAL_RSS_RESEARCH.md) 与 [Atom](docs/LOCAL_ATOM_RESEARCH.md) 订阅文件、Netscape 格式 [浏览器书签](docs/RESEARCH_BOOKMARKS.md)、受限大小的本地 `.eml` 邮件及 [Slack 频道导出](docs/SLACK_CHANNEL_EVIDENCE.md)。原始字节保持惰性，不触发外链加载。
- **访谈字幕与引文摘录**：导入 [WebVTT](docs/WEBVTT_TRANSCRIPTS.md) 与 [SubRip (SRT)](docs/SUBRIP_TRANSCRIPTS.md) 字幕提取带时间码的引文，可建立不覆盖原稿的 [字幕修订副本](docs/TRANSCRIPT_CORRECTIONS.md)，也可在 [证据片段备忘录](docs/EVIDENCE_PASSAGE_MEMO.md) 中归集支持与冲突段落，或基于本地卷宗在 [离线方案对比表](docs/OFFLINE_CHOICES.md) 中记录备选方案、不确定性与下一步实验。
- **评审草稿保护**：研究工作台的 [精确结果评审草稿](docs/REVIEW_DRAFTS.md) 会在浏览器本地自动暂存选中的综合 ID、理由与 Three-Gap 字段，重载时仅恢复匹配的 Book、运行记录与源摘要，且恢复草稿绝不会自动提交评审。

### 专项证据闭环、检索适配与跨套件编排

专项研究闭环遵循以下链路：

```text
Research watch
  → arXiv point-in-time paper records
  → deterministic domain relevance ranking
  → MoonClaw gpt-5.6-sol analysis packet
  → evidence-backed summaries, claims, questions, ideas
  → MoonTown research salon across paper-books
  → named-human review
  → MoonBook outcome binding
  → Bookkeeper Three-Gap analysis
  → reviewed capability proposal
  → MoonFlow canary/shadow activation
  → next MoonClaw run resolves the assigned capability
  → observed experiment outcome returns to Bookkeeper
```

- **公共条目检索适配器**：[Public listing search adapter](docs/PUBLIC_LISTING_SEARCH_ADAPTER.md) 针对 MoonTown 已脱敏的 `moonsuite.public-listing.v1` 卡片执行确定性、可解释的自然检索，不介入推荐、赞助或消息策略。
- **跨套件 63 阶段机器人意图图**：支持向目标 MoonBook 发布 63 阶段机器人期望图（`flow/desired-graph.json`），经 `project_desired_graph` 严格对照健康能力目录后才会投影出 `moonsuite.work-model.v1`（`flow/work-graph.json`）。缺失或过期的操作会整体阻断导入，仓内附带的 43 操作目录与请求集仅用于确定性预检，不能当作生产健康证明。

## 架构与目录布局

MoonFind 遵循 MoonSuite 产品标准 v2，核心目录分工如下（详见 [产品结构说明](docs/PRODUCT_STRUCTURE.md)）：

| 职责分层 | 路径 | 边界说明 |
| --- | --- | --- |
| 研究领域核心 | `research/`, `humanoid/`, `series/`, `hardening/` | 通用任务与交付契约、证据准入、综合记录、领域特化与系列意图图 |
| 应用与评审层 | `app/`, `closed_loop/`, `host/` | 持久化投影与具名评审准备 |
| 数据源与执行适配 | `arxiv/`, `providers/`, `pack_adapter/`, `adapters/moonflow/` | 许可感知采集与通用可执行接缝 |
| 公共目录检索 | `public_search/`, `providers/public-listing-ranking.port.json` | 脱敏公开卡片准入与确定性自然排序 |
| 领域包契约边界 | `pack.json`, `schemas/`, `workflows/` | 版本化工具声明、交接契约与工作流模板 |
| 可视化应用 | `ui/rabbita-moonfind/` | Rabbita 研究工作台与场景目录界面 |
| 组合入口 | `cmd/` | 原生 UI 宿主与 CLI 工具入口，不复制研究策略 |
| 质量与验收 | `docs/qualification/`, 各包 `*_test.mbt` | 常规旅程测试、恶意输入拒绝、崩溃恢复与回执回传 |

## 快速开始

### 启动通用研究任务工作台

先构建 Rabbita 前端，再启动原生 UI 宿主：

```bash
cd ui/rabbita-moonfind && npm run build && cd ../..
moon run cmd/ui_host --target native -- --workspace "$HOME/Research" --port 4313
```

在浏览器打开 `http://127.0.0.1:4313/apps/moonfind/jobs`。如需通过 MoonClaw 运行已保存简报，请设置 `MOONCLAW_GATEWAY_BASE` 或传入 `--moonclaw-gateway`。如果网关开启了鉴权，再设置 `MOONCLAW_GATEWAY_TOKEN`。

需要触发 **Verify delivery** 时，在任务目录的 `job.json` 同级写入 `delivery-evidence.json`（格式见 [交付证据 Schema](schemas/delivery-evidence.schema.json)）：

```json
{
  "contract_id": "moonfind.delivery-evidence.v1",
  "job_id": "job-123",
  "outputs": [{
    "output_id": "report.md",
    "evidence_refs": ["evidence/sources.md"],
    "checks": [{
      "criterion": "Answers the research objective",
      "status": "passed",
      "evidence_ref": "evidence/sources.md"
    }]
  }]
}
```

前端开发调试可单独进入 `ui/rabbita-moonfind` 执行：

```bash
cd ui/rabbita-moonfind
npm install
npm run build
npm run dev
```

### 运行完整确定性夹具与 UI-to-UI 验收

```bash
moon run cmd/main -- run-fixture /tmp/moonfind-workspace fixtures
moon run cmd/main -- status /tmp/moonfind-workspace humanoid-cross-paper-demo
moon run cmd/main -- export-ui /tmp/moonfind-workspace humanoid-cross-paper-demo ui/rabbita-moonfind/public/moonfind-workspace.json
```

运行产物会写入 `.moonsuite/products/moonfind/runs/<run-id>/`，包含归一化并排序后的论文集、绑定 `gpt-5.6-sol` 与 `moonfind.humanoid.synthesis` 的 MoonClaw 指令、分析与评审状态、MoonTown `research-salon` 场景及交接包、MoonBook Bookkeeper 候选交付件、MoonFlow 能力观测与 Rabbita 工作区投影。

做跨产品 UI-to-UI 验收时，可使用 `prepare-fixture` 停在 `human-review` 阶段，再按 [UI-to-UI 验收指南](docs/qualification/UI_TO_UI_USE_CASES.md) 走通 MoonTown、MoonChat 与 MoonBook 流程：

```bash
MF_QUAL="$(mktemp -d /tmp/moonfind-ui-qualification.XXXXXX)"
moon run cmd/main -- prepare-fixture "$MF_QUAL/suite" fixtures
```

### 实时 arXiv 采集、全文准入与故障恢复

```bash
moon run cmd/main -- prepare-live ~/Research moonfind-2026-07-20
moon run cmd/main -- complete ~/Research moonfind-2026-07-20 analysis-result.json
moon run cmd/main -- review ~/Research moonfind-2026-07-20 human-review.json
```

全文材料进入数据包前需记录 `moonfind.full-text-evidence.v1` 并由 `resume` 重建缺失数据包：

```bash
moon run cmd/main -- record-fulltext ~/Research moonfind-2026-07-20 full-text-evidence.json
moon run cmd/main -- resume ~/Research moonfind-2026-07-20
moon run cmd/main -- validate-provider provider-policy.json use-request.json
```

### 执行 MoonTown 交接与发布机器人意图图

跨产品执行 MoonTown 讨论并回灌回执与归约结果：

```bash
RUN_DIR="$HOME/Research/.moonsuite/products/moonfind/runs/moonfind-2026-07-20"
RECEIPT="/tmp/moonfind-2026-07-20-moontown-receipt.json"

cd ../moontown
moon run src/cmd/main -- civic protocols pattern-handoff \
  "$RUN_DIR/moontown-handoff.json" "$RECEIPT" "$HOME/Research/.moontown"

cd ../moonfind
moon run cmd/main -- ingest-moontown \
  "$HOME/Research" moonfind-2026-07-20 "$RECEIPT" \
  "$HOME/Research/.moontown/books/wenyu-social-square/raw/bootstrap/civic-communication-results.json"
```

向目标 MoonBook 发布 63 阶段机器人期望图（示例时间戳仅在仓内合成目录健康窗口内有效）：

```bash
moon run cmd/main -- publish-robotics-graph \
  /path/to/moonbook \
  fixtures/humanoid-robotics-requests \
  fixtures/humanoid-robotics-capability-catalog.fixture.v1.json \
  2026-07-31T12:00:00Z
```

## 验证命令

日常开发与发布前检验使用以下 MoonBit 命令：

```bash
moon check --target native
moon test --target native
moon info
moon fmt
```

针对本地邮件解析与 UI 控制器测试，也可单独运行：

```bash
node --test scripts/test_email_source.mjs
```

## 关键文档

- [产品契约（PRODUCT_CONTRACT.md）](docs/PRODUCT_CONTRACT.md)：产品定位、能力矩阵、文档安全要求、闭环契约与发布门禁
- [产品结构（PRODUCT_STRUCTURE.md）](docs/PRODUCT_STRUCTURE.md)：模块分层与 Rabbita 工作台边界
- [文档索引（docs/README.md）](docs/README.md)：各类数据格式导入、检索与分析指南总览
- [实施计划（IMPLEMENTATION_PLAN.md）](docs/IMPLEMENTATION_PLAN.md)：阶段状态与外部依赖就绪情况
- [职责与可测试性（RESPONSIBILITY_AND_TESTABILITY.md）](docs/RESPONSIBILITY_AND_TESTABILITY.md)：MoonClaw、MoonFlow、MoonTown 与 MoonBook 的边界及分层测试模型
- [执行与能力真相（EXECUTION_AND_CAPABILITY_TRUTH.md）](docs/EXECUTION_AND_CAPABILITY_TRUTH.md)：重启安全的已安装包到 MoonClaw Cowork 调用链路
- [UI-to-UI 验收用例（UI_TO_UI_USE_CASES.md）](docs/qualification/UI_TO_UI_USE_CASES.md)：可复现的跨产品研究闭环验收步骤
