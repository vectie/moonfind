# 复用公开披露和原文页

`cmd/dataset` 提供 `disclosures`，供 MoonTown 等调用方选择检索对象。MoonFind 负责取回文件、抽取相关页和复用缓存。调用方解释原文、比对事实和选择下一轮问题。

```sh
moon build --target native cmd/dataset
F="$PWD/_build/native/debug/build/cmd/dataset/dataset.exe"
R="$(mktemp -d)"
DAY="$(date +%F)"
Q='{"issuer":"688605","form":"2025年年度报告","terms":["拓荆科技","腔体"]}'
"$F" "$R" disclosures "$DAY" "$Q"
"$F" "$R" disclosures "$DAY" "$Q" --offline
"$F" "$R" disclosures "$DAY" '{"issuer":"","form":"背照式","terms":["背照式","晶合集成"]}'
```

本地需要 curl 和 Poppler 的 pdftotext。日期用于区分索引缓存，不提供历史时点回放保证。重放要保留原始缓存。离线模式只读已有材料，缺失时返回错误或文件失败记录。

## 生产设施与建设地点

在 disclosures 查询中加入 `"focus":"facility"`。跨企业检索会优先读项目进展、问询回复和运营披露，正文须含查询名称。同页有多处命中时，比较上下文，按地址、产线、能力、工艺、进度及客户供应商等线索保留不同的页。单份文档最多九页。普通检索保持原排序。标题或页命中不能单独作为厂区归属、实际生产或供货的结论。

仅索引命中时，可用 `"focus":"facility-retry"` 复查跨公司查询。只尝试索引摘要、标题或披露人连续出现名称的文件，优先有生产线、厂房或投产描述的资料。索引高亮和摘要仅用于排序。运行 `revisit` 时用 `facility-operations` 与 1 至 8 个厂名即可在已校验的披露正文中比较同页多次出现的上下文，保留验证、通线、停产和风险量产等限定词。

```sh
"$F" "$R" disclosures "$DAY" '{"issuer":"","form":"中芯京城","terms":["中芯京城","晶圆","产线"],"focus":"facility"}'
"$F" "$R" revisit '{"focus":"facility-address","terms":["英寸","晶圆厂","晶圆代工","芯片制造"]}'
"$F" "$R" revisit '{"focus":"facility-operations","terms":["中芯京城","安意法"]}'
```

第二个命令在已有披露缓存中对照原索引和摘要重查生产地点，只读本地资料。terms 用于限定行业，避免只用“生产线”等泛称。结果优先含有厂区、实施地点及地块的段落，最多 18 份文件、每份三页。matches 是有地点线索的文件数。rejected 记录未通过本地读取检查的缓存项。空结果仅表示当前检索范围未命中。

## 重查原文

`revisit` 只读 MoonFind 已缓存的披露正文。J 指向 MoonTown 的研究记录，R 指向配套的 find 目录，F 沿用上面的构建路径。

```sh
J="../moontown/.moontown/semiconductors/research.json"
R="$(dirname "$J")/find"
Q="$(jq -c '{files:([.notes[].evidence[]|select(.kind==null)|{code,issuer,title,date,url,digest}]|unique_by(.url)|.[:96]),terms:[]}' "$J")"
"$F" "$R" revisit "$Q"
Q="$(jq -c '{files:[.product.selection.evidence[0]+{near:186}],terms:["直销","电子标签驱动芯片"]}' "$J")"
"$F" "$R" revisit "$Q"
```

每次最多传 96 份既有披露。核对缓存正文摘要后去重。缺文件或摘要不一致时记录在 failures 中，不按来历不明的网址下载。空词表按可能含具体型号的页面排序，最多返回 16 份文件。有词表时按正文匹配排序，最多返回 5 份文件。每份可带从 1 起算的 PDF 页号 near 补读相邻页，补充片段每页最多 1250 字。第二个例子使用 JD79657 研究中的直销跨页表，换产品时按其实际页号选取。

## 披露查询

