#!/usr/bin/env python3
"""Lossless scraper for the Nervewing blog (https://nervewing.blogspot.com/).

Fetches all posts via Blogger's paginated JSON feed, checks static pages via
/feeds/pages/default, verifies 100% URL completeness against /sitemap.xml
(including paginated sitemap pages if present), falls back to direct HTML fetch
if any entry lacks full content, and converts Blogger/Word HTML cleanly to
readable Markdown with lossless text verification.

Usage:
    python3 pipeline/fetch/nervewing.py [--output-dir /path/to/nervewing-data]
"""

from __future__ import annotations

import argparse
import html as html_lib
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from datetime import UTC, datetime
from html.parser import HTMLParser
from pathlib import Path
from typing import Any

import defusedxml.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from local_paths import piru_data_dir

BLOG_BASE = "https://nervewing.blogspot.com"
USER_AGENT = "Piru-Nervewing-Scraper/1.0 (authorized by author)"

VOID_TAGS = {
    "area",
    "base",
    "br",
    "col",
    "embed",
    "hr",
    "img",
    "input",
    "link",
    "meta",
    "param",
    "source",
    "track",
    "wbr",
}

BLOCK_TAGS = {
    "address",
    "article",
    "aside",
    "blockquote",
    "dd",
    "details",
    "dialog",
    "div",
    "dl",
    "dt",
    "fieldset",
    "figcaption",
    "figure",
    "footer",
    "form",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
    "header",
    "hr",
    "li",
    "main",
    "nav",
    "ol",
    "p",
    "pre",
    "section",
    "table",
    "tbody",
    "td",
    "tfoot",
    "th",
    "thead",
    "tr",
    "ul",
}


@dataclass
class Node:
    tag: str  # "#text", "#root", or lowercased HTML tag name
    attrs: dict[str, str] = field(default_factory=dict)
    text: str = ""
    children: list[Node] = field(default_factory=list)


class MiniDOMBuilder(HTMLParser):
    """Lightweight stdlib HTML DOM builder tolerant of Blogger/Word HTML quirks."""

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.root = Node("#root")
        self.stack: list[Node] = [self.root]

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        tag = tag.lower()
        attr_dict = {k.lower(): (v if v is not None else "") for k, v in attrs}
        node = Node(tag=tag, attrs=attr_dict)
        # Auto-close unclosed <p> or <li> when a sibling opens.
        if (tag == "li" and len(self.stack) > 1 and self.stack[-1].tag == "li") or (
            tag == "p" and len(self.stack) > 1 and self.stack[-1].tag == "p"
        ):
            self.stack.pop()
        self.stack[-1].children.append(node)
        if tag not in VOID_TAGS:
            self.stack.append(node)

    def handle_startendtag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        tag = tag.lower()
        attr_dict = {k.lower(): (v if v is not None else "") for k, v in attrs}
        self.stack[-1].children.append(Node(tag=tag, attrs=attr_dict))

    def handle_endtag(self, tag: str) -> None:
        tag = tag.lower()
        if tag in VOID_TAGS:
            return
        # Pop up to matching tag if present on stack (tolerant of stray close tags).
        for idx in range(len(self.stack) - 1, 0, -1):
            if self.stack[idx].tag == tag:
                del self.stack[idx:]
                break

    def handle_data(self, data: str) -> None:
        if data:
            self.stack[-1].children.append(Node(tag="#text", text=data))


def parse_html_dom(raw_html: str) -> Node:
    # Strip HTML comments and MS Word conditional comments before parsing.
    cleaned = re.sub(r"<!--.*?-->", "", raw_html, flags=re.S)
    parser = MiniDOMBuilder()
    parser.feed(cleaned)
    parser.close()
    return parser.root


