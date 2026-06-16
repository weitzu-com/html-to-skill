# 阶段⑥ 打包 — Skill 目录生成逻辑

## SKILL.md 各 section 的自动填充逻辑

### 数据源映射

| SKILL.md 段落 | 数据来源 | 填充策略 |
|--------------|---------|---------|
| `name`（frontmatter） | `.metadata.json` → `name` | 直接取值，转小写+连字符 |
| `description`（frontmatter） | `.metadata.json` → `description` | 直接取值 |
| 标题 & 第一性原理 | `.metadata.json` → `name` + `site_url` | 模板填充：`{name} — {site_url} 全量内容打包为 Skill` |
| 何时使用 / 不适用 | 模板固定文本 + `.metadata.json` | 前端插入站点类型和规模 |
| 七阶段流水线总览 | 模板固定文本 | 不变 |
| 阶段①-⑦ 描述 | `.metadata.json` → `page_count` + `site_type` + `js_dependency` + `antiscrape_level` | 模板填充判断参数 |
| 决策树速查 | 根据勘测结果条件生成 | 只保留适用分支 |
| 质量门禁速查 | 模板固定文本 | 不变 |
| 脚本资产 | `.metadata.json` 或扫描 `scripts/` 目录 | 扫描实际存在的脚本文件 |
| 反模式 | 模板固定文本 | 不变 |
| 技能依赖 | `.metadata.json` → `requires` + `optional` | 转列表 |
| 输出路径约定 | 模板固定文本 | 不变 |
| 参考 | 扫描 `references/` 目录 | 自动生成文件列表 |

### 填充代码伪代码

```python
def generate_skill_md(metadata, template_path, refs_dir, scripts_dir):
    with open(template_path) as f:
        template = f.read()
    
    # 1. 基本信息
    result = template.replace('{{NAME}}', metadata['name'])
    result = result.replace('{{SITE_URL}}', metadata['site_url'])
    result = result.replace('{{DESCRIPTION}}', metadata['description'])
    
    # 2. 阶段描述中的参数化内容
    stage_params = {
        'site_type': metadata.get('site_type', '网站'),
        'page_count': metadata.get('page_count', 'N'),
        'js_level': metadata.get('js_dependency', 'none'),
        'antiscrape_level': metadata.get('antiscrape_level', 0),
    }
    result = apply_stage_params(result, stage_params)
    
    # 3. 参考资料列表（自动扫描 references/）
    ref_files = sorted(os.listdir(refs_dir))
    ref_lines = []
    for rf in ref_files:
        if rf.endswith('.md'):
            # 从文件头部读取描述（第一个 # 标题后的行）
            desc = extract_description(os.path.join(refs_dir, rf))
            ref_lines.append(f"- `references/{rf}` — {desc}")
    result = result.replace('{{REFERENCES}}', '\n'.join(ref_lines))
    
    # 4. 脚本资产列表（自动扫描 scripts/）
    script_files = sorted(os.listdir(scripts_dir))
    script_lines = []
    for sf in script_files:
        if os.access(os.path.join(scripts_dir, sf), os.X_OK) or sf.endswith('.py'):
            stage = detect_stage(sf)
            desc = extract_script_description(os.path.join(scripts_dir, sf))
            script_lines.append(f"| `scripts/{sf}` | {desc} | {stage} |")
    result = result.replace('{{SCRIPTS}}', '\n'.join(script_lines))
    
    return result
```

---

## 触发词自动生成算法

### 算法步骤

```python
def generate_triggers(metadata, headings_table, keyword_table, top_n=10):
    """
    从 h1/h2 标题 + 关键词表提取 top N 触发词。
    
    Args:
        metadata: 站点元数据
        headings_table: 所有页面的 h1/h2 标题列表
        keyword_table: 关键词表（概念名列表）
        top_n: 返回的触发词数量
    
    Returns:
        list of (trigger_word, source, importance)
    """
    candidates = []
    
    # 来源 1: h1 标题（权重 3x）
    for h1 in metadata.get('h1_titles', []):
        candidates.append((h1, 'h1', 3.0))
    
    # 来源 2: h2 标题（权重 2x）
    for h2 in metadata.get('h2_titles', []):
        candidates.append((h2, 'h2', 2.0))
    
    # 来源 3: 关键词表 top concepts（权重 1.5x）
    for keyword in keyword_table[:top_n * 2]:
        candidates.append((keyword, 'keyword', 1.5))
    
    # 来源 4: 站点名/品牌名（权重 5x, 强制加入）
    if metadata.get('site_name'):
        candidates.append((metadata['site_name'], 'brand', 5.0))
    
    # 去重 + 排序 + 截取 top_n
    seen = set()
    ranked = []
    for word, source, weight in sorted(candidates, key=lambda x: -x[2]):
        word_lower = word.lower().strip()
        if word_lower not in seen and len(word) > 1:
            seen.add(word_lower)
            ranked.append((word, source))
    
    return ranked[:top_n]
```

### 触发词在 SKILL.md 中的位置

在 frontmatter 的 `description` 末尾追加：

```yaml
description: |
  把 https://example.com 打包成一个 Claude Code Skill。
  触发词：安装, 配置, API认证, 部署, 故障排除, 定价, 架构, 最佳实践, CLI, SDK
```

### 触发词选择原则

