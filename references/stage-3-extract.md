# 阶段③ 提取 — 格式规范与边界处理

## 正文提取质量判定标准

### 什么算"正文"

符合以下任一条件的内容属于正文，必须保留：

1. **文章/文档主体**：h1-h6 标题 + 段落文本 + 列表 + 表格 + 引用块
2. **代码内容**：`<pre><code>` 内的代码块（含行内 `<code>`）
3. **结构化数据**：定义列表（`<dl>`）、表格（`<table>`）、表单标签（`<label>`）
4. **媒体描述**：`<img alt="...">` 属性、`<figure><figcaption>` 说明
5. **元数据**：`<title>`、`<meta name="description">`、`<meta name="keywords">`
6. **导航标注**：面包屑（`<nav aria-label="breadcrumb">`）中的当前位置

### 什么算"噪音"（必须丢弃）

符合以下任一条件的内容属于噪音，必须丢弃：

1. **导航/菜单**：主导航、次导航、分页链接、面包屑（非当前位置）
2. **广告/推广**：`<aside>`、`[class*="ad-"]`、`[class*="banner"]`、`[class*="promotion"]`
3. **页眉/页脚样板**：版权声明、隐私政策链接、社交分享按钮（非页面独有）
4. **Cookie 横幅**：任何 cookie/隐私同意弹出框
5. **评论区**：用户评论（除非标注为"官方回答"）
6. **动态装饰**：无实质内容的轮播箭头、Loading 动画、背景装饰
7. **重复/样板文字**：每页相同的介绍性文字

### 判定阈值

| 指标 | 合格 | 警告 | 不合格 |
|------|------|------|--------|
| 正文占比（正文/全文） | > 70% | 40%-70% | < 40% |
| 每页有效正文字数 | > 500 字 | 100-500 字 | < 100 字 |
| h1-h3 标题保留率 | 100% | 80%-99% | < 80% |
| 代码块保留率 | 100% | — | 任何丢失 |

---

## 元数据 JSONL 字段完整定义

### `metadata.jsonl` 每页一行

```json5
{
  "url": "https://example.com/docs/guide",        // 源 URL（必需）
  "file": "extracted/pages/docs/guide.md",         // 输出 MD 相对路径（必需）
  "title": "安装指南",                              // 页面 <title>（必需）
  "description": "如何安装和配置软件",               // <meta description>（可选）
  "date": "2025-03-15",                            // 发布日期（可选，未发现则为 null）
  "modified": "2025-06-01",                        // 最后修改日期（可选）
  "author": "张三",                                 // 作者（可选）
  "category": "入门教程",                           // 分类/标签（可选）
  "word_count": 2340,                              // 提取后正文字数（必需）
  "code_blocks": 3,                                // 代码块数量（必需）
  "images": 2,                                     // 图片数量（必需）
  "status": "SUCCESS",                             // 状态：SUCCESS/EXTRACTION_FAILED/SKIPPED
  "language": "zh-CN",                             // 页面语言（可选，从 lang 属性检测）
  "headings": ["h1:安装指南", "h2:前置条件", "h2:步骤"],  // 所有标题（必需）
  "tokens_estimate": 3000                          // 估计 token 数（可选）
}
```

### `images.jsonl` 每张图片一行

```json5
{
  "url": "https://example.com/img/guide.png",      // 图片源 URL（必需）
  "page": "https://example.com/docs/guide",        // 所在页面 URL（必需）
  "alt": "安装流程图",                              // alt 文本（可选）
  "title": "安装流程",                              // title 属性（可选）
  "caption": "图1：安装步骤概览",                   // figcaption（可选）
  "description": "四步安装流程图，从左到右：下载→配置→编译→启动",  // AI 生成描述（可选，见"图片描述生成规则"）
  "width": 800,                                    // 宽（可选）
  "height": 600,                                   // 高（可选）
  "type": "inline",                                // inline 内联 / figure 图文 / background 背景
  "status": "SUCCESS"                              // SUCCESS/DESCRIPTION_FAILED/UNREACHABLE
}
```

---

## 图片描述生成规则

### 优先级（按顺序）

1. **`alt` 文本**（最高优先级） → 直接使用，不生成 AI 描述
   ```python
   if img.get('alt') and len(img['alt']) > 5:
       description = img['alt']
   ```

2. **`alt` 为空但页面有 `figcaption`** → 使用 `figcaption` 文本
   ```python
   elif figcaption_text and len(figcaption_text) > 3:
       description = figcaption_text
   ```

3. **`alt` 和 `figcaption` 都为空** → 提取图片周围的上下文段落（同一 `<figure>` 或相邻段落中的文本）

4. **以上全部为空** → 调用 AI 视觉模型描述
   ```python
   # 调用 Claude API 或本地 VLM 生成描述
   response = claude_vision_model(image_url)
   description = response.get('description', '[图片描述生成失败]')
   ```

5. **图片不可达（404/403）** → 标注为 `UNREACHABLE`，不生成描述

### 特殊处理

- **装饰性图片**（`alt=""` 且角色为 `presentation`）：直接丢弃，不写入 images.jsonl
- **图标/Logo**（`width < 48px`）：标注 `type: "icon"`，仅记录 URL
- **截图**（通过文件名含 "screenshot"/"截屏" 识别）：描述侧重 UI 布局和关键元素