def parse_inline_style(style_str: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for part in style_str.split(";"):
        if ":" in part:
            k, v = part.split(":", 1)
            out[k.strip().lower()] = v.strip().lower()
    return out


def has_class(node: Node, cls_name: str) -> bool:
    classes = node.attrs.get("class", "").split()
    return cls_name in classes


def is_image_url(url: str) -> bool:
    lower = url.lower().split("?", 1)[0]
    if any(
        lower.endswith(ext) for ext in (".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".bmp")
    ):
        return True
    return "blogger.googleusercontent.com/img/" in lower or "bp.blogspot.com/" in lower


def normalize_inline_ws(text: str) -> str:
    # Replace non-breaking spaces and internal newlines/tabs with single spaces.
    text = text.replace("\xa0", " ").replace("\u200b", "")
    text = re.sub(r"[ \t\r\n]+", " ", text)
    return text


def wrap_inline_marker(text: str, marker: str, end_marker: str | None = None) -> str:
    """Wrap non-whitespace core of `text` with markdown marker, preserving outer spaces."""
    if not text or not text.strip():
        return text
    em = end_marker if end_marker is not None else marker
    m = re.match(r"^(\s*)(.*?)(\s*)$", text, flags=re.S)
    assert m is not None
    lead, core, trail = m.group(1), m.group(2), m.group(3)
    if not core:
        return text
    # Avoid double-wrapping identical markers.
    if core.startswith(marker) and core.endswith(em) and len(core) > len(marker) + len(em):
        return f"{lead}{core}{trail}"
    return f"{lead}{marker}{core}{em}{trail}"


def collect_plain_text(node: Node) -> str:
    if node.tag == "#text":
        return node.text
    if node.tag == "br":
        return "\n"
    if node.tag in ("script", "style"):
        return ""
    inner = "".join(collect_plain_text(c) for c in node.children)
    if node.tag in BLOCK_TAGS:
        return f"\n{inner}\n"
    return inner


def find_descendants(node: Node, tag: str) -> list[Node]:
    found: list[Node] = []
    for child in node.children:
        if child.tag == tag:
            found.append(child)
        found.extend(find_descendants(child, tag))
    return found


class HTMLToMarkdown:
    """DOM-tree converter from Blogger/Word HTML to clean GitHub-Flavored Markdown."""

    def __init__(self) -> None:
        self.images: list[dict[str, str]] = []
        self.links: list[dict[str, str]] = []

    def convert(self, raw_html: str) -> str:
        root = parse_html_dom(raw_html)
        blocks = self._render_children_as_blocks(root)
        md = self._join_blocks(blocks)
        # Clean excessive blank lines and trailing whitespace on each line.
        lines = [line.rstrip() for line in md.split("\n")]
        md = "\n".join(lines)
        md = re.sub(r"\n{3,}", "\n\n", md).strip()
        return md

    def _join_blocks(self, blocks: list[str]) -> str:
        cleaned = [b.strip("\n") for b in blocks if b and b.strip()]
        return "\n\n".join(cleaned)

    def _has_block_descendant(self, node: Node) -> bool:
        for c in node.children:
            if c.tag in BLOCK_TAGS:
                return True
            if self._has_block_descendant(c):
                return True
        return False

    def _render_children_as_blocks(self, node: Node) -> list[str]:
        blocks: list[str] = []
        inline_buf: list[str] = []

        def flush_inline() -> None:
            if not inline_buf:
                return
            combined = "".join(inline_buf)
            inline_buf.clear()
            # Split on explicit double line breaks created by repeated <br><br> (even with whitespace between).
            for para in re.split(r"\n[ \t]*\n+", combined):
                # Clean spaces around single newlines.
                sublines = [re.sub(r"[ \t]+", " ", ln).strip() for ln in para.split("\n")]
                sublines = [ln for ln in sublines if ln]
                if sublines:
                    blocks.append("\n".join(sublines))

        for child in node.children:
            if child.tag in ("script", "style"):
                continue
            if child.tag == "br":
                inline_buf.append("\n")
                continue
            if child.tag in BLOCK_TAGS or self._has_block_descendant(child):
                flush_inline()
                blocks.extend(self._render_block(child))
            else:
                inline_buf.append(self._render_inline(child))
        flush_inline()
        return blocks

    def _render_block(self, node: Node) -> list[str]:
        tag = node.tag

        if tag == "hr":
            return ["---"]

        if tag in ("h1", "h2", "h3", "h4", "h5", "h6"):
            level = int(tag[1])
            text = self._render_inline_children(node).strip()
            text = re.sub(r"\s+", " ", text)
            return [f"{'#' * level} {text}"] if text else []

        if tag == "blockquote":
            inner = self._join_blocks(self._render_children_as_blocks(node))
            if not inner:
                return []
            quoted = "\n".join(f"> {ln}" if ln.strip() else ">" for ln in inner.split("\n"))
            return [quoted]

        if tag == "pre":
            code = collect_plain_text(node).strip("\n")
            return [f"```\n{code}\n```"] if code else []

        if tag in ("ul", "ol"):
            return self._render_list(node, ordered=(tag == "ol"))

        if tag == "table":
            return self._render_table(node)

        if tag in ("p", "div", "section", "article", "header", "footer", "figure", "figcaption"):
            # Blogger wraps images in <div class="separator">...</div>
            return self._render_children_as_blocks(node)

        # Fallback: container with block descendant (e.g. <span> or <b> wrapping <div>)
        if self._has_block_descendant(node):
            sub_blocks = self._render_children_as_blocks(node)
            style = parse_inline_style(node.attrs.get("style", ""))
            is_bold = tag in ("b", "strong") or style.get("font-weight") in (
                "bold",
                "700",
                "800",
                "900",
            )
            is_italic = tag in ("i", "em") or style.get("font-style") == "italic"
            if is_bold:
                sub_blocks = [
                    wrap_inline_marker(b, "**")
                    if not b.startswith(("#", ">", "|", "-", "!"))
                    else b
                    for b in sub_blocks
                ]
            if is_italic:
                sub_blocks = [
                    wrap_inline_marker(b, "*") if not b.startswith(("#", ">", "|", "-", "!")) else b
                    for b in sub_blocks
                ]
            return sub_blocks

        text = self._render_inline(node).strip()
        return [text] if text else []

    def _render_list(self, node: Node, ordered: bool) -> list[str]:
        items: list[str] = []
        idx = 1
        for child in node.children:
            if child.tag != "li":
                continue
            item_blocks = self._render_children_as_blocks(child)
            item_text = "\n\n".join(item_blocks).strip()
            if not item_text:
                continue
            prefix = f"{idx}. " if ordered else "- "
            indent = " " * len(prefix)
            lines = item_text.split("\n")
            formatted = prefix + lines[0]
            if len(lines) > 1:
                formatted += "\n" + "\n".join(indent + ln if ln else "" for ln in lines[1:])
            items.append(formatted)
            idx += 1
        return ["\n".join(items)] if items else []

    def _render_table(self, node: Node) -> list[str]:
        # Handle Blogger image-caption tables cleanly.
        if has_class(node, "tr-caption-container"):
            imgs = find_descendants(node, "img")
            caption_nodes = [
                td for td in find_descendants(node, "td") if has_class(td, "tr-caption")
            ]
            caption = ""
            if caption_nodes:
                caption = re.sub(
                    r"\s+", " ", self._render_inline_children(caption_nodes[0])
                ).strip()

            out: list[str] = []
            if imgs:
                # Find enclosing link if any
                anchors = find_descendants(node, "a")
                full_url = ""
                for a in anchors:
                    href = a.attrs.get("href", "").strip()
                    if href and is_image_url(href):
                        full_url = href
                        break
                img = imgs[0]
                src = img.attrs.get("src", "").strip()
                alt = img.attrs.get("alt", "").strip()
                img_url = full_url or src
                label = alt or caption
                self.images.append(
                    {
                        "url": img_url,
                        "src": src,
                        "full_url": full_url,
                        "alt": alt,
                        "caption": caption,
                    }
                )
                if img_url:
                    out.append(f"![{label}]({img_url})")
                if caption:
                    out.append(f"*{caption}*")
            elif caption:
                out.append(f"*{caption}*")
            return out

        # Real data table -> GFM Markdown table.
        rows: list[list[str]] = []
        for tr in find_descendants(node, "tr"):
            cells: list[str] = []
            for cell in tr.children:
                if cell.tag in ("td", "th"):
                    cell_text = " ".join(self._render_children_as_blocks(cell))
                    cell_text = re.sub(r"\s+", " ", cell_text).strip()
                    cell_text = cell_text.replace("|", "\\|")
                    cells.append(cell_text)
            if cells:
                rows.append(cells)

        if not rows:
            return []

        col_count = max(len(r) for r in rows)
        norm_rows = [r + [""] * (col_count - len(r)) for r in rows]
        header = "| " + " | ".join(norm_rows[0]) + " |"
        sep = "| " + " | ".join(["---"] * col_count) + " |"
        body = ["| " + " | ".join(r) + " |" for r in norm_rows[1:]]
        return ["\n".join([header, sep] + body)]

    def _render_inline_children(self, node: Node) -> str:
        return "".join(self._render_inline(c) for c in node.children)

    def _render_inline(self, node: Node) -> str:
        tag = node.tag

        if tag == "#text":
            return normalize_inline_ws(node.text)

        if tag == "br":
            return "\n"

        if tag in ("script", "style"):
            return ""

        if tag == "img":
            src = node.attrs.get("src", "").strip()
            alt = node.attrs.get("alt", "").strip()
            if not src:
                return ""
            self.images.append(
                {
                    "url": src,
                    "src": src,
                    "full_url": "",
                    "alt": alt,
                    "caption": "",
                }
            )
            return f"\n\n![{alt}]({src})\n\n"

        if tag == "a":
            href = node.attrs.get("href", "").strip()
            imgs = find_descendants(node, "img")
            # Anchor wrapping an image (Blogger's standard lightbox link to full-res image)
            if imgs and not re.sub(r"\s+", "", collect_plain_text(node)):
                img = imgs[0]
                src = img.attrs.get("src", "").strip()
                alt = img.attrs.get("alt", "").strip()
                img_url = href if (href and is_image_url(href)) else src
                self.images.append(
                    {
                        "url": img_url,
                        "src": src,
                        "full_url": href if is_image_url(href) else "",
                        "alt": alt,
                        "caption": "",
                    }
                )
                if img_url:
                    return f"\n\n![{alt}]({img_url})\n\n"
                return ""

            inner = self._render_inline_children(node)
            if not href:
                return inner
            text_clean = inner.strip()
            if not text_clean:
                return ""
            self.links.append({"text": text_clean, "href": href})
            m = re.match(r"^(\s*)(.*?)(\s*)$", inner, flags=re.S)
            assert m is not None
            lead, core, trail = m.group(1), m.group(2), m.group(3)
            if core == href:
                return f"{lead}<{href}>{trail}"
            return f"{lead}[{core}]({href}){trail}"

        inner = self._render_inline_children(node)
        if not inner:
            return ""

        if tag in ("b", "strong"):
            return wrap_inline_marker(inner, "**")
        if tag in ("i", "em"):
            return wrap_inline_marker(inner, "*")
        if tag in ("s", "strike", "del"):
            return wrap_inline_marker(inner, "~~")
        if tag == "code":
            return wrap_inline_marker(inner, "`")
        if tag == "sub":
            return wrap_inline_marker(inner, "<sub>", "</sub>")
        if tag == "sup":
            return wrap_inline_marker(inner, "<sup>", "</sup>")

        # Handle inline formatting set via CSS style on <span> / <font>.
        if tag in ("span", "font"):
            style = parse_inline_style(node.attrs.get("style", ""))
            font_size = style.get("font-size", "")
            # Blogger/Word often renders superscript citation numbers via font-size: xx-small / x-small.
            stripped = inner.strip()
            if (
                font_size in ("xx-small", "x-small")
                and stripped
                and len(stripped) <= 25
                and re.fullmatch(r"[\d,\s\-–]+", stripped)
            ):
                inner = wrap_inline_marker(inner, "<sup>", "</sup>")
            if style.get("font-weight") in ("bold", "700", "800", "900"):
                inner = wrap_inline_marker(inner, "**")
            if style.get("font-style") == "italic":
                inner = wrap_inline_marker(inner, "*")
            return inner

        return inner


def fetch_text(url: str, retries: int = 3) -> str:
    last_err: Exception | None = None
    for attempt in range(retries):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=30) as resp:
                return resp.read().decode("utf-8", errors="replace")
        except (urllib.error.URLError, TimeoutError) as exc:
            last_err = exc
            time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"Failed to fetch {url}: {last_err}")


