---
name: <skill-name>
description: >-
  <一句话：这是什么网站的什么内容。含触发词。>
enabled: true
version: 1.0
updated: YYYY-MM-DD
---

# <Skill 标题>

> 来源：<URL> | 抓取时间：YYYY-MM-DD | 总页数：N | 压缩比：X:1

## 一、能力范围

- ✅ 能回答：
  - <核心能力1>
  - <核心能力2>
  - <核心能力3>
- ❌ 不能：
  - <明确边界1>
  - <明确边界2>
- ⚠️ 注意：
  - <时效/版本/语言限制>

## 二、知识结构

| 板块 | 内容 | 文件 |
|------|------|------|
| 概览 | 站点介绍、架构说明 | references/01-overview/ |
| 入门 | 安装、快速开始 | references/02-getting-started/ |
| API | 接口文档、认证 | references/03-api/ |
| 指南 | 教程、最佳实践 | references/04-guides/ |
| ... | ... | ... |

## 三、使用方式

### 快速查询
用户问「这个网站大概讲什么」「有哪些功能」→ 先读 `llms.txt`

### 中等问题
用户问具体概念、API、教程 → 先查 `references/index.md` 倒排索引 → 读对应文件

### 深度问题
索引覆盖不到 → 读 `llms-full.txt` 做全文搜索

## 四、触发词

<列举 5-10 个触发词/短语，每行一个>

## 五、更新协议

运行 `scripts/update.sh` 做增量更新。
更新后检查 `.metadata.json` 中的 `last_updated` 字段。

## 六、命令参考

| 命令 | 功能 |
|------|------|
| `scripts/update.sh` | 增量更新 Skill 内容 |