---

## 代码块语言检测优先级

### 检测流程

```python
def detect_language(pre_element):
    # 优先级 1: class 属性（高精度）
    lang = pre_element.get('class', '')
    if 'language-' in lang or 'lang-' in lang:
        return extract_from_class(lang)
    if 'brush:' in lang:
        return extract_from_brush(lang)  # SyntaxHighlighter
    if 'highlight' in lang:
        return extract_from_hljs(lang)   # highlight.js

    # 优先级 2: data-* 属性
    lang = pre_element.get('data-lang', '')
    if lang:
        return lang
    lang = pre_element.get('data-language', '')
    if lang:
        return lang

    # 优先级 3: 相邻的 <code> 标签 class
    code = pre_element.find('code')
    if code and code.get('class'):
        return extract_from_class(code['class'])

    # 优先级 4: 启发式检测（代码内容特征）
    code_text = pre_element.get_text()
    hints = {
        'python': [r'import\s+\w+', r'def\s+\w+\s*\(', r'class\s+\w+:', r'print\s*\('],
        'javascript': [r'const\s+\w+\s*=', r'let\s+\w+\s*=', r'function\s+\w*\s*\(', r'=>\s*{'],
        'bash': [r'#!/bin/', r'apt-get', r'npm\s+', r'pip\s+', r'git\s+'],
        'html': [r'<!DOCTYPE', r'<html', r'<div\s', r'<span\s'],
        'css': [r'{\s*\n\s*[a-z-]+:', r'@media', r'@import'],
        'json': [r'^\s*{[\s\S]*}\s*$', r'"\w+"\s*:\s*'],
        'yaml': [r'^\w+:\s', r'^\s+-\s'],
        'typescript': [r':\s*(string|number|boolean|void|any)\s*=', r'interface\s+\w+'],
        'sql': [r'SELECT\s+.*\s+FROM', r'CREATE\s+TABLE', r'INSERT\s+INTO'],
        'java': [r'public\s+(class|static|void)', r'System\.out\.', r'import\s+java\.'],
    }
    for lang_name, patterns in hints.items():
        if any(re.search(p, code_text, re.MULTILINE) for p in patterns):
            return lang_name

    # 优先级 5: 无匹配 → unknown
    return 'unknown'
```

### 语言标注规则

| 检测方式 | 标注格式 | 置信度 |
|---------|---------|--------|
| class 属性 | ` ```python ` | 高 |
| data-* 属性 | ` ```javascript ` | 高 |
| 相邻 code 标签 | ` ```css ` | 中 |
| 启发式检测 | ` ```python? ` 加问号 | 低 |
| 无匹配 | ` ```unknown ` | — |

**门禁目标**：代码块语言标注率 > 90%（含 unknown 的不算标注成功）

---

## 内链重写规则

### 目标

将页面间的相对链接重写为 extracted/ 内对应 MD 文件的相对路径，确保最终 references/ 中链接可相互跳转。

### 方案 A（默认）：同域 → 相对路径

```python
def rewrite_links(html_content, source_url, all_urls):
    """
    all_urls: 已提取的所有页面 URL → 提取后 MD 路径的映射
    """
    # 1. 解析所有 <a href="..."> 链接
    # 2. 对每个链接：
    #    a. 解析为绝对 URL（基于 source_url）
    #    b. 如果域名相同 → 查询 all_urls 映射，替换为相对 MD 路径
    #    c. 如果域名不同 → 保留原 URL（外部链接）
    #    d. 如果 #fragment → 保留为锚点
    # 3. 如果目标页面不存在于 all_urls（死链）→ 保留原 URL 并标注 [MISSING]
```

### 方案 B：全部转绝对 URL

```python
def rewrite_links_absolute(html_content, source_url):
    """
    将所有相对链接（含同域）解析为绝对 URL。
    适用于：不关心站内跳转，仅保留可追溯的源 URL。
    """
    # 1. 解析 <a href=""> → 基于 source_url 解析为绝对 URL
    # 2. 输出：[link text](https://example.com/target)
```

### 方案 C：锚点降级

```python
def rewrite_links_anchor(html_content, source_url, heading_map):
    """
    仅保留同页锚点 + 同域指向的 h1-h3 锚点。
    其他链接 → 降级为纯文本（去掉 <a> 标签，保留文字）。
    适用于：内容高度碎片化的站点。
    """
    # 1. 同页 #id → 转为 # 锚点
    # 2. 指向同域其他页面特定标题 → 转为 file.md#标题
    # 3. 其他 → 去掉 <a>，保留 inner text
```

### 方案 D：全部保留原文链接

```python
def rewrite_links_preserve(html_content):
    """
    不重写链接，保留原 HTML 中的 href 值不变。
    适用于：仅在最终输出中保留源站引用，不做站内导航。
    """
    # 不做任何修改
```

### 重写模式选择指南

| 场景 | 推荐方案 | 原因 |
|------|---------|------|
| 文档站（内容间高度互联） | A | 保持 reference 文件可导航 |
| 博客/新闻（独立文章为主） | B 或 D | 站内跳转需求低 |
| 内容碎片化/FAQ | C | 避免过多死链 |
| 后期需人工审阅 | B | 保留源 URL 便于交叉检查 |
| 仅供 LLM 消费（不人工读） | D | 无需链接重写，节省处理时间 |
