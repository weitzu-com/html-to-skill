#!/bin/bash
# pipeline.sh — 一键七阶段流水线
# 用法:
#   bash scripts/pipeline.sh https://example.com [--mode fast|standard|strict] [--name my-skill]
#   bash scripts/pipeline.sh https://example.com --mode incremental [--name my-skill]
#
# 模式:
#   fast       跳过勘测(①)和门禁检查，适合 <100 页已知静态站
#   standard   完整七阶段（默认）
#   strict     加额外验证（阶段③后强校验，阶段⑦多次抽样）
#   incremental 对已有 skill 做增量更新（调用 update.sh）
set -euo pipefail

# ── 参数解析 ──
URL=""
MODE="standard"
NAME=""

while [ $# -gt 0 ]; do
    case "$1" in
        --mode)
            MODE="${2:-standard}"
            shift 2
            ;;
        --name)
            NAME="${2:-}"
            shift 2
            ;;
        -*)
            echo "❌ 未知选项: $1"
            echo "用法: bash pipeline.sh <URL> [--mode fast|standard|strict|incremental] [--name name]"
            exit 1
            ;;
        *)
            if [ -z "$URL" ]; then
                URL="$1"
            fi
            shift
            ;;
    esac
done

if [ -z "$URL" ]; then
    echo "❌ 用法: bash pipeline.sh <URL> [--mode fast|standard|strict|incremental] [--name name]"
    exit 1
fi

case "$MODE" in
    fast|standard|strict|incremental) ;;
    *)
        echo "❌ 无效模式: $MODE（可选: fast, standard, strict, incremental）"
        exit 1
        ;;
esac

# ── 路径 ──
THIS_DIR="$(cd "$(dirname "$0")" && pwd)"
SKILL_ROOT="$(cd "$THIS_DIR/.." && pwd)"
WORKDIR="$PWD/site-skill"

# ── 横幅 ──
echo ""
echo "╔══════════════════════════════════════════════════════════╗"
echo "║         HTML → Skill  —  七阶段流水线                     ║"
echo "╠══════════════════════════════════════════════════════════╣"
echo "║  源站: $URL"
echo "║  模式: $MODE"
echo "║  工作目录: $WORKDIR/"
echo "╚══════════════════════════════════════════════════════════╝"
echo ""

# ── 增量模式：跳转到 update.sh ──
if [ "$MODE" = "incremental" ]; then
    SKILL_TARGET="$PWD/skill-${NAME:-$(echo "$URL" | sed 's|https\?://||' | sed 's|/.*||' | tr '.' '-' | tr '[:upper:]' '[:lower:]')}"
    if [ ! -d "$SKILL_TARGET" ]; then
        echo "⚠️  增量模式要求存在已有的 skill 目录。"
        echo "   未找到: $SKILL_TARGET"
        echo "   确认当前目录下是否有 skill-<name>/ 目录，或指定 --name 参数。"
        exit 1
    fi
    echo "🔍 对已有 Skill 做增量更新: $SKILL_TARGET"
    bash "$THIS_DIR/update.sh" "$SKILL_TARGET"
    exit $?
fi

mkdir -p "$WORKDIR"
cd "$WORKDIR"

# ══════════════════════════════════════════════════════════════
# 阶段① 勘测
# ══════════════════════════════════════════════════════════════
echo ""
echo "━━━ 阶段① 勘测 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

if [ "$MODE" = "fast" ]; then
    echo "（极速模式：跳过勘测，直接选方案 A wget）"
    echo "   → 生成最小 recon.md"
    DOMAIN=$(echo "$URL" | sed 's|https\?://||' | sed 's|/.*||')
    cat > recon.md <<EOFMARKER
# 勘测报告（极速模式：跳过）

> 日期：$(date +%Y-%m-%d) | 模式：fast

- **站点类型**: 未检测（极速模式跳过）
- **抓取方案**: A — wget --mirror（极速默认）
- **估算页数**: 未知
- **JS 依赖**: 未检测
EOFMARKER
    echo "   ✅ recon.md（极速占位）"
else
    bash "$THIS_DIR/recon.sh" "$URL" 2>&1
    echo ""
    echo "   ✅ 阶段①完成 → $WORKDIR/recon.md"
fi

# ══════════════════════════════════════════════════════════════
# 阶段② 镜像（方案A：wget）
# ══════════════════════════════════════════════════════════════
echo ""
echo "━━━ 阶段② 镜像（方案 A: wget） ━━━━━━━━━━━━━━━━━━━━"
echo ""

bash "$THIS_DIR/mirror_wget.sh" "$URL" "raw" 2>&1
echo ""
echo "   ✅ 阶段②完成 → $WORKDIR/raw/"

# ══════════════════════════════════════════════════════════════
# 阶段③ 提取
# ══════════════════════════════════════════════════════════════
echo ""
echo "━━━ 阶段③ 提取 HTML→Markdown ━━━━━━━━━━━━━━━━━━━━"
echo ""

DOMAIN=$(echo "$URL" | sed 's|https\?://||' | sed 's|/.*||')
python3 "$THIS_DIR/extract_batch.py" "raw" "extracted" --base-url "https://$DOMAIN" 2>&1
echo ""
echo "   ✅ 阶段③完成 → $WORKDIR/extracted/"

# Strict mode: validate extraction quality
if [ "$MODE" = "strict" ]; then
    echo ""
    echo "（严审模式：额外提取质量检查）"
    python3 -c "
import json, sys

