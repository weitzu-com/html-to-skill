#!/bin/bash
# update.sh — 增量更新已有 Skill（阶段①~③自动化，④⑤标记 TODO）
# 用法:
#   bash scripts/update.sh <skill-dir>
#   bash scripts/update.sh ./skill-my-site
#
# 流程:
#   1. 从 .metadata.json 读取 source_url / last_updated
#   2. curl 抓取 sitemap.xml，对比 .sitemap_cache.xml 找出新 URL
#   3. wget 只抓新页面 → 追加到 raw/
#   4. extract_batch.py 只处理新页面 → extracted/
#   5. 标注：蒸馏(④)和索引(⑤)合并需手动操作
#   6. 更新 .metadata.json 的 last_updated
set -euo pipefail

SKILL_DIR="${1:?用法: bash update.sh <skill-dir>}"
SKILL_DIR="$(cd "$SKILL_DIR" && pwd)" 2>/dev/null || {
    echo "❌ 无法进入目录: $1"; exit 1
}

META="$SKILL_DIR/.metadata.json"
CACHE="$SKILL_DIR/.sitemap_cache.xml"
NEW_PAGES="$SKILL_DIR/new_pages.txt"
RAW_DIR="$SKILL_DIR/raw"
EXTRACTED_DIR="$SKILL_DIR/extracted"

THIS_DIR="$(cd "$(dirname "$0")" && pwd)"

# ── 1. 读取元数据 ──
echo "═══════════════════════════════════════════════"
echo "  增量更新"
echo "═══════════════════════════════════════════════"
echo ""

if [ ! -f "$META" ]; then
    echo "❌ 未找到 $META"
    echo "   请确认 <skill-dir> 是一个有效的 Skill 目录（含 .metadata.json）"
    exit 1
fi

python3 -c "
import json, sys
try:
    with open('$META') as f:
        meta = json.load(f)
    print(f'   Skill: {meta.get(\"skill_version\", \"?\")}')
    print(f'   源站:   {meta[\"source_url\"]}')
    print(f'   上次更新: {meta[\"last_updated\"]}')
    sys.exit(0)
except Exception as e:
    print(f'❌ .metadata.json 解析失败: {e}', file=sys.stderr)
    sys.exit(1)
"

# Extract values
SOURCE_URL=$(python3 -c "import json; print(json.load(open('$META'))['source_url'])" 2>/dev/null) || {
    echo "❌ 无法从 .metadata.json 读取 source_url"; exit 1
}

echo ""

# ── 2. 抓取 sitemap ──
echo "━━━ 步骤 1: 抓取 sitemap ━━━━━━━━━━━━━━━━━━━━━"

SITEMAP_URL="${SOURCE_URL%/}/sitemap.xml"
declare -a CANDIDATES=(
    "$SITEMAP_URL"
    "${SOURCE_URL%/}/sitemap_index.xml"
    "${SOURCE_URL%/}/sitemap.xml.gz"
    "${SOURCE_URL%/}/sitemap/sitemap.xml"
    "${SOURCE_URL%/}/sitemap-index.xml"
)

SITEMAP_CONTENT=""
SITEMAP_FOUND=""
for u in "${CANDIDATES[@]}"; do
    SM=$(curl -sL --max-time 15 "$u" 2>/dev/null || echo "")
    if echo "$SM" | grep -qi '<urlset\|<sitemapindex'; then
        SITEMAP_CONTENT="$SM"
        SITEMAP_FOUND="$u"
        break
    fi
done

if [ -z "$SITEMAP_FOUND" ]; then
    echo "⚠️  未从 $SOURCE_URL 找到任何 sitemap"
    echo "   尝试过的位置:"
    for u in "${CANDIDATES[@]}"; do
        echo "     - $u"
    done
    echo ""
    echo "   ❌ 无法进行增量更新（无 sitemap = 无法发现新页面）"
    exit 1
fi

echo "   ✅ 找到: $SITEMAP_FOUND"

# Save current sitemap for diff
echo "$SITEMAP_CONTENT" > /tmp/_update_sitemap_current.xml
echo ""

# ── 3. Diff 出新 URL ──
echo "━━━ 步骤 2: 对比 sitemap 快照 ━━━━━━━━━━━━━━"

python3 -c "
import os, sys
from xml.etree import ElementTree as ET