- issuer 可填六位代码或披露简称。巨潮资讯返回的披露人必须匹配。代码查询没有对应记录或主索引读取失败时尝试东方财富。form 指定公告标题词，如 2025年年度报告。招股说明书等非年报可按发布年份筛选。
- issuer 为空时，form 用作巨潮跨公司全文检索词，允许发现新的披露主体。terms 提供 1 至 8 个正文词，每个 2 至 32 字，优先放最有辨识力的词。不能传入任意抓取网址。
- 返回 index、index_digest、query、epoch 与 matches，另列 attempts、failures 和 documents。每个文档包含代码、披露人、标题、日期、URL、抽取正文的 digest 与 passages。page 从 PDF 第 1 页起算，可能与印刷页码不同。
- 单次最多尝试 3 个文件，保留最多 2 个有命中的文档，每份最多 4 页。热门词、扫描件、表格断行和索引截断都可能漏查。摘要或镜像重复不能增加独立证据数。
- 索引按日期和查询缓存，文件正文按来源复用，短暂并发争用时等待已有采集完成。不要公开整个缓存。跨批次比对可保留原文页、披露日期、URL、文本摘要和当批的索引摘要。

## 按缺口查找并复用公开资料

同一套 F、R、DAY 参数可调用 discover。与 MoonTown 共用时，R 指向其研究目录下的 find 子目录。先联网查询，再断网重放或查阅来源目录。

```sh
Q='{"kind":"产品目录","issuer":"688249","subject":"晶合集成","topic":"工艺","terms":["CIS","DDIC"]}'
"$F" "$R" discover "$DAY" "$Q"
"$F" "$R" discover "$DAY" "$Q" --offline
"$F" "$R" origins 晶合集成
"$F" "$R" origins
```

|kind|发现路径与证据范围|
|---|---|
|环评|按企业和项目词查政府网站，追读公告及同站 PDF。拟批、批复和投产须分开。|
|环保验收|查政府网站的竣工环境保护验收资料。仅有验收要求或公示标题不能推定通过。|
|排污许可|查政府网站的排污许可、登记资料。许可限值、管理名录不能证明产量。|
|招投标|全国公共资源交易平台工程建设公告、政府及高校等站点。标题和日期窗口会造成遗漏。|
|产品目录|按上市主体档案定位官网，从首页链接查工艺、平台与产品。|
|客户认证|企业网站、政府材料或新浪报道。确认具名客户与验证阶段仍需阅读原文。|
|专利|按主体查新浪报道。从检索词或报道中提取 CN 公开号，每次最多通过 Google Patents 追一个号码，再查 PDF 的申请人及公开号。索引读取失败时暂停该批次入口。仍可通过目录复用已知 PDF，报道只作线索。|
|论文|从企业档案提取英文名称，查询 Crossref 并核对作者单位。保留 DOI 和元数据，未读取论文全文。|

只接受结构化问题。新站点从公开索引、企业档案与允许的页面链接中发现。读取公开 HTTPS，固定解析地址，不跟随跨站跳转。360 搜索在同一工作目录内串行限速，遇到验证或异常页面暂停该日期批次的入口。其他索引、已有页面及失败信息仍保留。网页最多尝试五个候选，单次最多保留三份材料。网页片段和论文元数据的 page 为定位占位，只有 PDF 具有实际页码。

- origins/sources 保存读过的材料，origins/pages 按批次缓存页面和索引，origins/packets 供同批次相同请求离线重放。换词时可重新匹配已读页面。
- origins 可按机构、类型、标题或域名筛选。可把复核过的目录作为另一个研究目录的 origins/catalog.json。新查询在相同主体和类型下复用已知地址，并保留探索新站点的空间。目录不含正文，不能替代离线缓存。
- reused 标记再次命中的网址。核对 digest、发布主体与具体事实后再判断是否有独立证据。failures 与 documents 可能同时非空。

## 从型号反查独立资料

保留登记官网的产品目录口径。需要查下游如何选用某个器件时，用以下三种 discover 请求。首次跨站查询需要联网。DAY、F 沿用上文，R 可指向 MoonTown 使用的 find 目录。

```sh
Q='{"kind":"跨站查证","issuer":"JD79657","subject":"JD79657","topic":"","terms":["电子纸模组","规格书","EPD","display module","200*384","module","datasheet","specification"]}'
"$F" "$R" discover "$DAY" "$Q"
"$F" "$R" discover "$DAY" "$Q" --offline
"$F" "$R" origins JD79657
```

