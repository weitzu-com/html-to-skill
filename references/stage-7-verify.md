# 阶段⑦ 验证 — 五维质检清单

## 维度一：覆盖完整

```
方法：随机抽取 20 页（从 page_manifest.jsonl），检查是否在 references/ 中有对应内容

通过标准：20/20 全部有对应内容
不通过：标记缺失页面 → 回阶段④补蒸馏 → 阶段⑥重新打包
```

## 维度二：信息准确

```
方法：从网站中抽取 10 个关键数据点（API签名/版本号/配置项/价格/日期）
      与 references/ 中对应内容逐一对比

通过标准：10/10 零错误
不通过：修正错误 → 标注来源 → 回阶段④重蒸馏该页
一票否决：错误率 > 10%（即 >1 个错误）
```

## 维度三：结构合理

```
方法：对比 references/ 的文件划分 vs 网站原始板块结构

通过标准：偏差 < 20%（即 references 文件数与网站板块数的差异 < 20%）
不通过：调整文件拆分 → 回阶段④重新分组
```

## 维度四：可用可查

```
方法：用 5 个真实查询测试 Agent 能否定位到正确文件。查询覆盖：
  1. "这个网站是做什么的？" → references/01-overview/
  2. "怎么安装/开始？" → references/02-getting-started/
  3. "API 怎么认证？" → references/03-api/authentication.md
  4. "有什么常见问题？" → references/05-faq/
  5. "最新版本是什么？" → 任何 release/changelog 文件

通过标准：5/5 正确定位
不通过：增强索引(回阶段⑤) → 重新验证
```

## 维度五：边界清晰

```
方法：检查 SKILL.md 中的 ✅ 能力声明 和 ❌ 不适用场景 是否准确

检查项：
- [ ] ✅ 声明的能力在 references/ 中都有对应内容
- [ ] ❌ 声明的边界与网站实际内容一致（不会"能但说不能"）
- [ ] ⚠️ 时效/版本限制已声明
- [ ] 触发词能从 references/index.md 找到对应文件路径

一票否决：✅ 声明的能力在 references/ 中找不到对应内容
```

## 链接完整性检查脚本

```bash
#!/bin/bash
# 检查 references/ 内所有相对链接
python3 -c "
import os, re, sys

skill_dir = sys.argv[1] if len(sys.argv) > 1 else '.'
refs_dir = os.path.join(skill_dir, 'references')
broken = []
total = 0

for root, dirs, files in os.walk(refs_dir):
    for f in files:
        if not f.endswith('.md'):
            continue
        fpath = os.path.join(root, f)
        content = open(fpath).read()
        for m in re.finditer(r'\[([^\]]*)\]\(([^)]+)\)', content):
            total += 1
            link = m.group(2)
            if link.startswith(('http://', 'https://', '#')):
                continue
            target = os.path.normpath(os.path.join(os.path.dirname(fpath), link))
            if not os.path.exists(target):
                broken.append(f'{f} → {link} (resolved: {target})')

print(f'Total links: {total}')
print(f'Dead links: {len(broken)}')
for b in broken:
    print(f'  DEAD: {b}')

sys.exit(0 if len(broken) == 0 else 1)
" "$1"
```

## 验证报告模板

```markdown
# 验证报告：<skill-name> v1.0
> 日期：YYYY-MM-DD | 验省独立审查

## 五维结果
| 维度 | 结果 | 得分 | 备注 |
|------|------|------|------|
| 覆盖完整 | ✅/❌ | X/20 | |
| 信息准确 | ✅/❌ | X/10 | |
| 结构合理 | ✅/❌ | X% | |
| 可用可查 | ✅/❌ | X/5 | |
| 边界清晰 | ✅/❌ | — | |

## 链接完整性
- 总链接：N
- 死链：N

## 数据统计
| 指标 | 值 |
|------|-----|
| 源站页数 | N |
| 蒸馏后字数 | N |
| 压缩比 | N:1 |
| Skill 目录大小 | N MB |

## PDCA 反馈
- 阶段①改进建议：
- 阶段②改进建议：
- 阶段④改进建议：
- 其他：

## 结论
✅ 通过 / ❌ 不通过，需退回阶段 N
```
