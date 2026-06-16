---
name: html-to-skill
description: |
  把任意网站的完整内容（文字、图片、视频元数据）打包成一个 Claude Code Skill。
  当用户说「把这个网站做成 skill」「打包这个网站」「网站内容沉淀成知识库」
  「把文档站封装成 skill」「mirror this site as a skill」时使用。
  覆盖：7阶段流水线（勘测→镜像→提取→压缩→索引→打包→验证），
  4种执行模式（极速/标准/严审/增量），5种抓取方案（wget/docsdl/mdream/Scrapling/OpenCLI），
  内嵌 591 五省九部一院角色协议 + 丰田5S + ISO 9001 门禁。
license: MIT
metadata:
  version: v1.0
  author: 原点知识库 / HTML-to-Skill 流水线
  requires: [scrapling, opencli, wget]
  optional: [mdream, docsite-to-md, docsdl]
---

# HTML to Skill — 网站全量内容打包为 AI Agent 技能

> **第一性原理**：网站 = 一张有向图 G(V,E)。全量打包 ≡ 遍历图 + 每节点 DOM→结构化知识。
> 输出 = 一个带 SKILL.md + llms.txt + references/ + scripts/ 的、Agent 可调用的知识技能包。

---

## 何时使用 / 不适用

**使用**：把任意网站（文档站/博客/官网/Wiki/产品站）内容沉淀为可复用的 Claude Code Skill。

**不适用**：
- 只是"读一篇文章"或"查一个页面" → 用 WebFetch / kimi-webbridge / Scrapling，不必建 skill
- 网站 < 10 页且信息密度低 → 价值不足以封装
- 纯视频/纯图片站无文本 → LLM 无法消费
- 付费墙 / 登录墙后无法合法访问的内容

---

## 七阶段流水线总览

```
任意 URL → ①勘测 → ②镜像 → ③提取 → ④压缩 → ⑤索引 → ⑥打包 → ⑦验证
 (输入)    Recon   Mirror  Extract  Compress  Index   Package  Verify

每阶段：SOP + 门禁(PASS/FAIL+不通过动作+上限) + 失败模式 + 防错清单
```

### 四模式

| 模式 | 触发词 | 差异 |
|------|-------|------|
| 极速 | `极速` | 跳过谏省+验省，合并④⑤，适用<100页静态站 |
| 标准 | 默认 | 完整七阶段 |
| 严审 | `严审` | 谏省强制驳回≥1次 + 验省独立审查 |
| 增量 | `增量` | 只抓变更页，合并更新 |

---

## 阶段① 勘测 — 知己知彼

**目标**：判定站点类型、规模、反爬、JS依赖，选抓取方案。

```
9项勘测清单（缺一不可）：
□ 1. 站点类型 (文档站/博客/SPA/论坛/Wiki/官网)
□ 2. robots.txt 检查 (curl -s https://example.com/robots.txt)
□ 3. sitemap 探测 (curl -s https://example.com/sitemap.xml)
□ 4. JS 依赖评估 (curl 裸HTML vs 浏览器渲染 DOM 对比)
□ 5. 反爬墙检测 (curl -I 看403/503; Scrapling 测 Cloudflare)
□ 6. 规模估算 (从sitemap或导航推算总页数)
□ 7. 内容质量抽样 (随机5页，正文占比+信息密度)
□ 8. 多语言检测 (/en/ /zh/ 等前缀)
□ 9. 媒体资产估算 (图片/视频密度)
```

**产出**：`recon.md`（含抓取策略推荐 + 风险评估）

**门禁**：9项全部有答案→通过；策略推荐明确(主方案+回退)→通过；严审模式下谏省 ≥1 有效反对被采纳。

---

## 阶段② 镜像 — 完整抓取

**目标**：获取全部页面 HTML + 资产清单。

### 抓取方案决策树

```
勘测结果 → 选方案：
├── 纯静态 · 无JS · 无反爬 → A: wget --mirror（最快）
├── 文档站(Mintlify/GitBook/Docusaurus/VitePress) → B: docsdl / docsite-to-md
├── 通用 · 可能有JS · 轻反爬 → C: mdream crawl（全站+llms.txt）
├── 中度反爬 · Cloudflare → D: Scrapling Spider (StealthyFetcher)
└── 登录墙 · SPA · 重反爬 → E: OpenCLI browser (复用已登录Chrome)
```

**页面发现**：三级全覆盖——sitemap.xml(声明) → BFS爬取(链接) → 事后对比查漏
**资产**：图片下载到 raw/assets/img/；视频/PDF 记录 URL；CSS/JS 不下载

**产出**：`raw/`（按URL路径组织） + `page_manifest.jsonl`