def extract_urls(text_or_path, is_path=False):
    \"\"\"从 sitemap XML 提取所有 <loc> URL\"\"\"
    try:
        if is_path:
            if not os.path.exists(text_or_path):
                return set()
            tree = ET.parse(text_or_path)
        else:
            tree = ET.ElementTree(ET.fromstring(text_or_path))
        root = tree.getroot()
        ns = 'http://www.sitemaps.org/schemas/sitemap/0.9'

        urls = set()
        # Try namespaced loc (standard)
        for loc in root.iter('{' + ns + '}loc'):
            urls.add(loc.text.strip())
        # Try non-namespaced loc (some generators omit namespace)
        if not urls:
            for loc in root.iter('loc'):
                urls.add(loc.text.strip())

        return urls
    except Exception as e:
        print(f'   ⚠️  XML 解析错误: {e}', file=sys.stderr)
        return set()

# Current sitemap URLs
current = extract_urls('/tmp/_update_sitemap_current.xml')

# Check if cached sitemap exists (handle both compressed and uncompressed)
cache_path = '$CACHE'
if not os.path.exists(cache_path):
    cache_path = '$CACHE'  # No cache yet

cached = extract_urls(cache_path, is_path=True) if os.path.exists(cache_path) else set()

# Detect sitemap index (contains <sitemap> not <url>) and resolve
# For now, assume flat sitemap — real pipeline should recurse

print(f'   当前 sitemap: {len(current)} 个 URL')
print(f'   缓存 sitemap: {len(cached)} 个 URL')
print()

if len(cached) == 0:
    print('   ⚠️  首次更新（无缓存快照）')
    print('      本次将全部页面视为新增：')
    new_urls = current
elif len(current) < len(cached) * 0.5:
    print(f'   ⚠️  当前 sitemap 比快照少很多')
    print(f'      ({len(current)} vs {len(cached)})')
    print(f'      可能网站改版或 sitemap 变更——暂不标记删除')
    new_urls = current - cached
    # TODO: handle deletions (pages removed from site)
else:
    new_urls = current - cached
    print(f'   新增: {len(new_urls)} 个 URL')

# Write new_pages
with open('$NEW_PAGES', 'w') as f:
    for url in sorted(new_urls):
        if url.strip():
            f.write(url.strip() + '\n')

rel_new_pages = os.path.relpath('$NEW_PAGES', '$SKILL_DIR')
print(f'   写入: {rel_new_pages} ({len(new_urls)} 行)')
print()
"

# Save current sitemap as cache for next run
cp /tmp/_update_sitemap_current.xml "$CACHE"
echo "   ✅ sitemap 快照已更新 → .sitemap_cache.xml"
echo ""

# ── 4. 无新页面 → 提前退出 ──
if [ ! -s "$NEW_PAGES" ]; then
    echo "✅ 无新页面。Skill 已是最新。"
    rm -f "$NEW_PAGES" /tmp/_update_sitemap_current.xml
    exit 0
fi

NEW_COUNT=$(wc -l < "$NEW_PAGES" | tr -d ' ')
echo "🚀 发现 $NEW_COUNT 个新页面"

# ── 5. wget 新页面 ──
echo ""
echo "━━━ 步骤 3: 抓取新页面 ━━━━━━━━━━━━━━━━━━━━━"
mkdir -p "$RAW_DIR"

# Use wget with the same flags as mirror_wget.sh, but only specific URLs
# Strategy: feed URLs via stdin to wget with --force-html mode
# However wget doesn't easily support "download this exact URL list into a tree"
# So we use a Python wrapper for precise single-page fetches

DOMAIN=$(echo "$SOURCE_URL" | sed 's|https\?://||' | sed 's|/.*||')

python3 -c "
import os, sys, subprocess, json
from urllib.parse import urlparse, urljoin

raw_dir = '$RAW_DIR'
new_pages_file = '$NEW_PAGES'
domain = '$DOMAIN'
source_url = '$SOURCE_URL'

with open(new_pages_file) as f:
    urls = [line.strip() for line in f if line.strip()]

