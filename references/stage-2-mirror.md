# 阶段② 镜像 — 五种抓取方案详解

## 方案A：wget --mirror（纯静态站首选）

```bash
wget --mirror \
     --page-requisites \
     --convert-links \
     --adjust-extension \
     --no-parent \
     --wait=1 \
     --random-wait \
     --limit-rate=200k \
     --reject='*.css,*.js,*.woff,*.woff2,*.ttf,*.eot,*.ico' \
     --exclude-directories='/cdn,/assets/js,/assets/css' \
     -e robots=off \
     -P raw/ \
     https://example.com
```

**适用**：纯静态HTML、无反爬、无JS动态内容
**用时**：~200页/分钟
**限制**：不执行 JS、不处理登录

## 方案B：docsdl / docsite-to-md（文档站首选）

```bash
# docsdl — 自动识别 Mintlify/Fern/GitBook，支持增量更新
npx docsdl https://docs.example.com -o raw/

# docsite-to-md — Rust CLI，bundle 命令合并单文件
docsite-to-md mirror https://docs.example.com -o raw/
docsite-to-md bundle raw/ -o full-site.md
```

**适用**：Mintlify / GitBook / Docusaurus / MkDocs / VitePress / Nextra
**用时**：~5min（docsdl含增量检测）

## 方案C：mdream crawl（通用站）

```bash
npx @mdream/crawl https://example.com -o raw/
```

**适用**：通用网站，含 Playwright 渲染JS
**产出**：llms.txt + llms-full.txt + md/ 目录（预压缩）
**用时**：~50页/分钟

## 方案D：Scrapling Spider（中度反爬）

```python
from scrapling.spiders import CrawlSpider, Rule
from scrapling.fetchers import StealthyFetcher

class SiteMirror(CrawlSpider):
    name = 'site_mirror'
    start_urls = ['https://example.com']
    fetcher = StealthyFetcher(
        solve_cloudflare=True,
        headless=True,
        impersonate='chrome_131'
    )
    rules = [
        Rule(allow=r'.*', callback='save_page'),
        Rule(deny=[r'\.pdf$', r'\.zip$', r'\.png$', r'\.jpg$']),
    ]
    robots_txt_obey = True
    concurrent_requests = 4
    download_delay = 1.0

    def save_page(self, response):
        import os, urllib.parse
        path = urllib.parse.urlparse(response.url).path
        if path.endswith('/') or not path:
            path += 'index.html'
        filepath = f'raw/{path.lstrip("/")}'
        os.makedirs(os.path.dirname(filepath), exist_ok=True)
        with open(filepath, 'w') as f:
            f.write(response.text)
```

**适用**：Cloudflare Turnstile、轻度反爬
**用时**：~20页/分钟

## 方案E：OpenCLI browser（登录墙 / SPA）

当网站需要登录态或重度 JS 渲染时，使用 OpenCLI 复用已登录 Chrome：

```bash
# 导航到目标页面（已登录态）
opencli browser navigate https://example.com/dashboard

# 提取当前页面内容
opencli browser extract --format markdown

# 批量操作：结合 Scrapling 做二级页面抓取
```

**适用**：需要登录、SPA、动态内容
**用时**：最慢，~5页/分钟
**限制**：需人工辅助完成首次登录

## 页面清单格式 (page_manifest.jsonl)

```json
{"url": "https://example.com/", "file": "raw/index.html", "status": 200, "size": 12345, "links_to": ["/docs/", "/blog/"], "depth": 0}
{"url": "https://example.com/docs/", "file": "raw/docs/index.html", "status": 200, "size": 8901, "links_to": ["/docs/api/"], "depth": 1}
{"url": "https://example.com/old-page", "file": null, "status": 404, "error": "not found"}
```