**门禁**：抓取率≥90% sitemap；robots.txt未违规；死链清单已记录

详细参数见 `references/stage-2-mirror.md`。

---

## 阶段③ 提取 — HTML→结构化MD

**目标**：每页HTML → 一条标准化内容记录。

```
HTML 页面
 ├─ 1. 正文提取 (Readability算法，去导航/广告/页脚)
 ├─ 2. HTML→GFM Markdown (Scrapling Parser / Turndown)
 ├─ 3. 元数据 (title/desc/date/author/category)
 ├─ 4. 图片描述 (有alt→用alt；无→AI视觉模型描述)
 ├─ 5. 代码块保留 (标注语言)
 └─ 6. 内链重写 (相对→绝对，指向extracted/内对应MD)
```

**并行**：<100页顺序 / 100-1000页 Scrapling并发(4-8) / >1000页分批(每批500)

**产出**：`extracted/pages/`(每页MD) + `extracted/metadata.jsonl` + `extracted/images.jsonl`

**门禁**：正文提取率>70%；h1-h3全保留；代码块语言标注率>90%；无空白页

详细格式见 `references/stage-3-extract.md`。

---

## 阶段④ 压缩 — 语义蒸馏

**目标**：百万字 → LLM上下文可用的层次化知识包。**不是截断，是蒸馏。**

```
四层输出模型：
L1 llms.txt      (~2k tokens)  站点摘要 + 目录树
L2 llms-full.txt (~50k tokens) 全站合并去重去噪
L3 references/   (~200k tokens) 按板块拆分的详细文件
L4 assets/       (无限制)       图片描述 + 视频摘要
```

**内容感知蒸馏策略**：

| 内容类型 | 保留 | 丢弃 |
|---------|------|------|
| 概念/定义 | 完整定义 + 出处链接 | — |
| API 文档 | 签名 + 参数表 + 示例 | 冗长描述 |
| 教程/指南 | 步骤 + 关键代码 | 铺垫 |
| 博客 | 核心论点 + 数据 | 故事 |
| 产品页 | 规格 + 价格 | 营销话术 |
| 导航/样板 | — | 全部丢弃 |

**产出**：`compressed/`（llms.txt + llms-full.txt + references/ + assets/）

**门禁**：压缩比 5:1~20:1；代码块全保留；L2 <50k tokens；无空白 reference 文件

蒸馏 Prompt 模板见 `references/stage-4-compress.md`。

---

## 阶段⑤ 索引 — 可查可达

**目标**：三层索引，让 Agent 根据自然语言问题快速定位文件。

```
Layer 1 标题索引 — 零推理，h1-h3 直接匹配 → 文件路径
Layer 2 概念索引 — LLM 提取核心概念 + 同义词表 → 文件路径
Layer 3 全文搜索 — 关键词 grep 兜底
```

**产出**：`compressed/references/index.md` (倒排索引 + 关键词表)

**门禁**：倒排索引覆盖100% reference文件；每个概念至少1个同义词；全h1/h2标题在关键词表

格式见 `references/stage-5-index.md`。

---

## 阶段⑥ 打包 — 产出 Skill 目录

**目标**：封装为 Claude Code 规范的 Skill 目录。

```
skill-<站点名>/
├── SKILL.md              ← Agent 入口（≤500行）
├── llms.txt              ← L1 站点摘要
├── llms-full.txt         ← L2 全站文本（可选）
├── references/           ← L3 详细文件 + index.md
├── assets/               ← L4 图片+视频 JSON
├── scripts/
│   └── update.sh         ← 增量更新
├── .metadata.json        ← 源信息
└── README.md
```

**SKILL.md 模板**见 `templates/SKILL.template.md`。
完整打包逻辑见 `references/stage-6-package.md`。

**门禁**：SKILL.md ≤500行；7 section 完整；references/ 每文件 ≥100字；冲突检测通过

---

## 阶段⑦ 验证 — 五维质检

**目标**：独立验证 + PDCA反馈。

| 维度 | 方法 | 标准 |
|------|------|------|
| 覆盖完整 | 随机20页→检查 references 对应 | 100% |
| 信息准确 | 随机10关键数据→原站对比 | 0错误 |
| 结构合理 | references 划分 vs 网站板块 | 偏差<20% |
| 可用可查 | 5个真实查询测试 | 5/5 |
| 边界清晰 | SKILL.md ✅/❌/⚠️ 声明准确 | 无遗漏 |

**链接完整性**：检查 references/ 内所有相对链接是否有效。

**产出**：`verify.md`（五维结果 + 链接报告 + PDCA反馈）

---

## 决策树速查

