#!/bin/bash
# recon.sh — 阶段① 自动勘测
# 用法: bash scripts/recon.sh https://example.com [--strict]
set -euo pipefail

URL="${1:?用法: bash recon.sh <URL> [--strict]}"
STRICT="${2:-}"
DOMAIN=$(echo "$URL" | sed 's|https\?://||' | sed 's|/.*||')
OUTDIR="site-skill"
mkdir -p "$OUTDIR"
REPORT="$OUTDIR/recon.md"

echo "# 勘测报告：$DOMAIN" > "$REPORT"
echo "" >> "$REPORT"
echo "> 日期：$(date +%Y-%m-%d) | 工具：curl + 启发式" >> "$REPORT"
echo "" >> "$REPORT"
echo "## 1. 站点类型判定" >> "$REPORT"

# 抓首页HTML
HTML=$(curl -sL --max-time 15 -H "User-Agent: Mozilla/5.0" "$URL" 2>/dev/null || echo "")
if [ -z "$HTML" ]; then
    echo "❌ 无法访问 $URL" >> "$REPORT"
    echo "**结论：站点不可达，终止流水线**" >> "$REPORT"
    exit 1
fi

# 启发式检测站点类型
TYPE="通用站"
echo "$HTML" | grep -qi 'docusaurus' && TYPE="Docusaurus 文档站"
echo "$HTML" | grep -qi 'gitbook' && TYPE="GitBook 文档站"
echo "$HTML" | grep -qi 'mintlify' && TYPE="Mintlify 文档站"
echo "$HTML" | grep -qi 'vuepress\|vitepress' && TYPE="VitePress 文档站"
echo "$HTML" | grep -qi 'mkdocs' && TYPE="MkDocs 文档站"
echo "$HTML" | grep -qi 'wordpress\|wp-content' && TYPE="WordPress"
echo "$HTML" | grep -qi 'shopify' && TYPE="Shopify 电商"
echo "$HTML" | grep -qi '<div id="root"\|react-root\|__next' && TYPE="SPA (React/Next.js)"

echo "- **站点类型**: $TYPE" >> "$REPORT"

# 检测 JS 依赖
if echo "$HTML" | grep -qi '<div id="root">\|__NEXT_DATA__\|window\.__INITIAL_STATE__'; then
    echo "- **JS 依赖**: 重度（SPA，需浏览器渲染）" >> "$REPORT"
    JS_LEVEL="heavy"
elif echo "$HTML" | grep -qi '<script src\|react\|vue\|angular'; then
    echo "- **JS 依赖**: 中度（含 JS 但可能部分可静态抓取）" >> "$REPORT"
    JS_LEVEL="medium"
else
    echo "- **JS 依赖**: 无（纯静态 HTML）" >> "$REPORT"
    JS_LEVEL="none"
fi

echo "" >> "$REPORT"
echo "## 2. robots.txt" >> "$REPORT"
ROBOTS=$(curl -sL --max-time 10 "$URL/robots.txt" 2>/dev/null || echo "")
if [ -z "$ROBOTS" ]; then
    echo "- 无 robots.txt（无爬取限制声明）" >> "$REPORT"
else
    echo '```' >> "$REPORT"
    echo "$ROBOTS" | head -20 >> "$REPORT"
    echo '```' >> "$REPORT"
fi

echo "" >> "$REPORT"
echo "## 3. sitemap 探测" >> "$REPORT"
SITEMAP=""
for u in "$URL/sitemap.xml" "$URL/sitemap_index.xml" "$URL/sitemap-index.xml"; do
    SM=$(curl -sL --max-time 10 "$u" 2>/dev/null || echo "")
    if echo "$SM" | grep -qi '<urlset\|<sitemapindex'; then
        SITEMAP="$u"
        URL_COUNT=$(echo "$SM" | grep -c '<loc>' || echo "?")
        echo "- ✅ 找到: $u（含约 $URL_COUNT 个URL）" >> "$REPORT"
        break
    fi
done
if [ -z "$SITEMAP" ]; then
    echo "- ❌ 未找到 sitemap" >> "$REPORT"
fi

echo "" >> "$REPORT"
echo "## 4. 反爬墙检测" >> "$REPORT"
HTTP_CODE=$(curl -sI --max-time 10 -o /dev/null -w '%{http_code}' "$URL" 2>/dev/null || echo "000")
echo "- HTTP 状态码: $HTTP_CODE" >> "$REPORT"
if echo "$HTML" | grep -qi 'cloudflare.*challenge\|cf-browser-verification\|_cf_chl_opt\|turnstile'; then
    echo "- ⚠️ 检测到 Cloudflare 保护" >> "$REPORT"
