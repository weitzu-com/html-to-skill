# 阶段⑤ 索引 — 倒排索引与关键词表格式

## 倒排索引 JSON 完整 Schema

### 索引文件位置

`compressed/references/index.md` 中包含一个 JSON 代码块，格式如下：

### 顶层结构

```json5
{
  "schema_version": "1.0",
  "generated_at": "2025-06-16T10:30:00Z",
  "source_site": "https://example.com",
  "total_files": 12,
  "total_concepts": 85,
  "total_keywords": 210,
  "index": {
    // ... 概念 → 文件映射（见下文）
  },
  "synonyms": {
    // ... 同义词表（见下文）
  }
}
```

### 概念索引（`index` 字段）

每个核心概念映射到 1 个或多个 reference 文件路径：

```json5
{
  "index": {
    "installation": {
      "files": [
        "references/02-getting-started/installation.md",
        "references/03-api/cli-reference.md"
      ],
      "importance": 0.95,           // 0-1, 该概念在站内的重要性
      "related": ["setup", "configure", "deploy"]
    },
    "authentication": {
      "files": [
        "references/03-api/authentication.md",
        "references/04-security/oauth.md"
      ],
      "importance": 0.9,
      "related": ["oauth", "api-key", "jwt", "login"]
    },
    "pricing": {
      "files": [
        "references/06-misc/pricing.md"
      ],
      "importance": 0.7,
      "related": ["plans", "billing", "subscription"]
    }
  }
}
```

**字段说明：**

| 字段 | 类型 | 必需 | 说明 |
|------|------|------|------|
| `files` | string[] | 是 | 引用到该概念的 reference 文件路径（相对于 skill 根目录） |
| `importance` | number | 是 | 重要度评分（0-1），基于标题匹配度 + 出现频次 + 层级深度 |
| `related` | string[] | 否 | 相关概念列表，帮助 Agent 做联想检索 |

### 同义词表（`synonyms` 字段）

```json5
{
  "synonyms": {
    "setup": ["installation", "install", "getting-started", "设置", "安装"],
    "authentication": ["auth", "login", "认证", "登录"],
    "api": ["api", "application programming interface", "接口", "application programming interface (api)"],
    "configuration": ["config", "configure", "configuration", "设置", "配置"],
    "troubleshooting": ["troubleshoot", "debugging", "faq", "常见问题", "故障排除"]
  }
}
```

### 查询匹配逻辑

```python
def find_relevant_files(query, index):
    """
    输入自然语言查询，返回最相关的 reference 文件路径列表。
    """
    query_lower = query.lower().strip()
    candidates = set()
    
    # Layer 1: 直接匹配概念
    for concept, data in index['index'].items():
        if concept in query_lower:
            candidates.update(data['files'])
    
    # Layer 2: 同义词匹配
    for canonical, synonyms in index['synonyms'].items():
        for syn in synonyms:
            if syn in query_lower:
                candidates.update(index['index'][canonical]['files'])
    
    # Layer 3: 按 importance 排序
    scored = [
        (f, index['index'][c]['importance'])
        for f in candidates
        for c in index['index']
        if f in index['index'][c]['files']
    ]
    scored.sort(key=lambda x: -x[1])
    
    return list(dict.fromkeys([f for f, _ in scored]))  # 去重保序
```

---

## 概念提取 Prompt 模板

### 系统 Prompt（给 LLM 用）

```
你是一个知识库索引构建器。输入是一组 reference 文件的 Markdown 内容，
输出是一个结构化的概念清单，用于构建倒排索引。

任务：
1. 识别每个文件中出现的核心概念（名词性术语，专有名称，关键功能）
2. 为每个概念提供：英文标准名 + 中文翻译（如有）+ 同义词/缩写/变体
3. 标注概念的重要性（根据它在标题中的层级、出现次数、在站内生态系统中的角色）

输出格式（JSON，每个文件一个概念块）：

{
  "concepts": [
    {
      "name": "authentication",
      "aliases": ["auth", "login", "认证"],
      "files": ["references/03-api/authentication.md"],
      "importance": 0.9,
      "reason": "API 鉴权是使用该产品的核心前置步骤，出现在多处文档中"
    },
    {
      "name": "rate-limiting",
      "aliases": ["速率限制", "限流", "throttle"],
      "files": ["references/03-api/rate-limiting.md"],
      "importance": 0.6,
      "reason": "API 使用限制，对高级用户很重要但非所有用户关注"
    }
  ]
}

HARD RULES（不可违反）：
1. 每个文件至少提取 3 个概念（除非文件 < 200 字）
2. 概念必须是该网站特有的领域术语，而不是通用词（如"网站"、"文档"、"版本"）
3. 同义词必须包含中英文（如有中文版本）
4. 重要度评分说明理由
5. 不同文件中的同一概念必须合并为同一个条目
```