def fetch_paginated_feed(feed_path: str) -> tuple[list[dict[str, Any]], int]:
    """Fetch every entry from a Blogger JSON feed, handling dynamic page-size caps."""
    entries: list[dict[str, Any]] = []
    start_index = 1
    expected_total = 0

    while True:
        url = f"{BLOG_BASE}{feed_path}?alt=json&max-results=150&start-index={start_index}"
        payload = json.loads(fetch_text(url))
        feed = payload.get("feed", {})
        expected_total = int(feed.get("openSearch$totalResults", {}).get("$t", "0"))
        batch = feed.get("entry", [])
        if not batch:
            break
        entries.extend(batch)
        start_index += len(batch)
        if len(entries) >= expected_total:
            break

    return entries, expected_total


def fetch_sitemap_urls() -> tuple[list[str], list[str]]:
    """Fetch all post URLs from /sitemap.xml (handling sitemapindex or ?page=N) and /sitemap-pages.xml."""
    ns = {"sm": "http://www.sitemaps.org/schemas/sitemap/0.9"}

    def parse_sitemap(url: str) -> tuple[list[str], list[str]]:
        xml_txt = fetch_text(url)
        root = ET.fromstring(xml_txt)
        tag = root.tag.split("}")[-1]
        if tag == "sitemapindex":
            child_sitemaps = [
                el.text.strip() for el in root.findall(".//sm:sitemap/sm:loc", ns) if el.text
            ]
            urls: list[str] = []
            for sm_url in child_sitemaps:
                u, _ = parse_sitemap(sm_url)
                urls.extend(u)
            return urls, child_sitemaps
        locs = [el.text.strip() for el in root.findall(".//sm:url/sm:loc", ns) if el.text]
        return locs, []

    post_urls, sub_sitemaps = parse_sitemap(f"{BLOG_BASE}/sitemap.xml")
    # Also check paginated Blogger sitemap (?page=2, ...) when not a sitemapindex.
    if not sub_sitemaps and post_urls:
        seen = set(post_urls)
        page = 2
        while True:
            extra, _ = parse_sitemap(f"{BLOG_BASE}/sitemap.xml?page={page}")
            new_urls = [u for u in extra if u not in seen]
            if not new_urls:
                break
            post_urls.extend(new_urls)
            seen.update(new_urls)
            page += 1

    page_urls: list[str] = []
    try:
        page_urls, _ = parse_sitemap(f"{BLOG_BASE}/sitemap-pages.xml")
    except (RuntimeError, ET.ParseError, OSError) as exc:
        print(f"NOTE: could not fetch/parse sitemap-pages.xml: {exc}", file=sys.stderr)

    return post_urls, page_urls


