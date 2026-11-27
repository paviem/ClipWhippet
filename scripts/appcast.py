#!/usr/bin/env python3
"""Adds (or replaces) one release in a Sparkle appcast. Used by scripts/release.sh."""
import argparse
import html
import re
from email.utils import formatdate
from pathlib import Path

GITHUB_ONLY = "<!-- github-only -->"

EMPTY = """<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>ClipWhippet</title>
    <link>https://paviem.github.io/ClipWhippet/appcast.xml</link>
    <description>ClipWhippet updates</description>
    <language>en</language>
  </channel>
</rss>
"""


def notes_html(path: str) -> str:
    """Turns simple Markdown ("- " bullets, "#" headings, paragraphs) into HTML."""
    if not path:
        return ""
    out, in_list = [], False
    # Anything after GITHUB_ONLY is for the release page only, such as first-install help.
    for line in Path(path).read_text().split(GITHUB_ONLY)[0].splitlines():
        line = line.rstrip()
        if line.startswith(("- ", "* ")):
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{html.escape(line[2:])}</li>")
            continue
        if in_list:
            out.append("</ul>")
            in_list = False
        if line.startswith("#"):
            out.append(f"<h3>{html.escape(line.lstrip('#').strip())}</h3>")
        elif line:
            out.append(f"<p>{html.escape(line)}</p>")
    if in_list:
        out.append("</ul>")
    return "\n".join(out)


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("appcast")
    p.add_argument("--version", required=True)
    p.add_argument("--build", required=True)
    p.add_argument("--url", required=True)
    p.add_argument("--length", required=True)
    p.add_argument("--signature", required=True)
    p.add_argument("--notes", default="")
    p.add_argument("--release-page", default="")
    p.add_argument("--minimum-system-version", default="26.0")
    a = p.parse_args()

    path = Path(a.appcast)
    path.parent.mkdir(parents=True, exist_ok=True)
    feed = path.read_text() if path.exists() else EMPTY

    # Drop an earlier item for the same version, so re-running a release replaces it.
    feed = re.sub(
        r"\s*<item>(?:(?!</item>).)*?<sparkle:shortVersionString>"
        + re.escape(a.version)
        + r"</sparkle:shortVersionString>.*?</item>",
        "",
        feed,
        flags=re.S,
    )

    body = notes_html(a.notes)
    description = f"\n      <description><![CDATA[\n{body}\n      ]]></description>" if body else ""
    link = f"\n      <sparkle:fullReleaseNotesLink>{html.escape(a.release_page)}</sparkle:fullReleaseNotesLink>" if a.release_page else ""
    item = f"""
    <item>
      <title>Version {html.escape(a.version)}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{html.escape(a.build)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(a.version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{html.escape(a.minimum_system_version)}</sparkle:minimumSystemVersion>{link}{description}
      <enclosure url="{html.escape(a.url)}" length="{html.escape(a.length)}" type="application/octet-stream" sparkle:edSignature="{html.escape(a.signature)}"/>
    </item>"""

    # Newest first: insert after the channel's header elements.
    marker = "<language>en</language>"
    if marker not in feed:
        raise SystemExit(f"{path}: can't find {marker}")
    feed = feed.replace(marker, marker + item, 1)
    path.write_text(feed)


if __name__ == "__main__":
    main()