```
网站类型？
├── 文档站(Mintlify/GitBook/Docusaurus) → 方案B(docsdl) + 极速模式，~30min
├── 静态官网/博客(<500页) → 方案A(wget) + 标准模式，~1h
├── 中等站(500-5000页) → 方案C(mdream) + 标准模式，~2h
├── 大型站(>5000页) → 方案D(Scrapling) + 抽样，~4h
├── 有反爬(Cloudflare) → 方案D(Scrapling) 或 E(OpenCLI)
├── 登录墙 → 方案E(OpenCLI browser 复用已登录 Chrome)
└── SPA/JS重度 → 方案C(含Playwright) 或 E(OpenCLI)
```

---

## 质量门禁速查（全流程）

| 阶段 | 通过条件 | 一票否决 |
|------|---------|---------|
| ① | 9项全 + 策略明确 | 无法访问(403/死站)，版权禁止 |
| ② | 覆盖率≥90% + robots合规 | robots.txt禁全站 |
| ③ | 正文提取率>70% + 代码保留 | 全部提取率为0 |
| ④ | 压缩比5:1~20:1 + L2<50k | 蒸馏后仍>200k tokens |
| ⑤ | 索引覆盖率100% | — |
| ⑥ | SKILL.md≤500行 + 无冲突 | — |
| ⑦ | 五维全通过 + 链接完整 | 信息错误率>10% |

---

## 脚本资产

| 脚本 | 用途 | 阶段 | 状态 |
|------|------|------|------|
| `scripts/recon.sh` | 自动勘测（curl探测+站点类型启发） | ① | ✅ 已实现 |
| `scripts/mirror_wget.sh` | wget 全站镜像（方案A） | ② | ✅ 已实现 |
| `scripts/mirror_scrapling.py` | Scrapling Spider（方案D） | ② | ⏳ 待开发 |
| `scripts/extract_batch.py` | 批量 HTML→MD 提取 | ③ | ✅ 已实现 |
| `scripts/distill.py` | LLM 语义蒸馏（调用 Claude API） | ④ | ⏳ 待开发 |
| `scripts/build_index.py` | 倒排索引 + 关键词表生成 | ⑤ | ⏳ 待开发 |
| `scripts/package_skill.py` | 从 compressed/ 打包 Skill 目录 | ⑥ | ✅ 已实现 |
| `scripts/verify_skill.sh` | 五维验证 + 链接完整性 | ⑦ | ✅ 已实现 |
| `scripts/pipeline.sh` | 一键全流程（编排七阶段） | 全部 | ⏳ 待开发 |

---

## 反模式（常见错误）

| 反模式 | 症状 | 修正 |
|--------|------|------|
| **跳过勘测** | 抓取到一半发现反爬/JS坑 | 阶段①9项必走，不可跳过 |
| **全站 wget** | 把二进制/JS/CSS全下载 | wget 必须加 --reject 限制 |
| **机械截断** | 压缩是"取前5000字" | 改为语义蒸馏（LLM提炼要点） |
| **索引真空** | Agent找不到明确在网站里的内容 | 补全同义词表+概念→文件映射 |
| **门禁缺失** | 阶段间无明确 PASS/FAIL | 每阶段设门禁(条件+动作+上限) |
| **不做增量** | Skill 内容随网站版本漂移 | 必须含 scripts/update.sh |
| **版权踩线** | 把付费内容/他人著作打包 | 阶段①增加版权检测 |

---

## 技能依赖

- **Scrapling** (`scrapling-official` skill) — 爬取/反爬绕过/提取
- **OpenCLI** (`opencli-browser` skill) — 浏览器操控/登录墙穿透
- **mdream** (可选) — 全站爬取+llms.txt生成
- **docsdl** (可选) — 文档站专用下载器

---

## 输出路径约定

```
当前工作目录下创建：
site-skill/
├── recon.md               ← 阶段①产出
├── raw/                   ← 阶段②产出
├── extracted/             ← 阶段③产出
├── compressed/            ← 阶段④⑤产出
├── skill-<name>/          ← 阶段⑥产出（最终 Skill）
└── verify.md              ← 阶段⑦产出
```

---

## 参考

- `references/00-pipeline.md` — 每阶段完成标准 + 失败模式与应对
- `references/stage-1-recon.md` — 阶段① 勘测详解
- `references/stage-2-mirror.md` — 阶段② 镜像方案详解
- `references/stage-3-extract.md` — 阶段③ 提取格式规范
- `references/stage-4-compress.md` — 阶段④ 蒸馏 Prompt 模板
- `references/stage-5-index.md` — 阶段⑤ 索引格式
- `references/stage-6-package.md` — 阶段⑥ 打包逻辑
- `references/stage-7-verify.md` — 阶段⑦ 验证清单
- `templates/SKILL.template.md` — 输出 Skill 的 SKILL.md 模板
