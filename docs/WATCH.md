# Public discovery and monitoring

Build from the MoonFind root with `moon build --target native cmd/main`. The following examples use the native binary.

```sh
M="$PWD/_build/native/debug/build/cmd/main/main.exe"
W="$HOME/.moonfind/watch"
"$M" search 'ETF 日内波动'
"$M" watch "$W" '日内波动率'
"$M" watch "$W" 'q-fin:intraday volatility'
"$M" snapshot "$W" '日内波动率'
"$M" brief "$W" 2024-06-01 'q-fin:intraday volatility'
"$M" follow "$W" '日内波动率'
```

Search queries arXiv, DataCite, Wikipedia, the Google News RSS index, Crossref and reported open-access OpenAlex records concurrently. Wiki and news select Chinese for Han text. The optional q-fin: prefix restricts arXiv to quantitative finance. Use plain English keywords for wider arXiv coverage. Queries are public search terms. Never supply private research notes or data.

Watch saves only the first four providers. Use one writer per topic. Follow refreshes immediately and then every six hours in the foreground until stopped. No background service is installed. A failed refresh leaves prior records available. Snapshot is offline. Inspect counts, failed, added and changed. A missing provider and a successful empty set have different meanings. First pages prioritize relevance. Later arXiv and DataCite refreshes request recently updated records. First pages sample the index and can miss changes. Repeated observations coalesce by URL or arXiv identifier. Disappearance from a top page does not establish deletion. Snapshots grow with distinct results. Archive old topics when retiring them.

## Chinese DeepSeek sources

Reuse a result the operator already has, with no API call. Give the matching Chinese topic and a JSON file from the Search API (results array) or Messages API (content with web_search_tool_result). The caller supplies the topic association. Only the title, HTTPS link and optional date enter the index. Generated answers, snippets and encrypted tool bytes stay out.

```sh
"$M" import-deepseek "$W" '日内波动率' /path/to/deepseek-response.json
"$M" snapshot "$W" '日内波动率'
```

For fresh results build `cmd/deepseek_search` in MoonClaw, provide DEEPSEEK_API_KEY via the environment and opt in for a single invocation.

```sh
MOONFIND_PAID_DEEPSEEK=1 \
MOONFIND_DEEPSEEK_SEARCH_BIN="$PWD/../moonclaw/_build/native/debug/build/cmd/deepseek_search/deepseek_search.exe" \
"$M" watch "$W" '日内波动率'
```

Only manual search and watch in Chinese can launch the transport. No paid calls in follow, snapshot, import or brief. On failure check failed for deepseek. Other providers continue. [DeepSeek Search](https://api-docs.deepseek.com/zh-cn/guides/search/) lists charges per successful result-bearing request, distinct from [server tools](https://api-docs.deepseek.com/zh-cn/guides/web_tools/) used inside a billed model conversation.

## Evidence boundary

Brief exports only [arXiv descriptive metadata](https://info.arxiv.org/help/api/tou.html) with an abstract, an arXiv abstract URL, and publication and revision days strictly before the cutoff. Keep at least three seconds between arXiv requests. No article PDFs, search answers or contemporary news enter the historical study. Each card has a digest over its serialized record. Today's search rank and the model's training data can still carry hindsight. The packet is a source of hypotheses. Only withheld market observations can validate them.