- 跨站查证将 subject 作为精确词，topic 可以留空。先用 Brave 公开搜索筛选候选，附加词效果差时回到精确词。可传 prior 数组，最多五条此前的检索词。索引缺失或结果过少时，用当日缓存换词重排。最多解析九条候选链接，尝试六个地址，每站至多两个。索引摘要和链接提示不进入 documents。trials 保留原文、正文未匹配、跳转和拒绝访问等状态。HTML 返回 403 或 429 后当天暂停该站。检索页面改版可能影响发现率。
- 原件追读将 issuer 换为已读外部 PDF 的正文 digest，subject 填文件里的产品，terms 采用原文关键词。只从既有记录解析来源，在本地正文中重排章节，保留物理页码。用同一份 PDF 的另一页补充事实时，来源仍然只有一份。
- 页眉识别沿用原件追读的输入。第一次需要重新读取该来源的 PDF，核对文字后用 pdftoppm 和 Tesseract 英文模型识别扉页顶部。识别结果仅提示可能的企业署名。缺工具、原件改变、没有可辨识的英文名称都可能失败。只保存短摘录和本地捕获记录。正式引用请核对扉页图像。

## 站内查证与 MoonBit 采集器

MoonFind 可独立处理 `discover` 请求。用户只给企业、已读入口和问题。入口使用跨站查证的 HTML 正文摘要，留空时从同名主体的现有记录选最近的入口。下例复用含 SEEKINK 原件的本地数据目录。首次使用可先运行跨站查证，查看 `origins` 中实际取得的 HTML。未取得原件时不会凭空创建入口。

```sh
moon build --target native cmd/dataset
(cd ../moonclaw && moon build --target native cmd/research_session)
export MOONFIND_MOONCLAW_SESSION="$PWD/../moonclaw/_build/native/debug/build/cmd/research_session/research_session.exe"
export MOONFIND_SUITE_HOME="$HOME/moonsuite"
F="$PWD/_build/native/debug/build/cmd/dataset/dataset.exe"
# R 为 MoonFind 已持有原件的工作目录，DAY 取相应采集日期
"$F" "$R" origins SEEKINK
Q='{"kind":"站内查证","issuer":"","subject":"SEEKINK","topic":"电子纸模组各类产线工艺覆盖","terms":["工艺","产线","自动化"]}'
"$F" "$R" discover "$DAY" "$Q"
"$F" "$R" collectors MoonBit
"$F" "$R" discover "$DAY" "$Q" --offline
```

首次先试直接链接与原文匹配。已有版本时优先重跑该站的程序。未能取得相关子页、独立复核在真实缓存中找到漏掉的相关资料、编译或测试出错时，MoonFind 将具体缺口和现场样本写入 `origins/moonbit/tasks`，最多调用三次 MoonClaw 的 `research_session`。默认从 PATH 寻找 `research_session`，使用套件的 MoonGate 配置。MoonClaw 返回真实源码和正反样例。MoonFind 写入临时模块，生成白盒测试，并将失败诊断或遗漏资料反馈给下一次编写。已安装的版本重跑无需推理服务。

`collect(rows, terms, links, depth)` 返回可见行或站内链接的索引。模型不能添加依赖、构造下载请求或提交引文。MoonFind 使用 `moon test --target wasm-gc --wasm-policy policy.json` 和 `moonrun --policy policy.json`，拒绝文件、网络、环境和子进程权限。需要支持这些参数的 MoonBit 工具链。最多跟进九个实际页面，深度至多五层。试读要求子页正文命中问题词。优先比较复核员选出的原文覆盖，再考虑不同提问词和命中子页数，同分保留原版本。新版本须通过上版的所有回归样例。问题词命中无法判定研究结论。

成功版本按内容摘要保存在 `origins/moonbit/versions` 中。相同日期和查询复用成功回执，换问题会重新编译、测试并试读。测试失败仅写任务记录，允许重试。离线模式仅重放已完成的查询。默认不发布原网页、模型会话与私有配置。

