#!/bin/bash
# mirror_wget.sh — 阶段② 方案A：wget 全站镜像
# 用法: bash scripts/mirror_wget.sh https://example.com [output_dir]
set -euo pipefail

URL="${1:?用法: bash mirror_wget.sh <URL> [output_dir]}"
OUTDIR="${2:-site-skill/raw}"
DOMAIN=$(echo "$URL" | sed 's|https\?://||' | sed 's|/.*||')

mkdir -p "$OUTDIR"

echo "🔄 开始镜像: $URL → $OUTDIR"
echo "   域名: $DOMAIN"
echo ""

wget \
    --mirror \
    --page-requisites \
    --convert-links \
    --adjust-extension \
    --no-parent \
    --wait=1 \
    --random-wait \
    --limit-rate=500k \
    --timeout=30 \
    --tries=3 \
    --reject='*.css,*.js,*.woff,*.woff2,*.ttf,*.eot,*.ico,*.svg,*.png,*.jpg,*.jpeg,*.gif,*.webp' \
    --no-verbose \
    --show-progress \
    -e robots=off \
    --directory-prefix="$OUTDIR" \
    --domains="$DOMAIN" \
    "$URL" || {
        echo ""
        echo "⚠️ wget 返回非零退出码，部分页面可能失败"
        echo "请检查 $OUTDIR 内容完整性"
    }

echo ""
echo "✅ 镜像完成 → $OUTDIR"
echo ""
echo "统计:"
find "$OUTDIR" -name "*.html" -o -name "*.htm" | wc -l | xargs echo "  HTML 文件:"
find "$OUTDIR" -name "*.pdf" | wc -l | xargs echo "  PDF 文件:"
du -sh "$OUTDIR" 2>/dev/null | awk '{print "  总大小: " $1}'

# 生成页面清单
echo "📋 生成 page_manifest.jsonl..."
python3 -c "
import os, json

outdir = '$OUTDIR'
manifest_path = os.path.join(os.path.dirname(outdir), 'page_manifest.jsonl')
count = 0
with open(manifest_path, 'w') as mf:
    for root, dirs, files in os.walk(outdir):
        for f in files:
            if f.endswith(('.html', '.htm')):
                fpath = os.path.join(root, f)
                rel = os.path.relpath(fpath, outdir)
                size = os.path.getsize(fpath)
                # 从文件路径反推URL
                url_path = '/' + rel.replace('index.html', '').replace('.html', '')
                mf.write(json.dumps({
                    'url': f'https://$DOMAIN{url_path}',
                    'file': fpath,
                    'size': size
                }) + '\n')
                count += 1
print(f'  清单条目: {count}')
" 2>&1

echo "✅ page_manifest.jsonl 已生成"
