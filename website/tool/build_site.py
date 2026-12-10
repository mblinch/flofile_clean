#!/usr/bin/env python3
"""Build every page of the FloFile Captions website.

One shared header and footer live here. Page bodies come from:
  - website/src/*.html   (home, pricing, download, contact, about)
  - website/legal/*.md   (terms, refunds, privacy)

Run after editing any of those:
    python3 website/tool/build_site.py

Screenshots: drop PNG/JPG/WebP files into website/images/screens/ and
rebuild. They appear on the home page in file-name order. A file named
"01-pick-players.png" gets the caption "Pick players".
"""

from __future__ import annotations

import re
from pathlib import Path

import markdown
from markdown.extensions.tables import TableExtension

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"
LEGAL = ROOT / "legal"
SCREENS = ROOT / "images" / "screens"
DOMAIN = "flofilecaptions.com"
SUPPORT_EMAIL = "dev@flofilecaptions.com"
CSS_VERSION = "appwin-1"

PAGES = {
    "index": {
        "out": "index.html",
        "title": "FloFile Captions — photo captions for sports photographers",
        "description": "FloFile Captions writes your sports photo captions. Pick the players, pick the action, and the caption is written into the photo, ready to send.",
        "canonical": f"https://{DOMAIN}/",
        "main_class": "",
        "scripts": ["/js/hero-demo.js"],
    },
    "pricing": {
        "out": "pricing.html",
        "title": "Pricing — FloFile Captions",
        "description": "FloFile Captions costs US$12 a month or US$100 a year. One plan, every feature, 14-day refund.",
        "canonical": f"https://{DOMAIN}/pricing",
        "main_class": "section",
        "scripts": ["https://cdn.paddle.com/paddle/v2/paddle.js", "/js/paddle-checkout.js"],
    },
    "download": {
        "out": "download.html",
        "title": "Download — FloFile Captions",
        "description": "Download FloFile Captions for Mac.",
        "canonical": f"https://{DOMAIN}/download.html",
        "main_class": "section",
        "scripts": [
            "https://www.gstatic.com/firebasejs/10.14.1/firebase-app-compat.js",
            "https://www.gstatic.com/firebasejs/10.14.1/firebase-auth-compat.js",
            "/js/firebase-config.js",
            "/js/download-auth.js",
        ],
    },
    "contact": {
        "out": "contact.html",
        "title": "Contact — FloFile Captions",
        "description": "Contact FloFile Captions support.",
        "canonical": f"https://{DOMAIN}/contact.html",
        "main_class": "section",
    },
    "about": {
        "out": "about.html",
        "title": "About — FloFile Captions",
        "description": "FloFile Captions is caption software for sports photographers.",
        "canonical": f"https://{DOMAIN}/about.html",
        "main_class": "section",
    },
}

LEGAL_PAGES = {
    "terms": {
        "out": "terms.html",
        "title": "Terms of Service — FloFile Captions",
        "description": "Terms of Service for FloFile Captions, including subscriptions, licences, and use of the Service.",
        "canonical": f"https://{DOMAIN}/terms",
    },
    "refunds": {
        "out": "refunds.html",
        "title": "Refund Policy — FloFile Captions",
        "description": "Refund Policy for FloFile Captions. Full refund within 14 days of any purchase, for any reason.",
        "canonical": f"https://{DOMAIN}/refunds",
    },
    "privacy": {
        "out": "privacy.html",
        "title": "Privacy Notice — FloFile Captions",
        "description": "Privacy Notice for FloFile Captions: what personal information we collect, why, and how to contact us.",
        "canonical": f"https://{DOMAIN}/privacy",
    },
}

ORG_JSON_LD = """  <script type="application/ld+json">
  {
    "@context": "https://schema.org",
    "@type": "Organization",
    "name": "1001746423 Ontario Inc.",
    "alternateName": "FloFile",
    "url": "https://flofilecaptions.com",
    "email": "%s",
    "brand": { "@type": "Brand", "name": "FloFile Captions" },
    "address": {
      "@type": "PostalAddress",
      "addressLocality": "Toronto",
      "addressRegion": "ON",
      "addressCountry": "CA"
    }
  }
  </script>
""" % SUPPORT_EMAIL