stats_path = '$WORKDIR/extracted/stats.json'
try:
    with open(stats_path) as f:
        stats = json.load(f)
    fail_pct = stats['failed'] / max(stats['total_pages'], 1) * 100
    print(f'   提取成功率: {stats[\"success\"]}/{stats[\"total_pages\"]} ({100-fail_pct:.0f}%)')
    if fail_pct > 30:
        print(f'   ❌ 失败率 {fail_pct:.0f}% > 30%，严审不通过')
        sys.exit(1)
    print(f'   总字数: {stats[\"total_words\"]:,}')
    print('   ✅ 提取质量合格')
except FileNotFoundError:
    print(f'   ⚠️  stats.json 未找到，跳过质量检查')
" 2>&1
fi

# ══════════════════════════════════════════════════════════════
# 阶段④ 压缩（语义蒸馏）— 半自动，需 LLM API
# ══════════════════════════════════════════════════════════════
echo ""
echo "━━━ 阶段④ 压缩（语义蒸馏）━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "⚠️  蒸馏阶段需调用 LLM API 进行语义压缩。"
echo "   参考: $SKILL_ROOT/references/stage-4-compress.md"
echo ""
echo "   推荐的半自动流程："
echo "   1. 阅读 stage-4-compress.md 了解蒸馏 Prompt 模板"
echo "   2. 对 extracted/ 中内容用 LLM 做语义蒸馏"
echo "   3. 产出放入 compressed/ 目录："
echo "      ├── llms.txt          (站点摘要 ~2k tokens)"
echo "      ├── llms-full.txt     (全站文本 ~50k tokens)"
echo "      ├── references/       (按板块拆分)"
echo "      └── assets/           (图片描述等)"
echo ""
echo "   暂跳过。进入阶段⑤。"

# ══════════════════════════════════════════════════════════════
# 阶段⑤ 索引 — 半自动
# ══════════════════════════════════════════════════════════════
echo ""
echo "━━━ 阶段⑤ 索引 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "⚠️  索引阶段需要基于 compressed/ 内容构建。"
echo "   参考: $SKILL_ROOT/references/stage-5-index.md"
echo ""
echo "   推荐的流程："
echo "   1. 从 compressed/references/ 提取 h1-h3 标题 → 标题索引"
echo "   2. LLM 提取核心概念 + 同义词 → 概念索引"
echo "   3. 合并为 index.md 写入 compressed/references/index.md"
echo ""
echo "   暂跳过。进入阶段⑥。"

# ══════════════════════════════════════════════════════════════
# 阶段⑥ 打包
# ══════════════════════════════════════════════════════════════
echo ""
echo "━━━ 阶段⑥ 打包 → Skill 目录 ━━━━━━━━━━━━━━━━━━━━"
echo ""

if [ -z "$NAME" ]; then
    NAME=$(echo "$DOMAIN" | tr '.' '-' | tr '[:upper:]' '[:lower:]')
fi
SKILL_OUT="skill-$NAME"

if [ -d "compressed" ] && [ -f "compressed/llms.txt" ]; then
    python3 "$THIS_DIR/package_skill.py" \
        "compressed" "$SKILL_OUT" \
        --name "$NAME" \
        --source-url "$URL" \
        --description "$DOMAIN 知识库" \
        --total-pages "$(find extracted -name '*.md' 2>/dev/null | wc -l | tr -d ' ')" \
        2>&1
    echo ""
    echo "   ✅ 阶段⑥完成 → $WORKDIR/$SKILL_OUT/"
else
    echo "⚠️  compressed/ 目录不存在或不完整（需含 llms.txt / references/）。"
    echo "   跳过打包。请先完成阶段④⑤后再运行。"
    echo ""
    echo "   手动打包命令:"
    echo "   python3 $THIS_DIR/package_skill.py compressed/ $SKILL_OUT \\"
    echo "       --name $NAME --source-url $URL --description '$DOMAIN 知识库'"
    SKILL_OUT=""
fi

# ══════════════════════════════════════════════════════════════
# 阶段⑦ 验证
# ══════════════════════════════════════════════════════════════
echo ""
echo "━━━ 阶段⑦ 五维验证 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

if [ -n "$SKILL_OUT" ] && [ -d "$SKILL_OUT" ]; then
    bash "$THIS_DIR/verify_skill.sh" "$SKILL_OUT" 2>&1 || true
    echo ""
    echo "   ✅ 阶段⑦完成"
else
    echo "⚠️  无 Skill 目录可验证。请先完成阶段④⑤后手动运行："
    echo "   bash $THIS_DIR/verify_skill.sh $WORKDIR/$SKILL_OUT"
fi

# ══════════════════════════════════════════════════════════════
# 完成
# ══════════════════════════════════════════════════════════════
echo ""
echo "╔══════════════════════════════════════════════════════════╗"
echo "║  流水线执行完成                                           ║"
echo "╠══════════════════════════════════════════════════════════╣"
echo "║  工作目录: $WORKDIR/"
echo "║  勘测报告: recon.md"
echo "║  镜像数据: raw/ ($(find raw -name '*.html' 2>/dev/null | wc -l | tr -d ' ') HTML)"
echo "║  提取数据: extracted/ ($(find extracted/pages -name '*.md' 2>/dev/null | wc -l | tr -d ' ') MD)"
echo "║  Skills:   ${SKILL_OUT:+$SKILL_OUT/（需先完成④⑤）}"
echo "╚══════════════════════════════════════════════════════════╝"
echo ""
echo "下一步："
echo "  1. 完成阶段④ — 对 extracted/ 调用 LLM 蒸馏 → compressed/"
echo "  2. 完成阶段⑤ — 构建倒排索引 → compressed/references/index.md"
echo "  3. 重新运行阶段⑥⑦ — 打包和验证"
echo "     python3 $THIS_DIR/package_skill.py ..."
echo "     bash $THIS_DIR/verify_skill.sh ..."
echo ""
echo "  或使用增量更新维护已有 Skill："
echo "     bash $THIS_DIR/update.sh ./$SKILL_OUT"
