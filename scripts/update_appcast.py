#!/usr/bin/env python3
"""Adds one release to the Sparkle appcast (newest first). Standard library only.

Usage:
  scripts/update_appcast.py --appcast site/appcast.xml --version 0.2.0 --build 57 \
      --url https://github.com/llkkenans/deskmates/releases/download/v0.2.0/Deskmates-0.2.0.dmg \
      --length 4567890 --signature <EdDSA signature from sign_update -p> \
      [--notes-url https://github.com/llkkenans/deskmates/releases/tag/v0.2.0] [--min-os 14.0]

Re-running with a build number that is already listed replaces that item, so a failed
release can be retried.
"""
import argparse
import email.utils
import html
import re
import sys
import time

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"

EMPTY = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="{SPARKLE_NS}">
  <channel>
    <title>Deskmates</title>
    <link>https://llkkenans.github.io/deskmates/appcast.xml</link>
    <description>Deskmates updates</description>
    <language>en</language>
  </channel>
</rss>
"""


def item_xml(a: argparse.Namespace) -> str:
    esc = lambda s: html.escape(str(s), quote=True)
    notes = ""
    if a.notes_url:
        notes = f"\n      <sparkle:fullReleaseNotesLink>{esc(a.notes_url)}</sparkle:fullReleaseNotesLink>"
    return f"""    <item>
      <title>Version {esc(a.version)}</title>
      <pubDate>{email.utils.formatdate(a.date or time.time(), usegmt=True)}</pubDate>
      <sparkle:version>{esc(a.build)}</sparkle:version>
      <sparkle:shortVersionString>{esc(a.version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{esc(a.min_os)}</sparkle:minimumSystemVersion>{notes}
      <description><![CDATA[<p>Deskmates {esc(a.version)} is ready. See the full notes on GitHub.</p>]]></description>
      <enclosure url="{esc(a.url)}" length="{int(a.length)}" type="application/octet-stream"
                 sparkle:edSignature="{esc(a.signature)}"/>
    </item>
"""


def add(text: str, a: argparse.Namespace) -> str:
    if "<channel>" not in text:
        raise ValueError("appcast has no <channel>")
    # Drop an existing item with the same build number (retrying a release).
    pattern = re.compile(r"[ \t]*<item>(?:(?!</item>).)*?<sparkle:version>"
                         + re.escape(str(a.build)) + r"</sparkle:version>.*?</item>\n?", re.S)
    text = pattern.sub("", text)
    first_item = text.find("<item>")
    if first_item == -1:
        at = text.index("</channel>")
        line_start = text.rfind("\n", 0, at) + 1
    else:
        line_start = text.rfind("\n", 0, first_item) + 1
    return text[:line_start] + item_xml(a) + text[line_start:]


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--appcast", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--build", required=True, type=int)
    p.add_argument("--url", required=True)
    p.add_argument("--length", required=True, type=int)
    p.add_argument("--signature", required=True)
    p.add_argument("--notes-url")
    p.add_argument("--min-os", default="14.0")
    p.add_argument("--date", type=float, help=argparse.SUPPRESS)  # tests
    a = p.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9+/=]{40,120}", a.signature):
        print("signature does not look like an EdDSA signature", file=sys.stderr)
        return 1
    try:
        with open(a.appcast, encoding="utf-8") as f:
            text = f.read()
    except FileNotFoundError:
        text = EMPTY
    with open(a.appcast, "w", encoding="utf-8") as f:
        f.write(add(text, a))
    print(f"appcast: added {a.version} ({a.build})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