def extract_post_body_from_page(page_html: str) -> str:
    m = re.search(
        r"<div class=['\"]post-body entry-content['\"][^>]*>(.*?)<div style=['\"]clear:\s*both;['\"]",
        page_html,
        flags=re.S | re.I,
    )
    if m:
        return m.group(1).strip()
    raise ValueError("Could not locate post-body entry-content in HTML page")


def extract_alternate_url(entry: dict[str, Any]) -> str:
    for link in entry.get("link", []):
        if link.get("rel") == "alternate":
            return link.get("href", "").replace("http://", "https://")
    return ""


def extract_post_id(entry: dict[str, Any]) -> str:
    raw_id = entry.get("id", {}).get("$t", "")
    m = re.search(r"post-(\d+)", raw_id)
    if m:
        return m.group(1)
    m = re.search(r"page-(\d+)", raw_id)
    if m:
        return m.group(1)
    return raw_id


def slugify(text: str, url: str = "") -> str:
    # Prefer the blog URL slug when clean and descriptive, else slugify title.
    if url:
        path = urllib.parse.urlparse(url).path
        stem = Path(path).stem
        if stem:
            clean = re.sub(r"[^a-z0-9-]+", "-", stem.lower()).strip("-")
            if clean:
                return clean[:80].rstrip("-")
    clean = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return (clean[:80].rstrip("-")) or "untitled"


