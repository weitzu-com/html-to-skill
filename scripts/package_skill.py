#!/usr/bin/env python3
"""package_skill.py — 阶段⑥ 从 compressed/ 打包成 Claude Code Skill

用法:
    python3 scripts/package_skill.py compressed/ skill-<name>/ \\
        --name my-site --source-url https://example.com \\
        --description "Example.com 文档站知识包"

输入: compressed/ (llms.txt + llms-full.txt + references/ + assets/)
输出: skill-<name>/ (SKILL.md + references/ + scripts/ + .metadata.json)
"""

import os
import sys
import json
import shutil
import argparse
from pathlib import Path
from datetime import datetime


SKILL_MD_TEMPLATE = """---
name: {name}
description: >-
  {description}
  触发词：{triggers}
enabled: true
version: 1.0
updated: {date}
---

# {title}

> 来源：{source_url} | 抓取时间：{date} | 总页数：{total_pages}

## 一、能力范围

- ✅ 能回答：
  - 关于 {site_name} 的概念、文档、API、教程等问题
  - {capability_1}
  - {capability_2}
- ❌ 不能：
  - 非本网站覆盖范围的问题
  - 时效性已过期的内容（请检查 .metadata.json 中的 last_updated）
- ⚠️ 注意：内容基于 {date} 的网站快照，可能存在版本漂移

## 二、知识结构

{knowledge_structure}

## 三、使用方式

### 快速查询
用户问概括性问题 → 先读 `llms.txt`（站点摘要 + 目录树）

### 具体查询
用户问具体概念/API → 先查 `references/index.md` 倒排索引 → 读对应详细文件

### 深度查询
索引覆盖不到 → 读 `llms-full.txt` 全文搜索

## 四、触发词

{trigger_list}

## 五、更新协议

运行 `scripts/update.sh` 做增量更新。
更新后检查 `.metadata.json` 中的 `last_updated` 字段。

## 六、内部文件索引

- `llms.txt` — 站点摘要 + 目录树（~2k tokens）
- `llms-full.txt` — 全站合并文本（~50k tokens）
- `references/index.md` — 倒排索引 + 关键词表
- `references/*.md` — 按板块拆分的详细内容
- `assets/images.json` — 图片索引 + AI 描述
- `.metadata.json` — 源信息
"""


def build_knowledge_structure(refs_dir: Path) -> str:
    """从 references/ 生成知识结构表"""
    lines = ["| 板块 | 内容 | 文件 |", "|------|------|------|"]
    for item in sorted(refs_dir.iterdir()):
        if item.name == "index.md":
            continue
        if item.is_dir():
            md_files = list(item.glob("*.md"))
            desc = md_files[0].stem if md_files else item.name
            lines.append(f"| {item.name} | {desc} | {item.name}/ |")
        elif item.suffix == ".md" and item.name != "index.md":
            lines.append(f"| {item.stem} | {item.stem} | {item.name} |")
    return "\n".join(lines)


def generate_triggers(name: str, refs_dir: Path) -> str:
    """从 references/ 提取触发词"""
    triggers = [name.replace("-", " "), f"{name} 文档", f"{name} API"]
    if (refs_dir / "index.md").exists():
        content = (refs_dir / "index.md").read_text()
        for line in content.split("\n")[:30]:
            if line.startswith("## "):
                triggers.append(line.replace("## ", "").strip())
    return ", ".join(triggers[:10])