### 批量调用适配

```python
def extract_concepts(file_contents):
    """
    file_contents: list of (filepath, markdown_text)
    returns: combined concept JSON
    """
    # 分批处理（每批 5 个文件，避免超上下文窗口）
    batch_size = 5
    all_concepts = {}
    
    for i in range(0, len(file_contents), batch_size):
        batch = file_contents[i:i+batch_size]
        prompt = build_concept_prompt(batch)
        response = llm_call(prompt)
        response_json = json.loads(extract_json(response))
        
        # 合并：同一概念跨批次时合并 files 列表
        for concept in response_json['concepts']:
            name = concept['name']
            if name in all_concepts:
                all_concepts[name]['files'] = list(set(
                    all_concepts[name]['files'] + concept['files']
                ))
                all_concepts[name]['importance'] = max(
                    all_concepts[name]['importance'],
                    concept['importance']
                )
            else:
                all_concepts[name] = concept
    
    return all_concepts
```

---

## 同义词扩展规则

### 规则 1：英文 → 中文

```
authentication → 认证, 鉴权, 身份验证
configuration → 配置, 设置
installation → 安装, 部署
troubleshooting → 故障排除, 常见问题
api → 接口, api接口
```

- 对于中文站，必须生成中文同义词
- 对于英文站，必须生成英文同义词
- 对于中英混合站，两种都生成

### 规则 2：缩写 → 全称

```
API → Application Programming Interface
CLI → Command Line Interface
SDK → Software Development Kit
UI → User Interface
UX → User Experience
DB → Database
SSR → Server-Side Rendering
SPA → Single Page Application
CMS → Content Management System
SEO → Search Engine Optimization
```

- 缩写和全称必须互为同义词
- 特定于该领域的缩写优先（如该站的特定缩写）

### 规则 3：动词变体

```
install → installation, installing, installed, 安装
configure → configuration, configuring, configured, 配置
deploy → deployment, deploying, deployed, 部署
```

- 动词的现在分词、过去式、名词形式都加入同义词表
- 英语动词的 -ion/-ment 名词化形式必须包含

### 规则 4：大小写与格式变体

```
API -> api, Api
setup -> set-up, set_up
login -> log-in, log_in
```

- 所有驼峰、连字符、下划线、空格变体
- 首字母大写/小写变体自动由查询匹配逻辑处理，不必全部手写

### 规则 5：领域特有变体（手动补充）

针对该站点的特有术语（例如产品的专有名称、缩写、代号），需要人工或 LLM 补充：

```
示例（Scrapling 文档）：
StealthyFetcher → stealthy_fetcher, stealthy fetcher, 隐形抓取器
CrawlSpider → crawl_spider, 爬虫蜘蛛
```

---

## 关键词表 Markdown 格式规范

### 在 index.md 中的输出

关键词表放在倒排索引 JSON 之后，以 Markdown 表格形式呈现：

```markdown
## 关键词表

| 关键词 | 类型 | 对应概念 | 参考文件 |
|--------|------|---------|---------|
| 安装 | 标题词 | installation | references/02-getting-started/installation.md |
| 快速开始 | 标题词 | installation | references/02-getting-started/installation.md |
| 认证 | 标题词 | authentication | references/03-api/authentication.md |
| oauth | 概念词 | authentication | references/03-api/authentication.md |
| API Key | 概念词 | authentication | references/03-api/authentication.md |
| JWT | 缩写词 | authentication | references/03-api/authentication.md |
| 故障排除 | 标题词 | troubleshooting | references/04-support/troubleshooting.md |
| pricing | 标题词 | pricing | references/06-misc/pricing.md |
| 价格表 | 同义词 | pricing | references/06-misc/pricing.md |
```