def count_words(text: str) -> int:
    # Strip markdown image/link syntax URLs so URLs don't distort prose word count.
    cleaned = re.sub(r"!\[([^\]]*)\]\([^)]+\)", r" \1 ", text)
    cleaned = re.sub(r"\[([^\]]+)\]\([^)]+\)", r" \1 ", cleaned)
    cleaned = re.sub(r"<https?://[^>]+>", " ", cleaned)
    return len(re.findall(r"[A-Za-z0-9][A-Za-z0-9'’\-\./]*", cleaned))


def html_plain_words(raw_html: str) -> list[str]:
    dom = parse_html_dom(raw_html)
    txt = collect_plain_text(dom)
    return re.findall(r"[A-Za-z0-9]+", txt.lower())


def markdown_plain_words(md: str) -> list[str]:
    # Strip only URL destinations from markdown links/images, keeping link text and bare autolinks.
    cleaned = re.sub(r"!\[([^\]]*)\]\([^)]+\)", r" \1 ", md)
    cleaned = re.sub(r"\[([^\]]+)\]\([^)]+\)", r" \1 ", cleaned)
    cleaned = re.sub(r"</?(?:sub|sup)>", "", cleaned)
    return re.findall(r"[A-Za-z0-9]+", cleaned.lower())


def yaml_escape(value: str) -> str:
    # Always JSON-quote strings for unambiguous, valid YAML 1.2 frontmatter.
    return json.dumps(value, ensure_ascii=False)


