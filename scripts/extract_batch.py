#!/usr/bin/env python3
"""extract_batch.py — 阶段③ 批量 HTML→Markdown 提取

用法:
    python3 scripts/extract_batch.py raw/ extracted/ [--concurrency 4]

输入: raw/ 目录（含按URL路径组织的HTML文件）
输出: extracted/pages/ (MD) + extracted/metadata.jsonl + extracted/images.jsonl
"""

import os
import sys
import json
import re
import html as _html
import argparse
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed

# 优先用 Scrapling Parser，回退 BeautifulSoup
try:
    from scrapling.parser import Selector
    HAS_SCRAPLING = True
except ImportError:
    HAS_SCRAPLING = False

try:
    from bs4 import BeautifulSoup
    HAS_BS4 = True
except ImportError:
    HAS_BS4 = False

if not HAS_BS4 and not HAS_SCRAPLING:
    print("❌ 需要 Scrapling 或 BeautifulSoup。请安装: pip install beautifulsoup4 lxml")
    sys.exit(1)
if not HAS_BS4:
    print("❌ Scrapling 正文清洗依赖 BeautifulSoup4。请安装: pip install beautifulsoup4 lxml")
    sys.exit(1)


def extract_text(html: str, url: str, url_path: str) -> dict:
    """从HTML提取结构化内容"""
    result = {
        "url": url,
        "url_path": url_path,
        "title": "",
        "description": "",
        "body": "",
        "images": [],
        "code_blocks": [],
        "word_count": 0,
        "has_tables": False,
        "error": None
    }

    try:
        # ---- 正文容器查找：Scrapling 做 CSS 选择器查找 ----
        if HAS_SCRAPLING:
            sel = Selector(html)
            result["title"] = sel.css("title::text").get(default="").strip()
            result["description"] = (
                sel.css('meta[name="description"]::attr(content)').get(default="")
                or sel.css('meta[property="og:description"]::attr(content)').get(default="")
            ).strip()
            content_html = html
            for css in ["article", "main", ".content", ".markdown-body",
                        '[role="main"]', "#content", ".post-content",
                        ".entry-content", ".documentation"]:
                content_sel = sel.css(css)
                if content_sel.get():
                    content_html = content_sel.get()
                    break
        else:
            content_html = html

        # ---- BS4 做正文清洗（噪音剔除 + 结构化提取） ----
        soup = BeautifulSoup(content_html, "lxml")

        if not result["title"]:
            title_tag = soup.find("title")
            result["title"] = title_tag.get_text().strip() if title_tag else ""

        if not result["description"]:
            desc_tag = soup.find("meta", attrs={"name": "description"})
            if not desc_tag:
                desc_tag = soup.find("meta", attrs={"property": "og:description"})
            result["description"] = desc_tag.get("content", "").strip() if desc_tag else ""

        # 正文：去除噪音元素
        for noise in soup.find_all(["nav", "footer", "script", "style", "noscript"]):
            noise.decompose()
        for noise in soup.find_all(class_=re.compile(r"(sidebar|footer|nav|ad|banner|cookie)", re.I)):
            noise.decompose()

        content = soup.find("article") or soup.find("main") or soup.find(class_=re.compile(r"(content|markdown|post)", re.I))
        if not content:
            content = soup.find("body") or soup

        result["body"] = str(content)

        # 图片
        for img in soup.find_all("img"):
            src = img.get("src", "")
            alt = img.get("alt", "")
            if src:
                result["images"].append({"src": src, "alt": alt})

        # 代码块
        for pre in soup.find_all("pre"):
            code = pre.find("code")
            lang = ""
            if code and code.get("class"):
                for c in code["class"]:
                    if c.startswith("language-") or c.startswith("lang-"):
                        lang = c.split("-", 1)[1]
                        break
            text = code.get_text() if code else pre.get_text()
            result["code_blocks"].append({"language": lang, "code": text})

        # 表格检测
        result["has_tables"] = len(soup.find_all("table")) > 0

    except Exception as e:
        result["error"] = str(e)

    # 字数统计
    clean_text = re.sub(r"<[^>]+>", " ", result["body"])
    clean_text = re.sub(r"\s+", " ", clean_text)
    result["word_count"] = len(clean_text.split())

    return result