total = len(urls)
for i, url in enumerate(urls, 1):
    # Derive relative path for directory structure
    parsed = urlparse(url)
    path = parsed.path.lstrip('/')
    if not path or path.endswith('/'):
        path = path + 'index.html'
    if not path.endswith('.html') and not path.endswith('.htm'):
        path = path + '.html'

    out_path = os.path.join(raw_dir, path)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)

    # Skip if already exists and is non-empty
    if os.path.exists(out_path) and os.path.getsize(out_path) > 100:
        sys.stdout.write(f'   ⏩ [{i}/{total}] 已存在: {url}\\n')
        continue

    # Fetch with wget-style user-agent but single file
    sys.stdout.write(f'   📥 [{i}/{total}] {url}\\n')
    result = subprocess.run(
        ['curl', '-sL', '--max-time', '20',
         '-H', 'User-Agent: Mozilla/5.0 (compatible; html-to-skill/1.0)',
         '-o', out_path, '-w', '%{http_code}',
         url],
        capture_output=True, text=True, timeout=30
    )
    http_code = result.stdout.strip()
    if http_code not in ('200', '301', '302'):
        # Remove empty/unreachable files
        if os.path.exists(out_path) and os.path.getsize(out_path) == 0:
            os.remove(out_path)
        sys.stdout.write(f'      HTTP {http_code} (跳过)\\n')
    else:
        size = os.path.getsize(out_path)
        sys.stdout.write(f'      HTTP {http_code} | {size} bytes\\n')

print()
print(f'   ✅ 抓取完成: {total} 个页面')
"

echo ""

# ── 6. 提取新页面 ──
echo "━━━ 步骤 4: 提取新页面为 Markdown ━━━━━━━━"

EXTRACT_SCRIPT="$THIS_DIR/extract_batch.py"
if [ ! -f "$EXTRACT_SCRIPT" ]; then
    echo "⚠️  找不到 extract_batch.py（期望位置: $EXTRACT_SCRIPT）"
    echo "   跳过自动化提取。手动运行:"
    echo "   python3 extract_batch.py \"$RAW_DIR\" \"$EXTRACTED_DIR\" --base-url \"https://$DOMAIN\""
else
    python3 "$EXTRACT_SCRIPT" "$RAW_DIR" "$EXTRACTED_DIR" --base-url "https://$DOMAIN" 2>&1
    echo ""
    echo "   ✅ 提取完成 → $EXTRACTED_DIR/"
fi

echo ""

# ── 7. TODO 标注 ──
echo "━━━ 步骤 5: 后续步骤说明 ━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "⚠️  ===== 蒸馏(阶段④)和索引(阶段⑤)需手动完成 ===== "
echo ""
echo "    新页面已抓取到 raw/ 并提取到 extracted/，"
echo "    但将新内容合并到 references/ 需要 LLM 蒸馏。"
echo ""
echo "    推荐两种方式："
echo ""
echo "    A) 手动合并（少量新页）"
echo "       1. 阅读 extracted/ 中新页面的 MD 文件"
echo "       2. 将内容手动插入 compressed/references/ 对应位置"
echo "       3. 更新 compressed/llms.txt 和 compressed/llms-full.txt"
echo "       4. 重新编译索引：python3 $THIS_DIR/../scripts/build_index.py"
echo "       5. 重新打包：python3 $THIS_DIR/../scripts/package_skill.py ..."
echo ""
echo "    B) 重新运行完整流水线（大量新页）"
echo "       1. 保留 site-skill/raw/ 和 site-skill/extracted/"
echo "       2. 从阶段④恢复: 对 extracted/ 做 LLM 蒸馏 → compressed/"
echo "       3. 运行阶段⑤: 索引构建"
echo "       4. 运行阶段⑥⑦: 打包和验证"
echo ""

# ── 8. 更新 .metadata.json ──
echo "━━━ 步骤 6: 更新元数据 ━━━━━━━━━━━━━━━━━━━━━"

python3 -c "
import json
from datetime import date

with open('$META') as f:
    meta = json.load(f)

today = date.today().isoformat()
meta['last_updated'] = today
meta['total_pages'] = meta.get('total_pages', 0) + $NEW_COUNT

with open('$META', 'w') as f:
    json.dump(meta, f, indent=2, ensure_ascii=False)

print(f'   ✅ .metadata.json 已更新')
print(f'      last_updated → {today}')
print(f'      total_pages  → {meta[\"total_pages\"]}')
"

echo ""
echo "═══════════════════════════════════════════════"
echo "  ✅ 增量更新完成"
echo "  新页面: $NEW_COUNT 个"
echo "  提取到: $EXTRACTED_DIR/"
echo "  新页面列表: $(basename $NEW_PAGES)"
echo "═══════════════════════════════════════════════"
echo ""
echo "后续操作：完成阶段④蒸馏 + 阶段⑤索引后，运行打包和验证。"