### 关键词类型

| 类型 | 来源 | 目的 |
|------|------|------|
| 标题词 | h1/h2/h3 标题 | 零推理直接匹配 |
| 概念词 | 概念提取 | LLM 理解的语义概念 |
| 同义词 | 同义词扩展 | 覆盖用户的不同问法 |
| 缩写词 | 缩写→全称映射 | 覆盖缩写查询 |

### 门禁检查

```python
def check_index_gate(index):
    """
    索引门禁检查（返回 PASS/FAIL + 原因）
    """
    errors = []
    
    # 1. 100% reference 文件覆盖
    ref_files = find_all_ref_files()
    indexed_files = set()
    for concept in index['index'].values():
        indexed_files.update(concept['files'])
    missing = set(ref_files) - indexed_files
    if missing:
        errors.append(f"未索引文件: {missing}")
    
    # 2. 每个概念至少 1 个同义词
    for concept_name, concept_data in index['index'].items():
        if concept_name not in index['synonyms']:
            errors.append(f"概念 '{concept_name}' 无同义词")
    
    # 3. 所有 h1/h2 标题在关键词表中
    all_headings = extract_all_h1_h2()
    keywords_in_table = extract_keywords_from_table(index)
    missing_headings = [h for h in all_headings if h not in keywords_in_table]
    if missing_headings:
        errors.append(f"关键词表缺少标题: {missing_headings}")
    
    return len(errors) == 0, errors
```

---

## 索引更新协议

### 场景：增量更新（网站部分页面变更）

```
旧索引（v1.0） + 变更页面列表 → 新索引（v1.1）
```

### 更新步骤

```python
def update_index(old_index, changed_files, all_current_files):
    """
    old_index: 现有的 index JSON
    changed_files: 发生变化的文件路径列表
    all_current_files: 当前所有 reference 文件列表（用于删除检测）
    """
    
    # 步骤 1: 对变更文件重新提取概念
    new_concepts = extract_concepts_from_files(changed_files)
    
    # 步骤 2: 合并概念
    updated_index = deepcopy(old_index['index'])
    for concept_name, concept_data in new_concepts.items():
        if concept_name in updated_index:
            # 更新现有概念
            updated_index[concept_name]['files'] = list(set(
                updated_index[concept_name]['files'] + concept_data['files']
            ))
            updated_index[concept_name]['importance'] = concept_data['importance']
        else:
            # 新增概念
            updated_index[concept_name] = concept_data
    
    # 步骤 3: 移除已删除文件的概念引用
    removed_files = find_deleted_files(old_index, all_current_files)
    for concept_name in list(updated_index.keys()):
        updated_index[concept_name]['files'] = [
            f for f in updated_index[concept_name]['files']
            if f not in removed_files
        ]
        if not updated_index[concept_name]['files']:
            del updated_index[concept_name]  # 概念不再有任何引用，删除
    
    # 步骤 4: 重新生成同义词表（增量更新同义词）
    new_synonyms = extract_synonyms(new_concepts)
    updated_synonyms = {**old_index['synonyms'], **new_synonyms}
    
    return {
        "schema_version": old_index['schema_version'],
        "generated_at": datetime.utcnow().isoformat() + "Z",
        "source_site": old_index['source_site'],
        "total_files": len(all_current_files),
        "total_concepts": len(updated_index),
        "total_keywords": count_keywords(updated_synonyms),
        "index": updated_index,
        "synonyms": updated_synonyms
    }
```

### 合并冲突处理

| 场景 | 策略 |
|------|------|
| 新旧概念名相同但内容不同 | 新版本覆盖旧版本 |
| 旧概念引用的文件被删除 | 自动移除文件引用；该概念若无剩余文件引用则删除 |
| 新概念出现在已删除的文件中 | 跳过（文件已不存在） |
| 同义词冲突 | 合并并集（同一概念的同义词取并集，不去重） |

### 更新后验证

```python
# 增量更新后必须检查：
# 1. 删除文件的概念引用已移除（无死链）
# 2. 新文件的概念已添加
# 3. 总概念数变化在合理范围内（∆ < 20%）
# 4. 同义词未因更新而减少
```
