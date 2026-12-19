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

- issuer 可填六位代码或披露简称。巨潮资讯返回的披露人必须匹配。代码查询没有对应记录或主索引读取失败时尝试东方财富。form 指定公告标题词，如 2025年年度报告。招股说明书等非年报可按发布年份筛选。
- issuer 为空时，form 用作巨潮跨公司全文检索词，允许发现新的披露主体。terms 提供 1 至 8 个正文词，每个 2 至 32 字，优先放最有辨识力的词。不能传入任意抓取网址。
- 返回 index、index_digest、query、epoch 与 matches，另列 attempts、failures 和 documents。每个文档包含代码、披露人、标题、日期、URL、抽取正文的 digest 与 passages。page 从 PDF 第 1 页起算，可能与印刷页码不同。
- 单次最多尝试 3 个文件，保留最多 2 个有命中的文档，每份最多 4 页。热门词、扫描件、表格断行和索引截断都可能漏查。摘要或镜像重复不能增加独立证据数。
- 索引按日期和查询缓存，文件正文按来源复用，短暂并发争用时等待已有采集完成。不要公开整个缓存。跨批次比对可保留原文页、披露日期、URL、文本摘要和当批的索引摘要。
