# 按历史截面取证

`cmd/datelens` 是给 [MoonTown 光刻研究](https://github.com/vectie/moontown/tree/main/docs/project/industry-history) 使用的原生 MoonFind 命令。运行时需要 curl 和 pdftotext。检索词由研究员给出，数据源日历由操作者核对，两个输入分开。

```sh
moon build cmd/datelens
lens=_build/native/debug/build/cmd/datelens/datelens.exe
"$lens" titles var/datelens 2006 lithography
"$lens" read var/datelens 2006 lithography docs/project/datelens/filings.json lithography
```

- `titles` 对 SPIE 前缀 10.1117 查询行业词，按出版、登记两个日期过滤，再在本地复查日期和字面命中。每年最多 1,000 条，超出则中止。按 DOI 排序，保留题名和署名单位，排除现代引用量、关联论文、排名与摘要。日期只有年也只用于年末截面。[Crossref 过滤器](https://www.crossref.org/documentation/retrieve-metadata/rest-api/rest-api-filters/)
- `read` 按原顺序接受 1 到 4 个词。每词至多 12 篇不重复论文。年报逐页找原词，轮流给各词选页，每份至多 10 个物理页。页码从 PDF 封面计起。段落可能截断或跨栏混排。引用时核对原页。
- `filings.json` 是年度白名单，只列原已公开且可复核的公司年报。`publicBy` 是保守的可用年末，`signed` 是原件中的日期校验串，不能当作首次上网时间。只选上一财年的文件，以便在不同截面采用相同滞后。按公司名和日历交叉检查 PDF。公司名称可能只是正文提及，加入白名单前仍需核对文件所属主体。
- 以 [2005 年设备商排名](https://www.edn.com/vlsi-lists-top-equipment-vendors-in-05/) 中四家美股上市公司作固定样本。20 个候选中收录 16 份。KLAC 2005 缺档，AMAT 2005 未取得可核对的签署日期，LRCX 2014 重试未取得完整文件，KLAC 2018 链接的正文是 KKR Real Estate Finance Trust。[原档链接](https://www.annualreports.com/HostedData/AnnualReportArchive/k/NASDAQ_KLAC_2018.pdf)
- 缓存只存原始 API 响应与 PDF。首次取证可能耗时数分钟，复核使用同一份缓存。API 今日返回的书目信息可能被修订，报告镜像也可能被替换。保留原始字节摘要与截取结果摘要，验证失败时另建缓存对比，不把新文件倒填进旧结果。