[实际生成的示例](../fixtures/collectors/seekink/collect.mbt)及[十个回归用例](../fixtures/collectors/seekink/collect_wbtest.mbt)来自独立试跑，未嵌入通用检索逻辑。在 `fixtures/collectors/seekink` 下可独立运行上述测试命令。首版通过 6 例，重查发现工艺资料漏读，修订后通过 10 例，读到此前未引用的半年度总结。另启进程禁用会话程序，用已有页面和新问题复用该版本，含编译与测试耗时约 0.94 秒。该时间不含新网页下载和生成代码。

## 项目查证

从批复、备案号、项目名等问题出发。MoonTown、单机脚本均可直接调用。需要上述 MoonClaw 配置、MoonBit、curl、Poppler（pdftotext、pdftoppm）、Tesseract 及 chi_sim、eng 两个语言文件。用 `tesseract --list-langs` 查看，非默认目录可设置 `TESSDATA_PREFIX`。OCR 不可用时记录失败，保留文字层。

```sh
Q='{"kind":"项目查证","issuer":"688403","subject":"江苏汇成","topic":"扬环审批（2023）05-33号","terms":["05-33","扬环审批","江苏汇成","技术改造","测试机","建设地点","年产12万片","覆晶封装"]}'
"$F" "$R" discover "$DAY" "$Q" > inspection.json
jq '{task,history,inspection,failures}' inspection.json
"$F" "$R" discover "$DAY" "$Q" --offline
```

- 用六位披露代码查巨潮索引。无结果时再查东方财富，同时复查本地校验通过的历史接口响应。按发行人及附件路径验证并保留两种 JSON 结构。复用工作区的结果可能多于空目录。可选的 `origins/references.json` 登记人工提供的政府网页，查询回执标注来源。
- 以对应年报或首份材料为起点。保留物理页码、列间空格及跨行原文。每份最多八个相关文字窗口，另取至多两个无文字页做中文 OCR，首份文件额外抽取一页有文字的原件做对照。复查至多两个过往下载的原始附件，即使旧过滤器未引用它们。只检查样本，整卷扫描件可能漏页。空白或识别失败不表示没有相关事实。
- 复核会话看原件样本，不看现有读取结果。它选正反例、提出缺口，可决定补查关键词、将前后文从各两行扩展到六行、重新检索接口和更换 OCR 版面模式。编程会话接收问题、缺口、其他样本和执行反馈。两边可能使用同一模型，相邻窗口也可能重叠。
- MoonFind 调用 MoonClaw 编写 MoonBit 的 `collect` 与 `audit`。正常模式选正文和接口记录。诊断模式输入带 HIT、MISS 的原始窗口，尝试找回漏项。宿主再故意隐藏复核员选中的行，比较正常和人为漏读两次的净命中数（正例命中数减去反例误选数），取较低值。在通过正反例、旧版测试和漏读复测的候选中保留改进版。最多三次生成，失败草稿留给重试。新问题先试不超过三个已安装版本，按披露主体与主题记住表现最好的版本。旧版程序在复核服务不可用时仍可重测并运行。离线重放仅重放已保存的答案。
- 程序只返回原行索引。宿主负责实际请求、原件哈希、PDF 解码、OCR 和页码，依照程序顺序再追至多四个附件。接口记录、识别片段和模型建议不进入引文。可复用的是文档选择与漏读诊断代码，新增接口协议、OCR 引擎、任意表格结构重建仍需宿主支持。

[文档采集器样本](../fixtures/collectors/documents/collect.mbt)来自真实运行的 `2e9dfd2b` 版本，保留生成原样及四个样例。可在该目录运行 `moon test --target wasm-gc --wasm-policy policy.json`。本次在已有披露缓存上运行，公告接口首次请求失败，备用索引、历史索引及第二个检索词取得材料。复核员所选 6 个正例全部通过人为漏读复测。这批样例覆盖有限，不能从中推算总体召回率。

## 自主研读

```sh
Q='{"kind":"自主研读","subject":"JD79657"}'
"$F" "$R" discover "$DAY" "$Q" > study.json
"$F" "$R" discover "$DAY" "$Q" --offline > replay.json
cmp study.json replay.json
```

需要本地披露索引、存量附件、MoonClaw 会话与 MoonBit 工具链。可另传 `goal`。默认承接上个研究日的未决问题，首次可沿用同一型号在存量复查中的建设单位、项目名与问题。旧表只在最后比较时读入，不向编程会话提供预期字段、行数或页码。仍可单独运行旧版存量复查重建预算基线。