def main():
    parser = argparse.ArgumentParser(description="打包 Skill 目录")
    parser.add_argument("compressed_dir", help="compressed/ 输入目录")
    parser.add_argument("output_dir", help="skill-<name>/ 输出目录")
    parser.add_argument("--name", required=True, help="Skill 名称 (kebab-case)")
    parser.add_argument("--source-url", required=True, help="源网站 URL")
    parser.add_argument("--description", required=True, help="Skill 一句话描述")
    parser.add_argument("--total-pages", type=int, default=0, help="源站总页数")
    args = parser.parse_args()

    src = Path(args.compressed_dir)
    dst = Path(args.output_dir)
    dst.mkdir(parents=True, exist_ok=True)

    # 复制内容文件
    for item in ["llms.txt", "llms-full.txt", "references", "assets"]:
        s = src / item
        if s.exists():
            d = dst / item
            if d.exists():
                shutil.rmtree(d)
            if s.is_dir():
                shutil.copytree(s, d)
            else:
                shutil.copy2(s, d)
            print(f"  ✅ 复制: {item}")
        else:
            print(f"  ⚠️ 跳过(不存在): {item}")

    # 生成 SKILL.md
    refs_dir = dst / "references"
    refs_dir.mkdir(parents=True, exist_ok=True)

    now = datetime.now().strftime("%Y-%m-%d")
    title = args.name.replace("-", " ").title()

    # 从 llms.txt 提取能力描述
    capability_1 = "核心概念与架构"
    capability_2 = "API 文档与教程"
    llms_txt = src / "llms.txt"
    if llms_txt.exists():
        first_lines = llms_txt.read_text()[:500]
        if "API" in first_lines:
            capability_1 = "API 接口文档与认证方式"
        if "guide" in first_lines.lower() or "tutorial" in first_lines.lower():
            capability_2 = "使用指南与最佳实践"

    skill_md = SKILL_MD_TEMPLATE.format(
        name=args.name,
        description=args.description,
        date=now,
        title=title,
        source_url=args.source_url,
        site_name=title,
        total_pages=args.total_pages,
        capability_1=capability_1,
        capability_2=capability_2,
        knowledge_structure=build_knowledge_structure(refs_dir),
        trigger_list="\n- " + "\n- ".join([
            f"`{t}`" for t in generate_triggers(args.name, refs_dir).split(", ")
        ]),
        triggers=generate_triggers(args.name, refs_dir),
    )

    with open(dst / "SKILL.md", "w") as f:
        f.write(skill_md)
    print(f"  ✅ SKILL.md ({len(skill_md.splitlines())} 行)")

    # 生成 .metadata.json
    metadata = {
        "source_url": args.source_url,
        "site_type": "auto-detected",
        "captured_at": now,
        "total_pages": args.total_pages,
        "tools_used": {
            "extract": "extract_batch.py",
            "package": "package_skill.py",
        },
        "dependencies": [],
        "skill_version": "1.0",
        "last_updated": now,
    }
    with open(dst / ".metadata.json", "w") as f:
        json.dump(metadata, f, indent=2, ensure_ascii=False)
    print(f"  ✅ .metadata.json")

    # 生成 scripts/update.sh stub
    scripts_dir = dst / "scripts"
    scripts_dir.mkdir(exist_ok=True)
    with open(scripts_dir / "update.sh", "w") as f:
        f.write("#!/bin/bash\n")
        f.write(f"# update.sh — 增量更新 {args.name} Skill\n")
        f.write("set -euo pipefail\n")
        f.write(f'echo "尚未实现。请重新运行 html-to-skill 流水线的增量模式。\\n"\n')
        f.write(f"echo '源URL: {args.source_url}'\n")
    os.chmod(scripts_dir / "update.sh", 0o755)
    print(f"  ✅ scripts/update.sh")

    # 生成 README.md
    readme = f"""# {title} · Skill

> 来源：{args.source_url}
> 生成时间：{now}
> 总页数：{args.total_pages}

## 使用

在 Claude Code 中提及相关主题即可触发本 Skill。

## 更新

```bash
bash scripts/update.sh
```

## 文件结构

- `SKILL.md` — Agent 入口
- `llms.txt` — 站点摘要
- `llms-full.txt` — 全站文本
- `references/` — 详细文档
- `assets/` — 图片/视频索引
"""
    with open(dst / "README.md", "w") as f:
        f.write(readme)
    print(f"  ✅ README.md")

    print()
    print(f"🎁 Skill 打包完成 → {dst}/")
    print(f"   文件数: {len(list(dst.rglob('*')))}")


if __name__ == "__main__":
    main()