fi
if echo "$HTML" | grep -qi 'captcha\|验证码'; then
    echo "- ⚠️ 检测到验证码" >> "$REPORT"
fi

echo "" >> "$REPORT"
echo "## 5. 规模估算" >> "$REPORT"
EST_PAGES="<100"
[ -n "$SITEMAP" ] && EST_PAGES="~$URL_COUNT (来自 sitemap)"
echo "- 估算页数: $EST_PAGES" >> "$REPORT"

echo "" >> "$REPORT"
echo "## 6. 多语言检测" >> "$REPORT"
LANGS=""
for lang in en zh ja ko de fr es ar ru pt; do
    if echo "$HTML" | grep -qi "href=\"/$lang/\""; then
        LANGS="$LANGS $lang"
    fi
done
[ -z "$LANGS" ] && echo "- 单语种" >> "$REPORT"
[ -n "$LANGS" ] && echo "- 检测到语种:$LANGS" >> "$REPORT"

echo "" >> "$REPORT"
echo "## 7. 抓取策略推荐" >> "$REPORT"
echo "" >> "$REPORT"
if [ "$TYPE" = "Docusaurus 文档站" ] || [ "$TYPE" = "GitBook 文档站" ] || [ "$TYPE" = "Mintlify 文档站" ] || [ "$TYPE" = "VitePress 文档站" ] || [ "$TYPE" = "MkDocs 文档站" ]; then
    echo "**推荐方案**: B — docsite-to-md 或 docsdl（文档站专用）" >> "$REPORT"
elif [ "$JS_LEVEL" = "none" ] && [ "$HTTP_CODE" = "200" ]; then
    echo "**推荐方案**: A — wget --mirror（纯静态，无JS，最快）" >> "$REPORT"
elif [ "$JS_LEVEL" = "heavy" ]; then
    echo "**推荐方案**: E — OpenCLI browser（SPA，需浏览器渲染）" >> "$REPORT"
    echo "**备用方案**: C — mdream crawl（含 Playwright）" >> "$REPORT"
elif [ "$HTTP_CODE" = "403" ] || [ "$HTTP_CODE" = "503" ]; then
    echo "**推荐方案**: D — Scrapling StealthyFetcher（HTTP $HTTP_CODE，需反反爬）" >> "$REPORT"
else
    echo "**推荐方案**: C — mdream crawl（通用站）" >> "$REPORT"
    echo "**备用方案**: D — Scrapling Spider" >> "$REPORT"
fi

echo "" >> "$REPORT"
echo "## 8. 风险评估" >> "$REPORT"
if echo "$HTML" | grep -qi 'cloudflare\|captcha'; then
    echo "- ⚠️ 反爬风险：需 Scrapling StealthyFetcher 或 OpenCLI" >> "$REPORT"
fi
if [ "$JS_LEVEL" = "heavy" ]; then
    echo "- ⚠️ JS 风险：需浏览器渲染" >> "$REPORT"
fi
if echo "$HTML" | grep -qi 'login\|sign-in\|signin'; then
    echo "- ⚠️ 登录风险：可能需要已登录态" >> "$REPORT"
fi
if [ "$HTTP_CODE" != "200" ] && [ "$HTTP_CODE" != "000" ]; then
    echo "- ⚠️ HTTP $HTTP_CODE 非正常响应" >> "$REPORT"
    case "$HTTP_CODE" in
        403) echo "  - 403 禁止访问：服务器拒绝了请求。可能需要 StealthyFetcher 或登录态" >> "$REPORT" ;;
        503) echo "  - 503 服务不可用：服务器暂时无法处理请求（限流或维护中）" >> "$REPORT" ;;
        429) echo "  - 429 请求过多：已触发限流，需降低频率或使用代理" >> "$REPORT" ;;
        *)   echo "  - HTTP $HTTP_CODE 可能影响抓取成功率，建议排查" >> "$REPORT" ;;
    esac
fi

echo "" >> "$REPORT"
echo "---" >> "$REPORT"
echo "**勘测完成**。进入阶段② 镜像。" >> "$REPORT"

echo "✅ recon.sh 完成 → $REPORT"
cat "$REPORT"