- 研读员按自主检索词和整批 PDF 的页中片段找遗漏，允许翻邻页。每批最多 420 个去重片段，至多四批。质检员从原文标注正例与干扰，保留整页不向开发者展示。文本化失败的扫描页、未入样段落及没有取得的文件处于未知状态。
- MoonClaw 写出接受任意页文本、返回行区间、类别、原文键和值的 MoonBit 函数。宿主在临时目录编译 Wasm，运行正反例，验证行号及文字，反馈编译、自测、漏读和误选。先复用已发布版本，再按相同诊断复测至多六份有完整会话回执的旧草稿，之后最多三轮写作或补充。新函数独立执行正反例，再用组合程序重跑旧测试。旧程序能正确识别另一类证据的反例只约束新增函数。开发者可以看到新资料的未标注原文。独立会话的字段对照可以驱动继续开发，因此这些成绩是针对本批材料的复测，不能当作新文档的盲测准确率。
- 限流后暂停对应检索接口，尝试其他公开索引、交易所企业名录、政府首页、正文附件、已知地址或公开存档。三轮内每轮最多打开四个候选。优先检索每轮首个词组，另写出候选查询 `requests.json`。可选的同目录 `index.json` 接收 `{"provider":"名称","results":[{"query":"原问题","links":[{"url":"地址","title":"标题"}]}]}`。只采纳已请求的查询，只从可访问的公开 HTTPS 原文取证。检索摘要、平台名称和存档状态本身不作为取证结果。
- `observed` 保存独立阅读员在原件中找到的片段，现场主张另经独立会话复查。`comparison` 对照同项目的既有预算，按名称、规格和数量揭示差异。未匹配记录和实装空白保留为未知。`learned` 是实际生成的程序和测试记录，`transfer` 分别衡量该程序覆盖原文区间与精确重现键值的数量。两次阅读同一文件仍只有一个来源。
- `origins/reading` 保存每个研究日可回放的结果、候选和会话，`origins/reading-programs/held` 按摘要保存通过检查的程序、源码与当前版本。离线模式只校验并返回既有报告，不调用模型。自主研读目前支持已转为文本的页面和公开网页，未实现对任意扫描图像或任意接口的自动解码。

## 存量复查

在已有披露库中，只给产品型号，独立检查未利用的成组设备明细。需要 `pdftotext`、MoonBit 工具链和已配置的 MoonClaw `research_session`。使用上文的 `F`、`DAY` 和积累过 `disclosures` 与 `origins/attachments` 的 `R`。

```sh
Q='{"kind":"存量复查","subject":"JD79657"}'
"$F" "$R" discover "$DAY" "$Q" > review.json
"$F" "$R" discover "$DAY" "$Q" --offline > replay.json
cmp review.json replay.json
```

- 从有摘要校验的本地公告索引重建附件目录，按 URL 摘要匹配原件。优先取有版式的原 PDF，只有正文缓存时可用来查主体和工序。未配对、损坏、空白页分别计数。没有型号原文、可用表或可信协作线索时不强选。
- 通用规则识别带序号、单位、数量、单价和金额的行及相邻合计，按分组数给出最多 18 张候选。MoonClaw 在独立会话从型号及相关主体的原文选项目、自定词表。宿主可以预先枚举有结构的行，自动编程的任务是可靠地选回整张表。表间断行、扫描件、无序号清单和未取得原件的表可能漏掉。这里没有对全文信息利用率作估计。
- `table.task` 在同页用本轮自选词重跑旧摘录。遇到缺口，先测试可复用程序，最多三次生成或修订 MoonBit 选择器。正反例、原页漏选、误取和编译错误都能触发修订。只有宿主能取原文，数量与出处来自原件。逐组检查连续序号、统一单位及印刷合计，再核对同一发行人的其他版本。不同分组的抽样复用结果单列在 `controls`，不合并台数。
- `usage.audit` 在取证后独立比对存量 packets 的原始网址、摘要、页码与完整行。相同分组、名称规格、单位和数量的表去重。`sameScheduleInExcerpts` 是跨版本历史命中，`usage.seen` 仅对应选中原件。没有留存摘录时不能推断人或其他系统从未读过该行。复查报告本身不回填旧摘录。
- 用已核对的发行人索引、公告全文检索和跨站接口继续找后续材料。最多取六份后续文件，保存于 `origins/rechecks/<日期>`。首轮判断未解决的问题会触发第二组自选检索词，重读企业历年正文及相邻工序页。跨站暂停或失败保留在 `lookup`。设备预算、项目进度、公司工艺与现场实装应分别解读。
- `origins/coverage/<型号摘要>/<资料指纹>/` 保存盘点、任务、开发和原文检索记录。再次在线调用会重新运行选择器，并复用内容未变的 MoonClaw 会话。离线回放仅校验、读取同一型号和日期的报告。独立重测可在空目录只复制上述两个资料目录和当日的搜索暂停标记，避免引入旧摘录、手工入口、问答历史或已编译程序。

