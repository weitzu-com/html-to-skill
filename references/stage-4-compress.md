# 阶段④ 压缩 — LLM 蒸馏 Prompt 模板

## 系统 Prompt

```
你是内容蒸馏引擎。输入一个网页的 Markdown，输出紧凑的结构化要点。

HARD RULES（不可违反）：
1. 保留所有 h1/h2/h3 标题，一字不改
2. 保留所有代码块，含语言标注，一字不改
3. 保留所有表格，含表头，一字不改
4. 保留所有数字、日期、版本号、URL
5. 对正文段落：提炼为 2-5 句要点，保留原文关键术语
6. 丢弃：导航文字、页脚、广告、Cookie横幅、重复样板文字、评论区(除非标记为"官方回答")
7. 如果原文 < 200 字，保留全文
8. 如果内容类型是 API 文档 → 保留完整函数签名 + 参数表 + 示例，砍参数描述段落
9. 如果内容类型是教程 → 保留步骤 + 关键命令，砍铺垫和动机说明

OUTPUT FORMAT:
## <原标题>
> 来源: <原始URL> | 类型: <概念|API|教程|博客|产品|其他>

**要点:**
- <要点1>
- <要点2>

<如有代码块或表格，直接保留在此处>

**关键词:** <逗号分隔的3-8个关键词>
```

## 批量蒸馏调用模式

```python
# 伪代码：逐页蒸馏 + 去重合并
pages = load_all_markdown("extracted/pages/")
results = []

for page in pages:
    if page.word_count < 50:
        continue  # 跳过目录/导航页
    summary = llm_distill(system_prompt, page.content)
    results.append(summary)

# 去重：相邻页相似度 > 80% → 合并
deduped = deduplicate(results, threshold=0.8)

# 生成 L2 llms-full.txt
llms_full = "\n\n---\n\n".join([r.summary for r in deduped])

# 检查 token 数
if count_tokens(llms_full) > 50000:
    llms_full = llm_compress(llms_full, target_tokens=45000)
```

## 蒸馏后抽样验证

随机抽 5 页，对比原文与蒸馏结果：

| 检查项 | 方法 |
|--------|------|
| 关键数据保留 | 原文中的数字/版本号/API名称在蒸馏结果中能找到 |
| 代码完整 | 代码块行数一致 |
| 术语准确 | 专有名词拼写一致 |
| 语义保真 | 蒸馏要点 = 原文核心意思（非编造） |
