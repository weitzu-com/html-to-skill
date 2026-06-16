#!/bin/bash
# verify_skill.sh — 阶段⑦ 五维验证 + 链接完整性检查
# 用法: bash scripts/verify_skill.sh skill-<name>/
set -euo pipefail

SKILL_DIR="${1:?用法: bash verify_skill.sh <skill-dir>}"
SKILL_DIR="$(cd "$SKILL_DIR" && pwd)"

echo "🔍 验证 Skill: $SKILL_DIR"
echo ""

# ── 结构完整性 ──
echo "=== 结构完整性 ==="
PASS=0
FAIL=0

check_exists() {
    if [ -f "$SKILL_DIR/$1" ] || [ -d "$SKILL_DIR/$1" ]; then
        echo "  ✅ $1"
        PASS=$((PASS + 1))
    else
        echo "  ❌ $1 缺失"
        FAIL=$((FAIL + 1))
    fi
}

check_exists "SKILL.md"
check_exists "references/"
check_exists "README.md"

# llms.txt 和 .metadata.json 对于元技能（生成器）是可选的
if [ -f "$SKILL_DIR/llms.txt" ]; then
    echo "  ✅ llms.txt"
    PASS=$((PASS + 1))
else
    echo "  ⚠️ llms.txt 不存在（元技能可接受）"
fi
if [ -f "$SKILL_DIR/.metadata.json" ]; then
    echo "  ✅ .metadata.json"
    PASS=$((PASS + 1))
else
    echo "  ⚠️ .metadata.json 不存在（元技能可接受）"
fi

# SKILL.md 行数
LINES=$(wc -l < "$SKILL_DIR/SKILL.md" | tr -d ' ')
if [ "$LINES" -le 500 ]; then
    echo "  ✅ SKILL.md 行数: $LINES (≤500)"
else
    echo "  ❌ SKILL.md 行数: $LINES (>500，需精简)"
    FAIL=$((FAIL + 1))
fi

echo ""

# ── 内容质量 ──
echo "=== 内容质量 ==="

# 检查 references/ 文件不少于3个
REF_COUNT=$(find "$SKILL_DIR/references" -name "*.md" | wc -l | tr -d ' ')
if [ "$REF_COUNT" -ge 3 ]; then
    echo "  ✅ references/ 文件数: $REF_COUNT (≥3)"
else
    echo "  ❌ references/ 文件数: $REF_COUNT (<3)"
    FAIL=$((FAIL + 1))
fi

# 检查无空文件
EMPTY_FILES=$(find "$SKILL_DIR/references" -name "*.md" -size 0 | wc -l | tr -d ' ')
if [ "$EMPTY_FILES" -eq 0 ]; then
    echo "  ✅ 无空 reference 文件"
else
    echo "  ❌ 空 reference 文件: $EMPTY_FILES 个"
    FAIL=$((FAIL + 1))
fi

# llms.txt 非空（元技能可无）
if [ -f "$SKILL_DIR/llms.txt" ]; then
    if [ -s "$SKILL_DIR/llms.txt" ]; then
        LLMS_SIZE=$(wc -c < "$SKILL_DIR/llms.txt" | tr -d ' ')
        echo "  ✅ llms.txt: ${LLMS_SIZE} bytes"
    else
        echo "  ❌ llms.txt 存在但为空"
        FAIL=$((FAIL + 1))
    fi
else
    echo "  ⚠️ llms.txt 不存在（元技能可接受）"
fi

echo ""

# ── 链接完整性 ──
echo "=== 链接完整性 ==="
python3 -c "
import os, re, sys

skill_dir = '$SKILL_DIR'
refs_dir = os.path.join(skill_dir, 'references')
broken = []
total = 0

for root, dirs, files in os.walk(refs_dir):
    # 跳过隐藏目录
    dirs[:] = [d for d in dirs if not d.startswith('.')]
    for f in files:
        if not f.endswith('.md'):
            continue
        fpath = os.path.join(root, f)
        try:
            with open(fpath) as fh:
                content = fh.read()
        except:
            continue
        for m in re.finditer(r'\[([^\]]*)\]\(([^)]+)\)', content):
            total += 1
            link = m.group(2)
            if link.startswith(('http://', 'https://', '#', 'mailto:')):
                continue
            if link.startswith('/'):
                target = os.path.normpath(os.path.join(skill_dir, link.lstrip('/')))
            else:
                target = os.path.normpath(os.path.join(os.path.dirname(fpath), link))
            if not os.path.exists(target):
                broken.append(f'{os.path.relpath(fpath, skill_dir)} → {link}')

print(f'  总链接: {total}')
print(f'  死链: {len(broken)}')
for b in broken:
    print(f'  ❌ DEAD: {b}')

sys.exit(0 if len(broken) == 0 else 1)
" 2>&1

LINK_EXIT=$?
if [ $LINK_EXIT -eq 0 ]; then
    echo "  ✅ 链接完整性通过"
else
    echo "  ❌ 存在死链"
    FAIL=$((FAIL + 1))
fi

echo ""

# ── .metadata.json 完整性 ──
echo "=== .metadata.json ==="
if [ -f "$SKILL_DIR/.metadata.json" ]; then
    python3 -c "
import json, sys
with open('$SKILL_DIR/.metadata.json') as f:
    meta = json.load(f)
required = ['source_url', 'captured_at', 'last_updated', 'skill_version']
missing = [k for k in required if k not in meta]
if missing:
    print(f'  ❌ 缺少字段: {missing}')
    sys.exit(1)
print(f'  ✅ 所有必填字段完整')
print(f'  source_url: {meta[\"source_url\"]}')
print(f'  captured_at: {meta[\"captured_at\"]}')
print(f'  version: {meta[\"skill_version\"]}')
" 2>&1
    META_EXIT=$?
    if [ $META_EXIT -ne 0 ]; then
        FAIL=$((FAIL + 1))
    fi
else
    echo "  ⚠️ .metadata.json 不存在，跳过验证"
fi

echo ""

# ── 触发词闭环检查 ──
echo "=== 触发词闭环 ==="
TRIGGERS=$(grep '^- `' "$SKILL_DIR/SKILL.md" 2>/dev/null | sed 's/^- `//' | sed 's/`$//' | head -5 || echo "")
if [ -n "$TRIGGERS" ]; then
    echo "  ✅ SKILL.md 含触发词声明"
    echo "$TRIGGERS" | while read t; do
        echo "     - $t"
    done
else
    echo "  ⚠️ 未找到清晰的触发词列表（建议在 SKILL.md 中用 \`- \`trigger\`\` 格式声明）"
fi

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "验证结果"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  通过: $PASS"
echo "  失败: $FAIL"

if [ "$FAIL" -eq 0 ]; then
    echo ""
    echo "✅ 全部通过。Skill 可部署。"
    exit 0
else
    echo ""
    echo "❌ 存在 $FAIL 项失败，需修复后重新验证。"
    exit 1
fi