## 批量查证

调用方提交仍未解决的问题和已经利用的页。MoonFind 自己比较各简称的可读页数，调用 MoonClaw 提出新的查法，访问公告索引或现有政府公示渠道。模型生成的检索名只用于寻找原件。相同简称可以出现在不同位置，返回的覆盖数组保持输入顺序。

```sh
Q='{"kind":"批量查证","issuer":"","subject":"设施建设","topic":"查找实际建设地点和投产进度","terms":["甲公司","乙公司"],"context":["甲市","乙市"],"seen":[],"tried":[]}'
"$F" "$R" discover "$DAY" "$Q"
"$F" "$R" discover "$DAY" "$Q" --offline
"$F" "$R" collectors MoonBit
```

`seen` 填已用正文的摘要和物理页码，以冒号连接。`tried` 填已尝试的扩展词。日级离线回放校验保存的应答摘要，不发起网络或模型请求。在线再次询问会重查现有资料。沿用同一工作目录可复用已编译验证的 MoonBit 源码与测试。

每批最多 100 个名称、8 个新查询和 64 个不同原文页。使用同一资料目录时，MoonFind 根据未读页、可用入口、历史收益和当前缺口，通过独立的 MoonClaw 会话选择本轮行动。调用方无需提供开发任务、代码或网页地址。

| 行动 | 运行方式 |
| --- | --- |
| 改进采集器 | 用至多 26 段正文和 8 条索引记录作检查。旧版先重跑，按留出集和模拟漏读结果决定是否修订。编程会话只看到未留出的样本、诊断及执行反馈。 |
| 寻找新来源 | 区分公告全文、未下载目录件、政府公开网页和专项公示。可按新别名追读存量原件。索引候选超过下载预算时，再由 MoonClaw 选择至多 10 份。 |
| 开发接口 | MoonClaw 编写 MoonBit 查询参数、分页和 JSON 解码函数及正反例。在隔离的 Wasm 模块内编译、测试，针对真实响应试跑，失败时提供错误或响应样本，最多三次尝试。宿主只允许巨潮全文、历史公告和东方财富发行人公告三个公开入口，核对返回路径与真实索引的记录，再下载原件。 |

接口版本按主题和入口复用，源程序与测试保存在 `origins/adapters/<revision>.json`。能找到未读文件只表示版本可供再试。保存原文、页码和摘要以后，才交给研究方查证。网页摘要、索引预览、生成的样例和程序输出都不能直接作证。

### 批量回评

可在请求中传入与名称同序的 `targetIds`、`scope` 和近几轮的 `feedback`。`inspection.session` 标识本轮请求。独立复核完成后向同一目录的 discover 提交下列字段。

| 字段 | 含义 |
| --- | --- |
| kind、session、targets | 批量回评、原请求标识和同序的整数行号 |
| baseline | 以往及本轮其他路径已支持的 [行号, 字段] |
| shared | 同轮其他路径也送审的正文摘要与页码 |
| reviewed | 独立复核保留的 [行号, 字段, 摘要与页码, 类型]，类型为 fact、candidate 或 dispute |

MoonFind 从回评中扣除重复、共享和其他路径已有的信息。只统计原图首次获证的问题和首次补齐的字段。图外候选页和争议行单列。按主题保存最近一次诊断、检索词、版本和结果，下一轮可选择复用或换路。评估依赖研究方提交的事实归属和对照组，不能推算因果效应。

