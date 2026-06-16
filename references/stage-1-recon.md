# 阶段① 勘测 — 站点类型判定与风险评估

## 9 项勘测详细执行方法

### 1. 站点类型判定

```
方法：
1. curl 首页 HTML，提取 <meta name="generator"> 或 <html> class/data 属性
2. 检查 URL 结构：/docs/ /blog/ /wiki/ 等路径前缀
3. 检查 <script> 标签数量与类型（SPA 框架特征）
4. 检查 /api/ 端点暴露情况
5. 浏览器渲染对比（curl 裸 HTML vs 浏览器 DOM）

常见信号：
- Mintlify: <script src="/_next/static/chunks/"> + <meta name="generator" content="Mintlify">
- GitBook: <script src="//gitbook.io/static/">
- Docusaurus: <meta name="generator" content="Docusaurus">
- VitePress: <meta name="generator" content="VitePress">
- WordPress: <meta name="generator" content="WordPress"> + /wp-content/
- SPA (React/Vue): #root 容器 + 极少初始 HTML 内容
```

### 2. robots.txt 检查

```bash
curl -sI https://example.com/robots.txt | head -5
# 200 → 有 robots，读取并遵守
# 404 → 无 robots，视作无限制
# 403/5xx → robots 可能隐藏或反向代理拦截

# 读取全内容
curl -s https://example.com/robots.txt

# 重点检查：
# - Disallow: / → 禁止全站爬取（⚠️ 红旗）
# - Allow/Disallow 优先级
# - Sitemap: 声明（辅助页数估算）
# - Crawl-delay: 建议延迟
```

### 3. sitemap 探测

```bash
# 常见位置（按优先级）
curl -sI https://example.com/sitemap.xml
curl -sI https://example.com/sitemap_index.xml
curl -sI https://example.com/sitemap-index.xml
curl -sI https://example.com/sitemap/

# 从 robots.txt 提取 Sitemap 声明
curl -s https://example.com/robots.txt | grep -i '^Sitemap:'

# 对 WordPress 类 CMS
curl -sI https://example.com/wp-sitemap.xml

# sitemap 质量判定：
# - 含动态参数 → 可能由 CMS 自动生成，质量差（例如 ?page=1 类 URL）
# - 仅含首页 → 不完整
# - 按板块分多个 sitemap → 质量好
# - 空 sitemap（只有 1 条记录）→ 不可信
```

### 4. JS 依赖评估

```bash
# 第一步：curl 裸 HTML，提取 <script> 标签
curl -s https://example.com | grep -oP '<script[^>]+src="([^"]+)"' | head -20

# 第二步：评估框架特征
# React: <div id="root"> + react.*.js
# Vue: <div id="app"> + vue.*.js
# 无框架: 服务器端渲染，内容直接在 HTML 中
# Next.js/Nuxt: _next/static/ 或 _nuxt/ 路径

# 第三步：判断内容是否依赖 JS 渲染
# 先 curl 查看 <body> 内容量
curl -s https://example.com | wc -c
# 与浏览器渲染后的 DOM 大小对比
```

JS 依赖三级标准见下文"站点类型判定矩阵"。

### 5. 反爬墙检测

```bash
# 第一步：裸 HTTP GET 检查状态码
curl -sI https://example.com/ | grep -i '^HTTP\|^cf-\|^server'
# 200 → 正常
# 403 → 被拦截
# 503 → 服务不可用（可能是反爬）
# 301/302 → 可能跳转到验证页

# 第二步：检查 Cloudflare 特征
curl -s https://example.com/ | grep -i 'cloudflare\|cf-browser-verification\|cf_chl_opt'
# 有 → Cloudflare 保护

# 第三步：检查验证码/登录墙
# 在 curl 响应中搜索关键词
curl -s https://example.com/ | grep -iE 'captcha|verify|hcaptcha|recaptcha|challenge'
# 有 → 需要验证码

# 第四步：用 Scrapling StealthyFetcher 做二次确认
python3 -c "
import asyncio
from scrapling.fetchers import StealthyFetcher
async def check():
    f = StealthyFetcher(solve_cloudflare=True)
    r = await f.get('https://example.com')
    print(f'Status: {r.status}')
    print(f'CF solved: {r.status == 200}')
asyncio.run(check())
"
```

### 6. 规模估算

三种估算方法（见下文"规模估算的 3 种方法"）。

### 7. 内容质量抽样