def html_to_md(result: dict) -> str:
    """将提取结果转为 GFM Markdown"""
    md = ""
    if result["title"]:
        md += f"# {result['title']}\n\n"
    if result["description"]:
        md += f"> {result['description']}\n\n"
    md += f"> 来源: {result['url']}\n\n"

    body = result["body"]

    # === 保护嵌套块（在通用标签剥离前保护代码块和表格，避免破碎）===

    # 保护 <pre><code>...</code></pre>（含语言声明）
    _code_blocks = {}
    def _save_code(m):
        idx = len(_code_blocks)
        raw = m.group(0)
        lang = ""
        lm = re.search(r'<code[^>]*class="[^"]*(?:language-|lang-)(\w+)[^"]*"[^>]*>', raw)
        if lm:
            lang = lm.group(1)
        code_text = re.sub(r'</?code[^>]*>', '', raw)
        code_text = re.sub(r'<[^>]+>', '', code_text)
        code_text = _html.unescape(code_text.strip())
        placeholder = f"__PROTECTED_CODE_{idx}__"
        _code_blocks[placeholder] = f"```{lang}\n{code_text}\n```"
        return placeholder
    body = re.sub(r'<pre[^>]*>\s*<code[^>]*>.*?</code>\s*</pre>', _save_code, body, flags=re.DOTALL)

    # 保护裸 <pre>...</pre>（无嵌套 <code>）
    def _save_pre(m):
        idx = len(_code_blocks)
        code_text = re.sub(r'<[^>]+>', '', m.group(0))
        code_text = _html.unescape(code_text.strip())
        placeholder = f"__PROTECTED_CODE_{idx}__"
        _code_blocks[placeholder] = f"```\n{code_text}\n```"
        return placeholder
    body = re.sub(r'<pre[^>]*>(.*?)</pre>', _save_pre, body, flags=re.DOTALL)

    # 保护 <table>...</table>
    _tables = {}
    def _save_table(m):
        idx = len(_tables)
        raw = m.group(0)
        inner = re.sub(r'</?(?:thead|tbody|tfoot)[^>]*>', '', raw)
        rows = re.findall(r'<tr[^>]*>(.*?)</tr>', inner, flags=re.DOTALL)
        md_rows = []
        for ri, row_html in enumerate(rows):
            cells = re.findall(r'<t[dh][^>]*>(.*?)</t[dh]>', row_html, flags=re.DOTALL)
            cleaned = []
            for c in cells:
                txt = re.sub(r'<[^>]+>', '', c)
                txt = re.sub(r'\s+', ' ', txt).strip()
                txt = txt.replace('|', '\\|')
                cleaned.append(txt)
            md_rows.append("| " + " | ".join(cleaned) + " |")
            if ri == 0:
                md_rows.append("| " + " | ".join(["---"] * len(cleaned)) + " |")
        placeholder = f"__PROTECTED_TABLE_{idx}__"
        _tables[placeholder] = "\n".join(md_rows) if md_rows else ""
        return placeholder
    body = re.sub(r'<table[^>]*>.*?</table>', _save_table, body, flags=re.DOTALL)

    # === 正则替换链（简单 HTML→Markdown 转换）===
    body = re.sub(r"<h1[^>]*>(.*?)</h1>", r"# \1", body, flags=re.DOTALL)
    body = re.sub(r"<h2[^>]*>(.*?)</h2>", r"## \1", body, flags=re.DOTALL)
    body = re.sub(r"<h3[^>]*>(.*?)</h3>", r"### \1", body, flags=re.DOTALL)
    body = re.sub(r"<h4[^>]*>(.*?)</h4>", r"#### \1", body, flags=re.DOTALL)
    body = re.sub(r"<p[^>]*>(.*?)</p>", r"\1\n\n", body, flags=re.DOTALL)
    body = re.sub(r"<strong[^>]*>(.*?)</strong>", r"**\1**", body, flags=re.DOTALL)
    body = re.sub(r"<em[^>]*>(.*?)</em>", r"*\1*", body, flags=re.DOTALL)
    body = re.sub(r"<code[^>]*>(.*?)</code>", r"`\1`", body, flags=re.DOTALL)
    body = re.sub(r"<a[^>]*href=[\"']([^\"']+)[\"'][^>]*>(.*?)</a>", r"[\2](\1)", body, flags=re.DOTALL)
    body = re.sub(r"<img[^>]*src=[\"']([^\"']+)[\"'][^>]*alt=[\"']([^\"']*)[\"'][^>]*/?>", r"![\2](\1)", body, flags=re.DOTALL)
    body = re.sub(r"<li[^>]*>(.*?)</li>", r"- \1", body, flags=re.DOTALL)
    body = re.sub(r"<[^>]+>", "", body)  # 去除残留标签

    # === 恢复保护块 ===
    for placeholder, md_table in _tables.items():
        body = body.replace(placeholder, f"\n{md_table}\n")
    for placeholder, md_code in _code_blocks.items():
        body = body.replace(placeholder, f"\n{md_code}\n")

    md += body
    md = re.sub(r"\n{3,}", "\n\n", md)  # 压缩多余空行

    return md