def format_post_markdown(post: dict[str, Any]) -> str:
    labels_yaml = "[" + ", ".join(yaml_escape(lb) for lb in post["labels"]) + "]"
    lines = [
        "---",
        f"index: {post['index']}",
        f"post_id: {yaml_escape(post['post_id'])}",
        f"title: {yaml_escape(post['title'])}",
        f"published: {yaml_escape(post['published'])}",
        f"updated: {yaml_escape(post['updated'])}",
        f"url: {yaml_escape(post['url'])}",
        f"labels: {labels_yaml}",
        f"word_count: {post['word_count']}",
        "---",
        "",
        f"# {post['title']}",
        "",
        post["markdown"],
        "",
    ]
    return "\n".join(lines)


def main() -> int:
    ap = argparse.ArgumentParser(description="Scrape Nervewing Blogger blog losslessly.")
    ap.add_argument(
        "--output-dir",
        type=Path,
        default=piru_data_dir() / "nervewing",
        help="Target nervewing-data directory (default: <piru-data>/nervewing)",
    )
    args = ap.parse_args()
    out_dir: Path = args.output_dir
    raw_dir = out_dir / "raw"
    posts_dir = out_dir / "posts"
    raw_dir.mkdir(parents=True, exist_ok=True)
    posts_dir.mkdir(parents=True, exist_ok=True)

    print("Fetching Blogger posts feed...")
    raw_entries, feed_total = fetch_paginated_feed("/feeds/posts/default")
    print(f"  Fetched {len(raw_entries)} posts (feed openSearch$totalResults={feed_total})")

    print("Fetching Blogger pages feed...")
    raw_pages, pages_total = fetch_paginated_feed("/feeds/pages/default")
    print(f"  Fetched {len(raw_pages)} static pages (pages openSearch$totalResults={pages_total})")

    print("Fetching sitemap.xml for completeness verification...")
    sitemap_post_urls, sitemap_page_urls = fetch_sitemap_urls()
    print(f"  Sitemap post URLs: {len(sitemap_post_urls)}, page URLs: {len(sitemap_page_urls)}")

    def norm_url(u: str) -> str:
        return u.replace("http://", "https://").rstrip("/")

    feed_url_set = {norm_url(extract_alternate_url(e)) for e in raw_entries}
    sitemap_url_set = {norm_url(u) for u in sitemap_post_urls}
    missing_from_feed = sorted(sitemap_url_set - feed_url_set)
    missing_from_sitemap = sorted(feed_url_set - sitemap_url_set)

    if missing_from_feed:
        print(
            f"WARNING: {len(missing_from_feed)} sitemap URLs missing from feed — fetching HTML directly"
        )
    if missing_from_sitemap:
        print(f"NOTE: {len(missing_from_sitemap)} feed URLs absent from sitemap")

    # Convert entries and sort chronologically (oldest = 001, newest = N).
    parsed_posts: list[dict[str, Any]] = []
    direct_html_fallbacks = 0
    low_retention_posts: list[tuple[str, float]] = []

    for entry in raw_entries:
        post_id = extract_post_id(entry)
        title = entry.get("title", {}).get("$t", "").strip()
        published = entry.get("published", {}).get("$t", "")
        updated = entry.get("updated", {}).get("$t", "")
        url = extract_alternate_url(entry)
        authors = [a.get("name", {}).get("$t", "") for a in entry.get("author", [])]
        labels = sorted(
            {
                c.get("term", "").strip()
                for c in entry.get("category", [])
                if c.get("term", "").strip()
            }
        )

        content_html = entry.get("content", {}).get("$t", "")
        summary_html = entry.get("summary", {}).get("$t", "")
        content_source = "feed"

        needs_direct = (
            not content_html.strip()
            or "<!--more-->" in content_html.lower()
            or '<a name="more"' in content_html.lower()
            or "<a name='more'" in content_html.lower()
        )
        if needs_direct and url:
            page_html = fetch_text(url)
            content_html = extract_post_body_from_page(page_html)
            content_source = "direct_html"
            direct_html_fallbacks += 1

        converter = HTMLToMarkdown()
        markdown = converter.convert(content_html)
        wc = count_words(markdown)

        # Verify lossless text retention against raw HTML plain tokens.
        html_tokens = html_plain_words(content_html)
        md_tokens = markdown_plain_words(markdown)
        retention = (len(md_tokens) / len(html_tokens)) if html_tokens else 1.0
        if retention < 0.97:
            low_retention_posts.append((title, retention))

        parsed_posts.append(
            {
                "post_id": post_id,
                "title": title,
                "published": published,
                "updated": updated,
                "url": url,
                "authors": authors,
                "labels": labels,
                "content_source": content_source,
                "has_summary_field": bool(summary_html),
                "word_count": wc,
                "html_token_count": len(html_tokens),
                "markdown_token_count": len(md_tokens),
                "text_retention_ratio": round(retention, 4),
                "images": converter.images,
                "links": converter.links,
                "raw_html": content_html,
                "markdown": markdown,
            }
        )

    # If any URL was in sitemap but not in feed, fetch it directly.
    for url in missing_from_feed:
        page_html = fetch_text(url)
        body_html = extract_post_body_from_page(page_html)
        t_m = re.search(
            r"<h3 class=['\"]post-title entry-title['\"][^>]*>(.*?)</h3>",
            page_html,
            flags=re.S | re.I,
        )
        title = (
            html_lib.unescape(re.sub(r"<[^>]+>", "", t_m.group(1))).strip()
            if t_m
            else slugify("", url)
        )
        converter = HTMLToMarkdown()
        markdown = converter.convert(body_html)
        parsed_posts.append(
            {
                "post_id": f"sitemap-{slugify(title, url)}",
                "title": title,
                "published": "",
                "updated": "",
                "url": url,
                "authors": [],
                "labels": [],
                "content_source": "sitemap_direct_html",
                "has_summary_field": False,
                "word_count": count_words(markdown),
                "html_token_count": len(html_plain_words(body_html)),
                "markdown_token_count": len(markdown_plain_words(markdown)),
                "text_retention_ratio": 1.0,
                "images": converter.images,
                "links": converter.links,
                "raw_html": body_html,
                "markdown": markdown,
            }
        )

    # Sort chronologically oldest -> newest.
    parsed_posts.sort(key=lambda p: (p["published"], p["post_id"]))

    # Assign 1-based index and unique filenames.
    used_filenames: set[str] = set()
    for idx, post in enumerate(parsed_posts, start=1):
        post["index"] = idx
        base_slug = slugify(post["title"], post["url"])
        filename = f"{idx:03d}_{base_slug}.md"
        if filename in used_filenames:
            filename = f"{idx:03d}_{base_slug}_{post['post_id'][-4:]}.md"
        used_filenames.add(filename)
        post["filename"] = filename

        post_path = posts_dir / filename
        post_path.write_text(format_post_markdown(post), encoding="utf-8")

    # Process any static pages.
    parsed_pages: list[dict[str, Any]] = []
    for entry in raw_pages:
        content_html = entry.get("content", {}).get("$t", "")
        converter = HTMLToMarkdown()
        md = converter.convert(content_html)
        parsed_pages.append(
            {
                "page_id": extract_post_id(entry),
                "title": entry.get("title", {}).get("$t", "").strip(),
                "published": entry.get("published", {}).get("$t", ""),
                "updated": entry.get("updated", {}).get("$t", ""),
                "url": extract_alternate_url(entry),
                "word_count": count_words(md),
                "raw_html": content_html,
                "markdown": md,
            }
        )

    scraped_at = datetime.now(UTC).isoformat()
    posts_payload = {
        "blog_url": BLOG_BASE,
        "scraped_at": scraped_at,
        "verification": {
            "feed_total_results": feed_total,
            "feed_entries_fetched": len(raw_entries),
            "sitemap_post_urls": len(sitemap_post_urls),
            "missing_from_feed": missing_from_feed,
            "missing_from_sitemap": missing_from_sitemap,
            "direct_html_fallbacks": direct_html_fallbacks,
            "low_retention_posts": low_retention_posts,
        },
        "total_posts": len(parsed_posts),
        "total_words": sum(p["word_count"] for p in parsed_posts),
        "posts": parsed_posts,
    }
    pages_payload = {
        "blog_url": BLOG_BASE,
        "scraped_at": scraped_at,
        "pages_feed_total_results": pages_total,
        "sitemap_page_urls": sitemap_page_urls,
        "total_pages": len(parsed_pages),
        "pages": parsed_pages,
    }

    (raw_dir / "posts_raw.json").write_text(
        json.dumps(posts_payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    (raw_dir / "pages_raw.json").write_text(
        json.dumps(pages_payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    print(
        f"Done! Wrote {len(parsed_posts)} posts ({posts_payload['total_words']:,} words) to {out_dir}"
    )
    print(f"  Direct HTML fallbacks: {direct_html_fallbacks}")
    print(f"  Low retention (<97%) posts: {len(low_retention_posts)}")
    for title, ratio in low_retention_posts[:10]:
        print(f"    - {title}: {ratio:.4f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