```bash
# 随机选择 5 页（从 sitemap 或导航链接中随机抽取）
# 对每页计算：
PAGE_URL="https://example.com/random-page"
PAGE_HTML=$(curl -s "$PAGE_URL")
TOTAL_CHARS=$(echo "$PAGE_HTML" | wc -c)

# 正文提取后统计有效字数
python3 -c "
import requests
from readability import Document
import re

html = requests.get('$PAGE_URL').text
doc = Document(html)
summary = doc.summary()
text = re.sub(r'<[^>]+>', '', summary)
text = re.sub(r'\s+', ' ', text).strip()
print(f'正文字数: {len(text)}')
"
```

### 8. 多语言检测

```bash
# 检查 URL 路径前缀
curl -s https://example.com/en/
curl -sI https://example.com/zh/ | head -3
curl -sI https://example.com/es/ | head -3

# 检查 <html lang=""> 属性
curl -s https://example.com/ | grep -oP '<html[^>]+lang="([^"]+)"'

# 检查 hreflang 标签
curl -s https://example.com/ | grep -oP '<link[^>]+hreflang="([^"]+)"'
```

### 9. 媒体资产估算

```bash
# 抽样 5 页，统计图片和视频引用密度
curl -s https://example.com/sample-page | grep -c '<img'
curl -s https://example.com/sample-page | grep -c '<video\|<iframe.*youtube\|<iframe.*vimeo'

# 估算总量：平均每页图片数 × 总页数
```

---

## 站点类型判定矩阵

| 信号 | 判定类型 | 置信度 | 误判风险 |
|------|---------|--------|---------|
| `<meta generator="Mintlify">` | 文档站 | 高 | 极少误判 |
| `<meta generator="GitBook">` | 文档站 | 高 | 极少误判 |
| `<meta generator="Docusaurus/VitePress">` | 文档站 | 高 | 极少误判 |
| `<div id="root">` + runtime JS | SPA (React) | 中 | 可能是 SSR 混合站 |
| `<div id="app">` + runtime JS | SPA (Vue) | 中 | 可能是 SSR 混合站 |
| `#__next` + `/_next/static/` | SPA (Next.js) | 高 | SSR 预渲染页内容可见 |
| WordPress 特征 | 博客/官网 | 高 | 分类/标签路径会生大量低质页 |
| 产品列表面+购物车 | 电商 | 高 | 需区分 B2B 还是 B2C |
| 无 meta generator + 传统 HTML | 纯静态 | 中 | 可能只是伪装过的 SPA |
| 登录页 + 无公开内容 | 登录墙 | 高 | 须确认是否为付费墙 |

**误判风险对应策略：**
- 高置信度 → 直接按判定类型走相应抓取方案
- 中置信度 → 走两种方案的回退路径（先试 A，失败切 C）
- SPA 混合站 → 优先用含 Playwright 的方案 C 或 D

---

## JS 依赖评估三级标准

### Level 1: None（无 JS 依赖）

**所有判据必须同时满足：**
1. curl 获取的 HTML <body> 内含完整内容（≥ 5KB 文本）
2. 页面在禁用 JS 时可正常导航
3. 关键内容（文档正文/产品描述/数据）直接在 HTML 中
4. `<script>` 标签仅用于分析/广告（Google Analytics 等）
5. 浏览器渲染后 DOM 与 curl HTML 差异 < 10%

**适用方案：** A (wget)

### Level 2: Medium（中度 JS 依赖）

**满足任一判据即进入此级：**
1. 核心内容通过 JS 动态注入（curl 得到的 <body> 几乎为空）
2. 导航/菜单依赖 JS 展开
3. 搜索功能依赖 JS
4. 分页/无限滚动依赖 JS
5. 浏览器渲染后 DOM 与 curl HTML 差异 10%~60%

**适用方案：** C (mdream 含 Playwright) 或 D (Scrapling StealthyFetcher)

### Level 3: Heavy（重度 JS 依赖）

**满足任一判据即进入此级：**
1. 整站为 SPA（React/Vue/Angular），路由全在客户端
2. 内容通过 API 异步加载（curl HTML 仅含框架壳）
3. 需要登录态/认证 token 才能获取内容
4. 页面内容基于用户交互动态生成
5. 浏览器渲染后 DOM 与 curl HTML 差异 > 60%

**适用方案：** E (OpenCLI browser)

---

## 反爬墙检测 4 级分类

| 级别 | 名称 | 信号 | 影响 | 应对 |
|------|------|------|------|------|
| 0 | 无 | curl 可直接获取内容，无异常 | 无 | 正常抓取 |
| 1 | Cloudflare | `cf-*` 响应头、`__cfduid` cookie、JS challenge 页面 | 需 JS 环境 | 方案 D (Scrapling StealthyFetcher + `solve_cloudflare=True`) |
| 2 | 验证码 | `captcha`/`recaptcha`/`hcaptcha` 出现在响应中 | 须人工参与 | 方案 E (OpenCLI 已登录浏览器) + 人工验证一次 |
| 3 | 登录墙 | 返回登录页 HTML、302 跳转到 `/login` | 须认证 | 方案 E (复用已登录 Chrome) |

