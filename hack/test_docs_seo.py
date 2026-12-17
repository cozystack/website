#!/usr/bin/env python3
"""Check built docs URLs and production or preview indexing policy.

Usage: python3 hack/test_docs_seo.py PUBLIC_DIR --latest v1.6
Run after Hugo and mirror_latest.sh. Uses only the Python standard library.
"""

import argparse
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import unittest
from urllib.parse import unquote, urljoin, urlsplit
import xml.etree.ElementTree as ET


class Head(HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.canonical = []
        self.robots = []
        self.refresh = []
        self.links = []
        self.languages = {}
        self.og_urls = []
        self.formats = {}
        self.ids = set()
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if attrs.get("id"):
            self.ids.add(attrs["id"])
        if tag == "link" and attrs.get("rel") == "canonical":
            self.canonical.append(attrs.get("href"))
        if tag == "meta" and attrs.get("name", "").lower() == "robots":
            self.robots.append(attrs.get("content"))
        if tag == "meta" and attrs.get("http-equiv", "").lower() == "refresh":
            self.refresh.append(attrs.get("content"))
        if tag == "a" and attrs.get("href"):
            self.links.append(attrs["href"])
        if tag == "link" and attrs.get("hreflang"):
            self.languages[attrs["hreflang"]] = attrs.get("href")
        if tag == "meta" and attrs.get("property") == "og:url":
            self.og_urls.append(attrs.get("content"))
        if tag == "link" and attrs.get("rel") == "alternate" and attrs.get("type"):
            self.formats[attrs["type"]] = attrs.get("href")


class BuiltSiteTests(unittest.TestCase):
    public = None
    latest = None
    environment = "production"
    base_url = "https://cozystack.io/"

    def head(self, path):
        return Head((self.public / path).read_text())

    def test_current_docs_canonical(self):
        count = 0
        for source in (self.public / "docs" / self.latest).rglob("*.html"):
            relative = source.relative_to(self.public / "docs" / self.latest)
            original = Head(source.read_text())
            if original.refresh:
                continue
            count += 1
            for version in (self.latest, "", self.latest.split(".")[0]):
                with self.subTest(page=str(relative), version=version):
                    page = self.head(Path("docs") / version / relative)
                    if self.environment == "preview":
                        self.assertEqual(page.canonical, [])
                        self.assertEqual(page.robots, ["noindex, nofollow"])
                        continue
                    self.assertEqual(len(page.canonical), 1)
                    self.assertEqual(page.canonical, [urljoin(self.base_url, "docs/" + str(relative).removesuffix("index.html"))])
                    self.assertEqual(page.canonical, original.canonical)
                    self.assertEqual(page.robots, ["index, follow"])
                    if version != self.latest:
                        self.assertEqual(page.og_urls, page.canonical)
                        for url in page.formats.values():
                            self.assertNotIn(f"/docs/{self.latest}/", urlsplit(url).path)
        self.assertGreater(count, 0)

    def test_archive_robots(self):
        count = 0
        for version in (self.public / "docs").iterdir():
            if not re.fullmatch(r"v[0-9]+(?:\.[0-9]+)?", version.name) or version.name in (self.latest, self.latest.split(".")[0]):
                continue
            for source in version.rglob("*.html"):
                page = Head(source.read_text())
                if page.refresh:
                    continue
                count += 1
                with self.subTest(page=str(source.relative_to(self.public))):
                    self.assertEqual(page.robots, ["noindex, nofollow" if self.environment == "preview" else "noindex, follow"])
                    self.assertEqual(page.canonical, [])
        self.assertGreater(count, 0)

    def test_sitemap_matches_canonical(self):
        count = 0
        latest_count = 0
        sitemap_count = 0
        ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9"}
        for sitemap in self.public.rglob("sitemap.xml"):
            sitemap_count += 1
            root = ET.parse(sitemap).getroot()
            urls = [loc.text for loc in root.findall("s:url/s:loc", ns)]
            self.assertEqual(len(urls), len(set(urls)))
            if self.environment == "preview":
                self.assertEqual(urls, [], str(sitemap))
                continue
            for url in urls:
                count += 1
                latest_count += "/docs/" in url and not re.search(r"/docs/(?:v[0-9]+|versions|next)(?:[./])", url)
                self.assertTrue(url.startswith(self.base_url), url)
                path = unquote(url.removeprefix(self.base_url))
                with self.subTest(url=url):
                    page = self.head(Path(path) / "index.html")
                    self.assertEqual(page.canonical, [url])
                    self.assertEqual(page.robots, ["index, follow"])
        self.assertGreater(sitemap_count, 0)
        if self.environment == "production":
            self.assertGreater(count, 0)
            self.assertGreater(latest_count, 0)

    def site_file(self, url):
        """The built file behind a URL of this site, or None for other sites."""
        if not url.startswith(self.base_url):
            return None
        path = unquote(urlsplit(url).path)[len(urlsplit(self.base_url).path):]
        return self.public / (path + "index.html" if path.endswith("/") or not path else path)

    def test_stable_markdown_links(self):
        major = self.latest.split(".")[0]
        numbered = (f"({urlsplit(self.base_url).path}docs/{self.latest}/", f"{self.base_url}docs/{self.latest}/")
        count = 0
        for file in (self.public / "docs").rglob("index.md"):
            top = file.relative_to(self.public / "docs").parts[0]
            if re.fullmatch(r"v[0-9]+(?:\.[0-9]+)?|next", top) and top != major:
                continue
            count += 1
            text = file.read_text()
            with self.subTest(page=str(file.relative_to(self.public))):
                for link in numbered:
                    self.assertNotIn(link, text)
        self.assertGreater(count, 0)

    def test_archived_docs_have_no_markdown(self):
        # Their HTML is noindex, which an index.md cannot say (hugo.yaml cascade).
        for version in (self.public / "docs").iterdir():
            if (re.fullmatch(r"v[0-9]+(?:\.[0-9]+)?", version.name)
                    and version.name not in (self.latest, self.latest.split(".")[0])):
                with self.subTest(version=version.name):
                    self.assertEqual([str(p) for p in version.rglob("index.md")], [])

    def test_llms_txt(self):
        listed = set()
        for url in re.findall(r"\]\((https?://[^)\s]+)\)", (self.public / "llms.txt").read_text()):
            file = self.site_file(url)
            if file is None:
                continue
            listed.add(urlsplit(url).path.removesuffix("index.md"))
            with self.subTest(url=url):
                self.assertTrue(file.is_file(), file)
        self.assertGreater(len(listed), 0)
        if self.environment != "production":
            return
        ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9"}
        root = ET.parse(self.public / "en/sitemap.xml").getroot()
        for url in (loc.text for loc in root.findall("s:url/s:loc", ns)):
            path = urlsplit(url).path
            if not path.startswith(urlsplit(self.base_url).path + "blog/"):
                with self.subTest(url=url):
                    self.assertIn(path, listed)

    def test_feeds_have_no_markdown_fences(self):
        # render-codeblock.rss.xml: without it feeds use the Markdown code block hook.
        feeds = list(self.public.rglob("index.xml"))
        for file in feeds:
            with self.subTest(feed=str(file.relative_to(self.public))):
                self.assertNotIn("```", file.read_text())
        self.assertGreater(len(feeds), 0)

    def test_markdown_alternates(self):
        count = 0
        for file in self.public.rglob("*.html"):
            text = file.read_text()
            url = Head(text.split("</head>", 1)[0]).formats.get("text/markdown")
            if not url:
                continue
            count += 1
            with self.subTest(page=str(file.relative_to(self.public))):
                target = self.site_file(urljoin(self.base_url, url))
                # Beside its page: a moved page (the /docs/versions/ landing) must not
                # point at whatever now sits at its old URL. Legacy URLs are copies
                # of their target page and keep its Markdown.
                if "data-docs-legacy-url" not in text:
                    self.assertEqual(target, file.with_name("index.md"), url)
                self.assertTrue(target.is_file(), url)
        self.assertGreater(count, 0)

    def test_legacy_urls(self):
        registry = Path(__file__).resolve().parents[1] / "data/docs-legacy-urls.json"
        mapping = json.loads(registry.read_text())
        self.assertTrue(mapping)
        for old, target in mapping.items():
            with self.subTest(url=old):
                page = self.head(Path(old.lstrip("/")) / "index.html")
                destination = self.head(Path(target.lstrip("/")) / "index.html")
                self.assertFalse(page.refresh)
                self.assertFalse(destination.refresh)
                self.assertEqual(page.canonical, destination.canonical)
                self.assertEqual(page.robots, destination.robots)
                self.assertEqual(page.og_urls, destination.og_urls)

    def test_preview_docs_are_noindex(self):
        if self.environment != "preview":
            self.assertFalse((self.public / "docs/next").exists(), "next/ must not be published")
            return
        self.assertTrue((self.public / "docs/next/index.html").is_file(), "preview must build next/")
        roots = [self.public / "docs"] + [
            path / "docs" for path in self.public.iterdir()
            if path.is_dir() and (path / "docs").is_dir()
        ]
        count = 0
        for docs in roots:
            for file in docs.rglob("*.html"):
                page = Head(file.read_text())
                if page.refresh:
                    continue
                count += 1
                with self.subTest(page=str(file.relative_to(self.public))):
                    self.assertEqual(page.robots, ["noindex, nofollow"])
                    self.assertEqual(page.canonical, [])
        self.assertGreater(count, 0)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("public", type=Path)
    parser.add_argument("--latest", required=True)
    parser.add_argument("--environment", choices=("production", "preview"), default="production")
    parser.add_argument("--base-url", default="https://cozystack.io/")
    args, remaining = parser.parse_known_args()
    BuiltSiteTests.public = args.public.resolve()
    BuiltSiteTests.latest = args.latest
    BuiltSiteTests.environment = args.environment
    BuiltSiteTests.base_url = args.base_url.rstrip("/") + "/"
    unittest.main(argv=[__file__, *remaining])