def process_file(filepath: str, raw_dir: str, out_dir: str, base_url: str) -> dict:
    """处理单个HTML文件"""
    rel_path = os.path.relpath(filepath, raw_dir)
    url_path = "/" + rel_path
    for ext in [".html", ".htm", "/index.html", "/index.htm"]:
        url_path = url_path.replace(ext, "")
    url = base_url.rstrip("/") + "/" + url_path.lstrip("/")

    try:
        with open(filepath, "r", encoding="utf-8", errors="replace") as f:
            html = f.read()

        result = extract_text(html, url, rel_path)
        md_content = html_to_md(result)

        # 写入 MD 文件
        md_rel_path = rel_path
        for ext in [".html", ".htm"]:
            md_rel_path = md_rel_path.replace(ext, ".md")
        md_out = os.path.join(out_dir, "pages", md_rel_path)
        os.makedirs(os.path.dirname(md_out), exist_ok=True)
        with open(md_out, "w", encoding="utf-8") as f:
            f.write(md_content)

        result["md_file"] = os.path.relpath(md_out, out_dir)
        return result

    except Exception as e:
        return {"url": url, "error": str(e), "md_file": None, "word_count": 0}


def main():
    parser = argparse.ArgumentParser(description="批量 HTML→MD 提取")
    parser.add_argument("raw_dir", help="raw/ 目录")
    parser.add_argument("out_dir", help="extracted/ 输出目录")
    parser.add_argument("--concurrency", type=int, default=4, help="并发数")
    parser.add_argument("--base-url", default="https://example.com", help="网站基础URL")
    args = parser.parse_args()

    out_dir = Path(args.out_dir)
    (out_dir / "pages").mkdir(parents=True, exist_ok=True)

    # 收集所有 HTML 文件
    html_files = []
    for root, dirs, files in os.walk(args.raw_dir):
        for f in files:
            if f.endswith((".html", ".htm")):
                html_files.append(os.path.join(root, f))

    print(f"📄 找到 {len(html_files)} 个 HTML 文件")
    print(f"   并发: {args.concurrency} | 输出: {out_dir}")
    print()

    # 并行处理
    results = []
    success = 0
    failed = 0

    with ThreadPoolExecutor(max_workers=args.concurrency) as executor:
        futures = {
            executor.submit(process_file, f, args.raw_dir, str(out_dir), args.base_url): f
            for f in html_files
        }
        for future in as_completed(futures):
            r = future.result()
            results.append(r)
            if r.get("error"):
                failed += 1
                print(f"  ❌ {r['url']}: {r['error']}")
            else:
                success += 1
                if success % 50 == 0:
                    print(f"  ✅ {success}/{len(html_files)} 完成...")

    # 写 metadata.jsonl
    meta_path = out_dir / "metadata.jsonl"
    with open(meta_path, "w") as f:
        for r in results:
            f.write(json.dumps({
                "url": r.get("url", ""),
                "file": r.get("md_file", ""),
                "title": r.get("title", ""),
                "word_count": r.get("word_count", 0),
                "has_code": len(r.get("code_blocks", [])) > 0,
                "has_tables": r.get("has_tables", False),
                "error": r.get("error")
            }, ensure_ascii=False) + "\n")

    # 写 images.jsonl
    images_path = out_dir / "images.jsonl"
    img_count = 0
    with open(images_path, "w") as f:
        for r in results:
            for img in r.get("images", []):
                f.write(json.dumps({
                    "src": img.get("src", ""),
                    "alt": img.get("alt", ""),
                    "page_url": r.get("url", ""),
                    "page_file": r.get("md_file", "")
                }, ensure_ascii=False) + "\n")
                img_count += 1

    # 统计
    total_words = sum(r.get("word_count", 0) for r in results)
    stats = {
        "total_pages": len(html_files),
        "success": success,
        "failed": failed,
        "total_words": total_words,
        "total_images": img_count,
    }
    with open(out_dir / "stats.json", "w") as f:
        json.dump(stats, f, indent=2, ensure_ascii=False)

    print()
    print("=" * 50)
    print(f"✅ 提取完成")
    print(f"   成功: {success} | 失败: {failed}")
    print(f"   总字数: {total_words:,}")
    print(f"   图片数: {img_count}")
    print(f"   输出: {out_dir}/")
    print(f"   元数据: {meta_path}")
    print(f"   图片索引: {images_path}")


if __name__ == "__main__":
    main()