**注意：** 级别可叠加。网站可能同时有 Cloudflare（级别1）和登录墙（级别3），此时直接走方案 E。

---

## 规模估算的 3 种方法

### 方法 A：sitemap 统计（最准确）

```bash
# 获取 sitemap 后统计 URL 总数
# 1. 若 sitemap 包含所有页面
curl -s https://example.com/sitemap.xml | grep -oP '<loc>[^<]+</loc>' | wc -l

# 2. 若 sitemap 为索引（指向多个子 sitemap）
curl -s https://example.com/sitemap_index.xml | grep -oP '<loc>[^<]+</loc>' | while read url; do
    curl -s "$url" | grep -oP '<loc>[^<]+</loc>'
done | wc -l

# 3. 若 sitemap 含动态参数，去重后统计
curl -s https://example.com/sitemap.xml | grep -oP '<loc>[^<]+</loc>' | sort -u | wc -l
```

**准确性：** 高（±10%），前提是 sitemap 不包含动态参数 URL
**适用：** 有完整 sitemap 的网站

### 方法 B：导航推算（无 sitemap 时）

```bash
# 1. 抓首页，提取主导航链接
curl -s https://example.com/ | grep -oP 'href="(/([^"]+))"' | sort -u

# 2. 对每个一级板块，抽样该板块页数
# 例如 /docs/ 展开后有多少子页
curl -s https://example.com/docs/ | grep -oP 'href="(/docs/[^"]+)"' | sort -u

# 3. 按板块类型外推：
#   文档站：一级 × 平均子页数（通常 10-50）
#   博客：按年份归档 + 每个月文章数
#   官网：一级页面数 × 1.5（几乎扁平）
#   论坛：需特殊处理（帖子分页）
```

**准确性：** 中（±50%）
**适用：** 无 sitemap 但有清晰导航的网站

### 方法 C：抽样外推（无 sitemap 且导航不清晰）

```bash
# 1. 从首页抽样 10 个链接，计算平均每个链接对应的子页数
# 2. 用爬虫做浅层 BFS（depth ≤ 2）收集样本
# 3. 外推公式：
#    estimated_pages = found_pages × (found_depth_avg / target_depth) × correction_factor
#    correction_factor = 0.5（保守）~ 2.0（激进）
```

**准确性：** 低（±200%）
**适用：** 无 sitemap、导航复杂或不清晰的网站

---

## 勘测报告模板

```markdown
# 勘测报告：<站点名>

> 日期：YYYY-MM-DD | 勘测人：<agent>

## 基本信息
| 项目 | 值 |
|------|-----|
| URL | https://example.com |
| 站点类型 | <文档站/博客/SPA/论坛/Wiki/官网/电商> |
| 置信度 | <高/中/低> |
| 最后修改 | <从 Last-Modified 或页面日期推断> |

## 9 项勘测结果

### 1. 站点类型
- 判定：<类型>
- 依据：<meta generator / URL 结构 / HTML 结构>

### 2. robots.txt
- 状态：<200/404/403>
- 关键限制：<Disallow 内容>
- Sitemap 声明：<有/无>

### 3. sitemap
- 状态：<有/无>
- URL 总数：<N>
- 质量：<好/中/差（含大量动态URL）>

### 4. JS 依赖
- 级别：<None/Medium/Heavy>
- 框架：<React/Vue/无>
- 判据：<简要说明>

### 5. 反爬墙
- 级别：<0/1/2/3>
- 详情：<Cloudflare/验证码/登录墙/无>

### 6. 规模估算
- 方法：<sitemap/导航推算/抽样外推>
- 估算页数：<N>
- 可信度：<高/中/低>

### 7. 内容质量
- 正文占比：<平均 X%>
- 信息密度：<高/中/低>
- 抽样页数：5

### 8. 多语言
- 语言：<单语言/多语言（en/zh/es...）>

### 9. 媒体资产
- 图片密度：<平均 X 张/页>
- 视频密度：<平均 X 个/页>

## 风险评估
| 风险 | 概率 | 影响 | 应对 |
|------|------|------|------|
| <风险1> | 高/中/低 | 高/中/低 | <应对策略> |

## 抓取策略
- **主方案**：<方案 A/B/C/D/E>
- **模式**：<极速/标准/严审/增量>
- **回退方案**：<方案>
- **预计用时**：<X min/h>
```