1. **领域特异性**：选择该网站独有的术语，而不是通用词
2. **搜索频次**：优先选用户最可能搜索的词汇
3. **覆盖均衡**：覆盖不同板块（不要全部来自同一板块）
4. **长度适中**：单个词 2-6 字为佳，不超过 15 字

---

## 冲突检测流程

### 检测步骤

```plaintext
步骤 1: 读取新 Skill 名（从 .metadata.json 或用户指定）
步骤 2: 扫描 ~/.claude/skills/ 目录，列出所有子目录名
步骤 3: 对比：
   ┌─────────────────────────────────────┐
   │ 新 skill 名 vs 已有 skill 目录名     │
   ├─────────────────────────────────────┤
   │ 完全匹配 → ❌ 冲突                    │
   │ 前缀匹配 → ⚠️ 建议换名               │
   │ 后缀匹配 → ⚠️ 建议换名               │
   │ 无匹配 → ✅ 通过                     │
   └─────────────────────────────────────┘
步骤 4: 输出冲突报告
步骤 5: 如有冲突，进入解决流程
```

### 冲突解决流程

```python
def resolve_conflict(new_name, existing_skills):
    suggestions = []
    
    # 方案 1: 加区分后缀
    suggestions.append(f"{new_name}-docs")
    suggestions.append(f"{new_name}-guide")
    suggestions.append(f"{new_name}-ref")
    
    # 方案 2: 加版本号
    suggestions.append(f"{new_name}-v2")
    
    # 方案 3: 加站点标识
    domain = metadata.get('site_url', '').replace('https://', '').replace('http://', '').split('.')[0]
    suggestions.append(f"{domain}-{new_name}")
    suggestions.append(f"{domain}-docs")
    
    return suggestions
```

### 自动化集成

```python
def check_conflict(metadata, skills_dir="~/.claude/skills/"):
    skills_dir = os.path.expanduser(skills_dir)
    new_name = metadata['name']
    
    if not os.path.exists(skills_dir):
        return {"status": "PASS", "message": "Skills 目录不存在，无冲突"}
    
    existing = [d for d in os.listdir(skills_dir) if os.path.isdir(os.path.join(skills_dir, d))]
    
    conflicts = []
    warnings = []
    for exist in existing:
        if exist == new_name:
            conflicts.append(f"完全匹配: '{exist}'")
        elif exist.startswith(new_name) or new_name.startswith(exist):
            warnings.append(f"前缀重叠: '{new_name}' ↔ '{exist}'")
    print(f"Checking conflicts for {new_name}: {len(conflicts)} conflicts, {len(warnings)} warnings")
    
    return {
        "status": "FAIL" if conflicts else "PASS",
        "conflicts": conflicts,
        "warnings": warnings,
        "suggestions": resolve_conflict(new_name, existing) if conflicts else []
    }
```

---

## .metadata.json 完整 Schema

### 必填字段

```json5
{
  "name": "my-skill",                         // Skill 目录名（小写+连字符）
  "version": "1.0.0",                         // 语义化版本
  "description": "把 example.com 打包为 Skill", // 简短描述
  "site_url": "https://example.com",          // 源站 URL
  "generated_at": "2025-06-16T10:30:00Z",     // 生成时间
  "pipeline_version": "v1.0",                 // 流水线版本
  "site_type": "文档站",                       // 站点类型
  "page_count": 150,                          // 源站总页数
  "extracted_count": 145,                     // 成功提取页数
  "js_dependency": "none",                    // none/medium/heavy
  "antiscrape_level": 0,                      // 0/1/2/3
}
```

### 可选字段

```json5
{
  "languages": ["zh-CN", "en"],               // 站点语言
  "last_crawl": "2025-06-15",                 // 上次抓取日期
  "compression_ratio": 12.5,                  // 压缩比
  "total_tokens_l1": 2048,                    // L1 token 数
  "total_tokens_l2": 45000,                   // L2 token 数
  "requires": ["scrapling", "opencli"],        // 必需依赖 skill
  "optional": ["mdream", "docsdl"],           // 可选依赖 skill
  "tags": ["文档", "API", "配置"],             // 分类标签
  "triggers": ["安装", "配置", "API认证"],     // 触发词
  "maintainer": "weitzu-com",                 // 维护者
  "license": "MIT",                           // 许可证
  "headings_summary": {                       // 标题统计
    "h1_count": 10,
    "h2_count": 45,
    "h3_count": 120
  },
  "incremental": {                            // 增量更新信息
    "base_version": "1.0.0",
    "changed_files": ["references/03-api/authentication.md"],
    "update_date": "2025-07-01"
  }
}
```

### 生成代码

```python
def generate_metadata(recon_result, stats, scripts, site_url):
    return {
        "name": sanitize_name(site_url),
        "version": "1.0.0",
        "description": f"把 {site_url} 打包为 Skill",
        "site_url": site_url,
        "generated_at": datetime.utcnow().isoformat() + "Z",
        "pipeline_version": "v1.0",
        "site_type": recon_result.get('site_type', '未知'),
        "page_count": stats.get('total_pages', 0),
        "extracted_count": stats.get('extracted_pages', 0),
        "js_dependency": recon_result.get('js_dependency', 'none'),
        "antiscrape_level": recon_result.get('antiscrape_level', 0),
        "requires": detect_required_scripts(scripts),
        "optional": [],
        "triggers": stats.get('triggers', []),
        "headings_summary": stats.get('headings_summary', {}),
    }
```