查看 `inspection.coverage` 每行的原名未用页数、送审候选页数，`trials` 的接口尝试，`task` 的诊断，`history` 的自测、盲测和修订记录，及 `collector` 的最终版本。真实程序、可执行测试与策略文件在工作目录的 `origins/moonbit/versions/<revision>/`。不同主题的批量检索按 subject 分开复用。模型不可用时可重跑已保存的通过版本。没有可用程序时不把编程草稿当成采集结果。

[第 9 轮生成程序](../fixtures/collectors/collection/collect.mbt)保留 MoonClaw 生成的 `6f3e56c1ab` 版原文。在对应目录执行 `moon test --target wasm-gc --wasm-policy policy.json` 可复跑 10 个样例。初稿未通过 API 用例，后两次正常选材净命中分别为 3、4，注入漏读后的净命中分别为 4、5。独立复核各留出 6 个正反例。自编样例全过也可能在另一批材料上漏读，下一批仍需独立测量。

第 10 轮的旧版与三份修订稿在新留出集上都未选中任何行，最多通过 20 项自编样例也未获采用。后续由独立复核员为样本标注抽象原因。MoonFind 分别统计取材和模拟漏读中的漏选、误选类别，将统计作为执行反馈交给 MoonClaw。结果中的 `history[].diagnosis` 可区分没有找到和误选抵消命中。留出集由模型标注，可能选到只有间接关系的线索，不能代替事实核实。

## 旧版行式采集器

为兼容前期 MoonTown 记录，MoonFind 继续支持历史程序及测试。入口必须来自已经取得的跨站查证 HTML 原件。PDF 仍走原件追读。网页里的指令、脚本、链接标题和试验样本都不能作为程序输出的事实。

```sh
# F 为 dataset.exe，R 为研究工作区的 find 目录，DAY 为采集日期
"$F" "$R" collectors
"$F" "$R" collectors 车间
# J 指向同一工作区的 research.json。重放第 24 轮已选中的版本
Q=$(jq -c '.product.steps[] | select(.round==24 and .plan.kind=="自编采集") | .checks[0].details.request' "$J")
"$F" "$R" discover "$DAY" "$Q" --offline
# 给已安装版本一个新问题
ID=$(jq -r '.product.steps[] | select(.round==24 and .plan.kind=="自编采集") | .checks[0].details.collector.revision' "$J")
NEXT=$(jq -c --arg rev "$ID" 'del(.program,.parent) | .revision=$rev | .terms=["产线","设备"]' <<<"$Q")
"$F" "$R" discover "$DAY" "$NEXT"
```

`discover` 的 kind 取自编采集，issuer 填已获取网页的正文 digest，subject 填调查对象，topic 可以为空。只传基础字段返回页样本和链接。附加 program 对象后执行编译、样例测试和真实页面测试。修订时用 parent 指明要保留测试的旧版本。已有程序用 revision 指明版本。另一工作区已取得同一入口但没有已安装版本时，可同时传 restore，值为导出的 program，校验版本并重新跑测试。查询试验历史在 MoonTown 工作区保存，--offline 仅重放有完整记录的相同请求。

program.code 是指令数组。模式按不区分英文大小写的字面片段匹配，竖线表示备选，& 表示同一行同时出现。程序不能指定任意地址、拼接接口、执行系统命令或生成引文。

| 指令 | 作用 |
| --- | --- |
| `follow 1 工厂\|factory` | 在入口的锚文本或链接中按顺序选择一个未访问地址。深度 1 到 5，至多 6 个子页。只跟随站内链接和页面明确链接的同品牌中文站。 |
| `skip 招聘` | 丢弃干扰行，邻文窗口遇此行停止。 |
| `emit 1 0 车间&设备` | 复制同一行包含两个词的原文及前一行，各方向可取 0 到 3 行。 |

program.tests 是含 html 与 expect 的对象数组。expect 非空时校验输出包含该原文，空串表示不应有输出。正反例都要有。升级必须重过旧例，且真实子页至少一页能抽出内容。测试通过只表明程序可运行。仍要检查命中是否为页眉、跨页重复或与调查对象无关。失败时 samples 和 cached 可用于诊断，不会进入 documents。通过的程序与测试按版本保存在 origins/collectors 中，不覆盖旧版本。