def shell(meta: dict, body: str, *, key: str) -> str:
    main_class = meta.get("main_class", "section")
    main_attr = f' class="{main_class}"' if main_class else ""
    scripts = "".join(
        f'  <script src="{src}"></script>\n' for src in meta.get("scripts", [])
    )
    json_ld = ORG_JSON_LD if key == "index" else ""

    def nav(href: str, label: str, page: str) -> str:
        current = ' aria-current="page"' if page == key else ""
        return f'<a href="{href}"{current}>{label}</a>'

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{meta["title"]}</title>
  <meta name="description" content="{meta["description"]}">
  <meta name="theme-color" content="#06080B">
  <link rel="canonical" href="{meta["canonical"]}">
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="FloFile Captions">
  <meta property="og:title" content="{meta["title"]}">
  <meta property="og:description" content="{meta["description"]}">
  <meta property="og:url" content="{meta["canonical"]}">
  <meta property="og:image" content="https://{DOMAIN}/images/og-default.svg">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content="{meta["title"]}">
  <meta name="twitter:description" content="{meta["description"]}">
  <meta name="twitter:image" content="https://{DOMAIN}/images/og-default.svg">
  <link rel="icon" href="/favicon.svg" type="image/svg+xml">
  <link rel="icon" href="/favicon.ico" sizes="any">
  <link rel="apple-touch-icon" href="/apple-touch-icon.png">
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&family=Inter+Tight:wght@600;700&family=JetBrains+Mono:wght@500&display=swap" rel="stylesheet">
  <link rel="stylesheet" href="/css/styles.css?v={CSS_VERSION}">
{json_ld}</head>
<body>
  <a class="skip-link" href="#main">Skip to content</a>
  <div class="page-bg">
    <header class="site-header">
      <div class="wrap header-inner">
        <a class="brand" href="/">
          <img class="brand-logo" src="/images/logo-rocket.png" alt="" width="32" height="32">
          FloFile Captions
        </a>
        <button class="nav-toggle" type="button" aria-expanded="false" aria-controls="site-nav">Menu</button>
        <nav id="site-nav" class="nav" aria-label="Primary">
          <a href="/#features">Features</a>
          {nav("/pricing", "Pricing", "pricing")}
          {nav("/contact.html", "Contact", "contact")}
          <a class="nav-cta" href="/download.html">Download</a>
        </nav>
      </div>
    </header>

    <main id="main"{main_attr}>
{body.rstrip()}
    </main>

    <footer class="site-footer">
      <div class="wrap footer-stack">
        <div class="footer-inner">
          <div class="footer-brand">
            FloFile Captions
            <span>Photo captions for sports photographers.</span>
          </div>
          <nav class="footer-nav" aria-label="Footer">
            <a href="/pricing">Pricing</a>
            <a href="/about.html">About</a>
            <a href="/terms">Terms of Service</a>
            <a href="/refunds">Refund Policy</a>
            <a href="/privacy">Privacy Notice</a>
            <a href="/contact.html">Contact</a>
          </nav>
        </div>
        <p class="footer-support">Support: <a href="mailto:{SUPPORT_EMAIL}">{SUPPORT_EMAIL}</a></p>
        <p class="footer-legal">© <span class="footer-year">2026</span> 1001746423 Ontario Inc., operating as FloFile</p>
      </div>
    </footer>
  </div>
  <script src="/js/main.js"></script>
{scripts}</body>
</html>
"""


def screens_section() -> str:
    """Home-page gallery, built from whatever is in images/screens/."""
    if not SCREENS.is_dir():
        return ""
    files = sorted(
        p for p in SCREENS.iterdir()
        if p.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}
    )
    if not files:
        return ""
    figures = []
    for p in files:
        label = re.sub(r"^\d+[-_ ]*", "", p.stem).replace("-", " ").replace("_", " ")
        label = label[:1].upper() + label[1:]
        figures.append(
            f"""            <figure class="screen">
              <img src="/images/screens/{p.name}" alt="FloFile Captions: {label}" loading="lazy">
              <figcaption>{label}</figcaption>
            </figure>"""
        )
    return """      <section id="screens" class="section">
        <div class="wrap">
          <div class="section-head">
            <h2>What it looks like</h2>
          </div>
          <div class="screens">
%s
          </div>
        </div>
      </section>
""" % "\n".join(figures)


def enhance_links(html: str) -> str:
    """Open external links in a new tab; leave relative/mailto alone."""

    def repl(match: re.Match[str]) -> str:
        tag, href = match.group(0), match.group(1)
        if href.startswith(("http://", "https://")) and DOMAIN not in href:
            tag = tag[:-1] + ' target="_blank" rel="noopener noreferrer">'
        return tag

    return re.sub(r'<a\s+[^>]*href="([^"]+)"[^>]*>', repl, html)


def build_legal(key: str, meta: dict) -> None:
    raw = (LEGAL / f"{key}.md").read_text(encoding="utf-8")
    leftover = re.findall(r"\[[^\]\n]*\](?!\()", raw)
    if leftover:
        raise SystemExit(f"{key}.md still has placeholders: {leftover}")
    body = markdown.markdown(
        raw, extensions=["extra", TableExtension()], output_format="html5"
    )
    body = enhance_links(body)
    body = body.replace("<table>", '<div class="table-scroll"><table>').replace(
        "</table>", "</table></div>"
    )
    indented = "\n".join(("        " + ln if ln else "") for ln in body.splitlines())
    article = f'      <article class="wrap prose legal-prose">\n{indented}\n      </article>'
    (ROOT / meta["out"]).write_text(shell(meta, article, key=key), encoding="utf-8")
    print(f"Wrote {meta['out']}")


def main() -> None:
    for key, meta in PAGES.items():
        body = (SRC / f"{key}.html").read_text(encoding="utf-8")
        body = body.replace("{{SCREENS}}", screens_section())
        body = body.replace("{{SUPPORT_EMAIL}}", SUPPORT_EMAIL)
        (ROOT / meta["out"]).write_text(shell(meta, body, key=key), encoding="utf-8")
        print(f"Wrote {meta['out']}")
    for key, meta in LEGAL_PAGES.items():
        build_legal(key, meta)


if __name__ == "__main__":
    main()
