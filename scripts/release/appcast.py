#!/usr/bin/env python3
"""appcast.py — edit and validate Graph's Sparkle appcast (python3 stdlib only).

Run with `python3 -I scripts/release/appcast.py ...` (isolated mode).

The repo-root appcast.xml is the source of truth (one feed, two channels):
stable items carry no <sparkle:channel>, beta items carry
<sparkle:channel>beta</sparkle:channel>. Items are kept newest first and
sparkle:version (the build number) is a global, strictly increasing counter.

Subcommands:
  add               insert a new release item (refuses duplicates / non-increasing builds)
  validate          structural + content checks
  max-build         print the highest sparkle:version (0 when empty)
  latest            print the newest item per channel (channel<TAB>version<TAB>build<TAB>url)
  merge             union items from other appcast files (same build must be identical)
  notes             render release notes HTML (release-notes/<version>.md or git log)
  notes-md          release notes as markdown for CHANGELOG.md and the GitHub Release
  changelog         add (or --extract) a CHANGELOG.md entry
  verify-signature  verify a Sparkle EdDSA signature against a public key or a built app
  public-key        print the public key of a Sparkle private key file (generate_keys -x format)
"""

from __future__ import annotations

import argparse
import base64
import datetime as _dt
import email.utils
import hashlib
import html
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)


def S(tag: str) -> str:
    return "{%s}%s" % (SPARKLE_NS, tag)


CHANNELS = ("stable", "beta")
VERSION_RE = re.compile(r"^\d+\.\d+\.\d+(-beta\.\d+)?$")
MIN_OS_RE = re.compile(r"^\d+(\.\d+){0,2}$")
DEFAULT_APPCAST = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "appcast.xml")

STYLE_BLOCK = (
    "<style>:root { color-scheme: light dark; } "
    'body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif; '
    "font-size: 13px; line-height: 1.5; padding: 8px 16px; } "
    "h2 { font-size: 15px; margin: 14px 0 6px; } "
    "h3 { font-size: 14px; margin: 12px 0 6px; } "
    "h4 { font-size: 13px; margin: 10px 0 4px; } "
    "ul, ol { padding-left: 20px; margin: 4px 0; } li { margin: 3px 0; } "
    "code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; }</style>"
)


class AppcastError(Exception):
    pass


_LOCAL_HTTP_RE = re.compile(r"^http://(localhost|127\.0\.0\.1)(:\d+)?(/|$)")


def url_problem(url: str, base: str | None) -> str | None:
    """https everywhere; plain http only for a local test feed whose base URL
    is explicitly http://localhost or http://127.0.0.1."""
    base = base.rstrip("/") + "/" if base else None
    if url.startswith("https://"):
        pass
    elif _LOCAL_HTTP_RE.match(url) and base and _LOCAL_HTTP_RE.match(base):
        pass
    else:
        return f"enclosure url must be https: {url}"
    if base and not url.startswith(base):
        return f"enclosure url {url} is not under {base}"
    return None


# ---------------------------------------------------------------------------
# Load / save
# ---------------------------------------------------------------------------


def load(path: str) -> ET.ElementTree:
    parser = ET.XMLParser(target=ET.TreeBuilder(insert_comments=True))
    try:
        tree = ET.parse(path, parser=parser)
    except ET.ParseError as exc:
        raise AppcastError(f"{path}: not well-formed XML: {exc}") from exc
    except FileNotFoundError as exc:
        raise AppcastError(f"{path}: file not found") from exc
    root = tree.getroot()
    if root.tag != "rss":
        raise AppcastError(f"{path}: root element must be <rss>, got <{root.tag}>")
    if root.find("channel") is None:
        raise AppcastError(f"{path}: missing <channel>")
    return tree


def channel_el(tree: ET.ElementTree) -> ET.Element:
    ch = tree.getroot().find("channel")
    assert ch is not None
    return ch


def items(tree: ET.ElementTree) -> list[ET.Element]:
    return channel_el(tree).findall("item")


def serialize(tree: ET.ElementTree) -> str:
    """Pretty, deterministic serialization with CDATA descriptions and a
    guaranteed xmlns:sparkle declaration (ElementTree drops unused ones)."""
    root = tree.getroot()
    cdata: dict[str, str] = {}
    for i, desc in enumerate(root.iter("description")):
        if desc.text and "<" in desc.text:
            token = f"@@GRAPH_CDATA_{i}@@"
            cdata[token] = desc.text
            desc.text = token
    ET.indent(tree, space="  ")
    body = ET.tostring(root, encoding="unicode")
    for token, text in cdata.items():
        safe = text.replace("]]>", "]]]]><![CDATA[>")
        body = body.replace(token, "<![CDATA[" + safe + "]]>", 1)
    # restore the in-memory text so callers can keep using the tree
    for desc in root.iter("description"):
        if desc.text in cdata:
            desc.text = cdata[desc.text]
    if 'xmlns:sparkle="' not in body.split(">", 1)[0]:
        body = body.replace("<rss", f'<rss xmlns:sparkle="{SPARKLE_NS}"', 1)
    return '<?xml version="1.0" encoding="utf-8"?>\n' + body + "\n"


def save(tree: ET.ElementTree, path: str) -> None:
    text = serialize(tree)
    directory = os.path.dirname(os.path.abspath(path))
    fd, tmp = tempfile.mkstemp(prefix=".appcast.", suffix=".tmp", dir=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
        # re-parse what we are about to install
        load(tmp)
        if os.path.exists(path):
            os.chmod(tmp, os.stat(path).st_mode & 0o777)
        else:
            os.chmod(tmp, 0o644)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


# ---------------------------------------------------------------------------
# Item accessors
# ---------------------------------------------------------------------------


def item_build(item: ET.Element) -> str | None:
    el = item.find(S("version"))
    if el is not None and el.text and el.text.strip():
        return el.text.strip()
    enc = item.find("enclosure")
    if enc is not None:
        return enc.get(S("version"))
    return None


def item_short_version(item: ET.Element) -> str | None:
    el = item.find(S("shortVersionString"))
    if el is not None and el.text and el.text.strip():
        return el.text.strip()
    enc = item.find("enclosure")
    if enc is not None:
        return enc.get(S("shortVersionString"))
    return None


def item_channel(item: ET.Element) -> str:
    el = item.find(S("channel"))
    if el is None or not (el.text or "").strip():
        return "stable"
    return el.text.strip()


def build_int(value: str | None) -> int:
    if value is None or not re.fullmatch(r"\d+", value):
        raise AppcastError(f"sparkle:version must be a positive integer, got {value!r}")
    return int(value)


def max_build(tree: ET.ElementTree) -> int:
    best = 0
    for it in items(tree):
        b = item_build(it)
        if b is not None and re.fullmatch(r"\d+", b):
            best = max(best, int(b))
    return best


def item_fingerprint(item: ET.Element) -> tuple:
    enc = item.find("enclosure")
    return (
        item_build(item),
        item_short_version(item),
        item_channel(item),
        None if enc is None else enc.get("url"),
        None if enc is None else enc.get("length"),
        None if enc is None else enc.get(S("edSignature")),
    )


# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------


def decode_signature(sig: str) -> bytes:
    try:
        raw = base64.b64decode(sig, validate=True)
    except (ValueError, TypeError) as exc:
        raise AppcastError(f"sparkle:edSignature is not valid base64: {sig!r}") from exc
    if len(raw) != 64:
        raise AppcastError(f"sparkle:edSignature must decode to 64 bytes, got {len(raw)}")
    return raw


def validate_tree(tree: ET.ElementTree, raw_text: str, base_url: str | None) -> list[str]:
    """Returns a list of problems (empty == valid)."""
    problems: list[str] = []
    head = raw_text.split("<rss", 1)[-1].split(">", 1)[0]
    if f'xmlns:sparkle="{SPARKLE_NS}"' not in head:
        problems.append("<rss> must declare xmlns:sparkle")

    seen_builds: dict[int, int] = {}
    seen_versions: dict[str, int] = {}
    previous_build: int | None = None
    for idx, it in enumerate(items(tree), start=1):
        where = f"item #{idx}"
        try:
            b = build_int(item_build(it))
        except AppcastError as exc:
            problems.append(f"{where}: {exc}")
            continue
        where = f"item #{idx} (build {b})"
        if b in seen_builds:
            problems.append(f"{where}: duplicate sparkle:version (also item #{seen_builds[b]})")
        seen_builds[b] = idx
        if previous_build is not None and b >= previous_build:
            problems.append(f"{where}: items must be ordered newest first (build {b} after {previous_build})")
        previous_build = b

        sv = item_short_version(it)
        if not sv:
            problems.append(f"{where}: missing sparkle:shortVersionString")
        elif sv in seen_versions:
            problems.append(f"{where}: duplicate shortVersionString {sv} (also item #{seen_versions[sv]})")
        else:
            seen_versions[sv] = idx
            if not VERSION_RE.match(sv):
                problems.append(f"{where}: shortVersionString {sv!r} is not X.Y.Z or X.Y.Z-beta.N")

        ch = item_channel(it)
        if ch not in CHANNELS:
            problems.append(f"{where}: unknown sparkle:channel {ch!r}")
        if sv and ch == "beta" and "-beta." not in sv:
            problems.append(f"{where}: beta channel item has a non-beta version {sv}")
        if sv and ch == "stable" and "-beta." in sv:
            problems.append(f"{where}: beta version {sv} is missing <sparkle:channel>beta</sparkle:channel>")

        mos = it.find(S("minimumSystemVersion"))
        if mos is None or not MIN_OS_RE.match((mos.text or "").strip()):
            problems.append(f"{where}: missing or invalid sparkle:minimumSystemVersion")
        pub = it.find("pubDate")
        if pub is None or not (pub.text or "").strip():
            problems.append(f"{where}: missing pubDate")
        else:
            try:
                email.utils.parsedate_to_datetime(pub.text.strip())
            except (TypeError, ValueError):
                problems.append(f"{where}: pubDate {pub.text!r} is not RFC 2822")

        enc = it.find("enclosure")
        if enc is None:
            problems.append(f"{where}: missing <enclosure>")
            continue
        url = enc.get("url") or ""
        if not url:
            problems.append(f"{where}: enclosure has no url")
        elif url_problem(url, base_url):
            problems.append(f"{where}: {url_problem(url, base_url)}")
        length = enc.get("length") or ""
        if not re.fullmatch(r"[1-9]\d*", length):
            problems.append(f"{where}: enclosure length must be a positive integer, got {length!r}")
        sig = enc.get(S("edSignature")) or ""
        if not sig:
            problems.append(f"{where}: enclosure has no sparkle:edSignature")
        else:
            try:
                decode_signature(sig)
            except AppcastError as exc:
                problems.append(f"{where}: {exc}")
    return problems


# ---------------------------------------------------------------------------
# add
# ---------------------------------------------------------------------------


def min_system_version_from_app(app: str) -> str:
    plist_path = os.path.join(app, "Contents", "Info.plist")
    try:
        with open(plist_path, "rb") as fh:
            info = plistlib.load(fh)
    except FileNotFoundError as exc:
        raise AppcastError(f"{plist_path} not found") from exc
    value = info.get("LSMinimumSystemVersion")
    if not isinstance(value, str) or not MIN_OS_RE.match(value):
        raise AppcastError(f"{plist_path}: LSMinimumSystemVersion missing or invalid: {value!r}")
    return value


def rfc2822_now() -> str:
    return email.utils.format_datetime(_dt.datetime.now(_dt.timezone.utc).replace(microsecond=0))


def make_item(*, version: str, build: int, url: str, length: int, signature: str,
              min_os: str, channel: str, notes_html: str, pub_date: str) -> ET.Element:
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {version}"
    if channel == "beta":
        ET.SubElement(item, S("channel")).text = "beta"
    ET.SubElement(item, "pubDate").text = pub_date
    ET.SubElement(item, S("version")).text = str(build)
    ET.SubElement(item, S("shortVersionString")).text = version
    ET.SubElement(item, S("minimumSystemVersion")).text = min_os
    ET.SubElement(item, "description").text = notes_html.strip()
    enc = ET.SubElement(item, "enclosure")
    enc.set("url", url)
    enc.set("length", str(length))
    enc.set("type", "application/octet-stream")
    enc.set(S("edSignature"), signature)
    return item


def insert_newest_first(tree: ET.ElementTree, item: ET.Element) -> None:
    ch = channel_el(tree)
    children = list(ch)
    for pos, child in enumerate(children):
        if child.tag == "item":
            ch.insert(pos, item)
            return
    ch.append(item)


def cmd_add(args: argparse.Namespace) -> int:
    tree = load(args.appcast)
    version = args.version.strip()
    if not VERSION_RE.match(version):
        raise AppcastError(f"--version {version!r} must be X.Y.Z or X.Y.Z-beta.N")
    if (args.channel == "beta") != ("-beta." in version):
        raise AppcastError(f"--channel {args.channel} does not match version {version}")
    build = build_int(str(args.build))
    if not re.fullmatch(r"[1-9]\d*", str(args.length)):
        raise AppcastError(f"--length must be a positive integer, got {args.length!r}")
    sig = args.ed_signature.strip()
    if not sig:
        raise AppcastError("--ed-signature is empty — refusing to add an unsigned item")
    decode_signature(sig)
    url = args.url.strip()
    base = (args.base_url or "").rstrip("/")
    problem = url_problem(url, base or None)
    if problem:
        raise AppcastError(problem)

    if args.min_system_version:
        min_os = args.min_system_version
        if not MIN_OS_RE.match(min_os):
            raise AppcastError(f"--min-system-version {min_os!r} is invalid")
    elif args.app:
        min_os = min_system_version_from_app(args.app)
    else:
        raise AppcastError("pass --app (reads LSMinimumSystemVersion) or --min-system-version")

    pub_date = args.pub_date or rfc2822_now()
    try:
        email.utils.parsedate_to_datetime(pub_date)
    except (TypeError, ValueError) as exc:
        raise AppcastError(f"--pub-date {pub_date!r} is not RFC 2822") from exc

    if args.notes_html:
        with open(args.notes_html, encoding="utf-8") as fh:
            notes_html = fh.read()
    else:
        notes_html = STYLE_BLOCK + "<ul><li>Bug fixes and improvements.</li></ul>"

    for it in items(tree):
        if item_build(it) == str(build):
            raise AppcastError(f"build {build} is already in the appcast")
        if item_short_version(it) == version:
            raise AppcastError(f"version {version} is already in the appcast")
    current_max = max_build(tree)
    if build <= current_max:
        raise AppcastError(f"build {build} must be greater than the current max build {current_max}")

    if base:
        link = channel_el(tree).find("link")
        if link is not None:
            link.text = args.feed_url or base + "/appcast.xml"

    insert_newest_first(tree, make_item(
        version=version, build=build, url=url, length=int(args.length), signature=sig,
        min_os=min_os, channel=args.channel, notes_html=notes_html, pub_date=pub_date,
    ))
    save(tree, args.appcast)
    # validate the result before declaring success
    with open(args.appcast, encoding="utf-8") as fh:
        problems = validate_tree(load(args.appcast), fh.read(), base or None)
    if problems:
        raise AppcastError("appcast invalid after add:\n  " + "\n  ".join(problems))
    print(f"added {version} (build {build}, channel {args.channel}) to {args.appcast}", file=sys.stderr)
    return 0


# ---------------------------------------------------------------------------
# validate / max-build / latest / merge
# ---------------------------------------------------------------------------


def cmd_validate(args: argparse.Namespace) -> int:
    tree = load(args.appcast)
    with open(args.appcast, encoding="utf-8") as fh:
        raw = fh.read()
    base = args.base_url if args.base_url is not None else os.environ.get("GRAPH_DOWNLOAD_BASE_URL")
    if not base:
        print("warning: GRAPH_DOWNLOAD_BASE_URL not set; enclosure URL prefix not checked", file=sys.stderr)
    problems = validate_tree(tree, raw, base)
    if problems:
        print(f"{args.appcast}: INVALID", file=sys.stderr)
        for p in problems:
            print(f"  - {p}", file=sys.stderr)
        return 1
    if base:
        link = channel_el(tree).find("link")
        expected = args.feed_url or base.rstrip("/") + "/appcast.xml"
        if link is not None and (link.text or "").strip() != expected:
            print(f"warning: <link> is {link.text!r}, expected {expected!r}", file=sys.stderr)
    n = len(items(tree))
    print(f"{args.appcast}: valid ({n} item{'s' if n != 1 else ''}, max build {max_build(tree)})", file=sys.stderr)
    return 0


def cmd_max_build(args: argparse.Namespace) -> int:
    print(max_build(load(args.appcast)))
    return 0


def cmd_latest(args: argparse.Namespace) -> int:
    best: dict[str, ET.Element] = {}
    for it in items(load(args.appcast)):
        ch = item_channel(it)
        b = item_build(it)
        if b is None or not b.isdigit():
            continue
        if ch not in best or int(b) > int(item_build(best[ch]) or 0):
            best[ch] = it
    for ch in CHANNELS:
        if ch in best:
            it = best[ch]
            enc = it.find("enclosure")
            url = "" if enc is None else enc.get("url", "")
            print(f"{ch}\t{item_short_version(it)}\t{item_build(it)}\t{url}")
    return 0


def cmd_merge(args: argparse.Namespace) -> int:
    tree = load(args.appcast)
    have = {item_build(it): it for it in items(tree)}
    missing: list[ET.Element] = []
    for other_path in args.sources:
        for it in items(load(other_path)):
            b = item_build(it)
            if b in have:
                if item_fingerprint(have[b]) != item_fingerprint(it):
                    raise AppcastError(
                        f"build {b} differs between {args.appcast} and {other_path} — resolve by hand")
                continue
            have[b] = it
            missing.append(it)
    if not missing:
        print("merge: nothing to add", file=sys.stderr)
        return 0
    summary = ", ".join(f"{item_short_version(it)} ({item_build(it)})" for it in missing)
    if args.check:
        print(f"merge --check: items missing from {args.appcast}: {summary}", file=sys.stderr)
        return 3
    ch = channel_el(tree)
    for it in items(tree):
        ch.remove(it)
    for it in sorted(have.values(), key=lambda e: build_int(item_build(e)), reverse=True):
        ch.append(it)
    save(tree, args.appcast)
    print(f"merge: added {summary}", file=sys.stderr)
    return 0


# ---------------------------------------------------------------------------
# Release notes
# ---------------------------------------------------------------------------

_CODE_RE = re.compile(r"`([^`]+)`")
_LINK_RE = re.compile(r"\[([^\]]+)\]\(([^)\s]+)\)")
_BOLD_RE = re.compile(r"\*\*(.+?)\*\*")
_EM_RE = re.compile(r"(?<![\w*])[*_]([^*_]+)[*_](?![\w*])")


def inline_md(text: str) -> str:
    """Escape HTML, then render `code`, [links](url), **bold**, *em*."""
    stash: list[str] = []

    def keep(fragment: str) -> str:
        stash.append(fragment)
        return f"\x00{len(stash) - 1}\x00"

    text = _CODE_RE.sub(lambda m: keep("<code>" + html.escape(m.group(1), quote=False) + "</code>"), text)

    def link(m: re.Match) -> str:
        label, href = m.group(1), m.group(2)
        if not re.match(r"^(https?://|mailto:)", href):
            return keep(html.escape(label, quote=False))
        return keep(f'<a href="{html.escape(href, quote=True)}">{html.escape(label, quote=False)}</a>')

    text = _LINK_RE.sub(link, text)
    text = html.escape(text, quote=False)
    text = _BOLD_RE.sub(r"<strong>\1</strong>", text)
    text = _EM_RE.sub(r"<em>\1</em>", text)
    return re.sub(r"\x00(\d+)\x00", lambda m: stash[int(m.group(1))], text)


def markdown_to_html(md: str) -> str:
    out: list[str] = []
    para: list[str] = []
    list_kind: str | None = None

    def flush_para() -> None:
        if para:
            out.append("<p>" + inline_md(" ".join(para)) + "</p>")
            para.clear()

    def close_list() -> None:
        nonlocal list_kind
        if list_kind:
            out.append(f"</{list_kind}>")
            list_kind = None

    for raw in md.splitlines():
        line = raw.rstrip()
        stripped = line.strip()
        if not stripped:
            flush_para()
            close_list()
            continue
        if stripped.startswith("<!--"):
            continue
        m = re.match(r"^(#{1,6})\s+(.*)$", stripped)
        if m:
            flush_para()
            close_list()
            level = {1: 2, 2: 3}.get(len(m.group(1)), 4)
            out.append(f"<h{level}>{inline_md(m.group(2).strip())}</h{level}>")
            continue
        m = re.match(r"^[-*+]\s+(.*)$", stripped)
        n = re.match(r"^\d+[.)]\s+(.*)$", stripped)
        if m or n:
            flush_para()
            kind = "ul" if m else "ol"
            if list_kind != kind:
                close_list()
                out.append(f"<{kind}>")
                list_kind = kind
            out.append("<li>" + inline_md((m or n).group(1)) + "</li>")
            continue
        if list_kind and raw[:1] in (" ", "\t") and out and out[-1].endswith("</li>"):
            # continuation line of the previous bullet
            out[-1] = out[-1][: -len("</li>")] + " " + inline_md(stripped) + "</li>"
            continue
        close_list()
        para.append(stripped)
    flush_para()
    close_list()
    return "\n".join(out)


_CONVENTIONAL_RE = re.compile(r"^(?P<type>[a-zA-Z]+)(\([^)]*\))?(?P<bang>!)?:\s*(?P<rest>.+)$")


def git(repo: str, *argv: str) -> str:
    return subprocess.run(["git", "-C", repo, *argv], check=True, capture_output=True, text=True).stdout


def previous_tag(repo: str, version: str, ref: str = "HEAD") -> str | None:
    """Stable releases diff against the last stable tag (so a promotion lists
    every beta-tested change); betas diff against the nearest tag of any kind.
    The release's own tag (v<version>) is never its own base, so this also works
    after the tag exists (e.g. re-creating a GitHub Release)."""
    argv = ["describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", "--exclude", f"v{version}"]
    if "-beta." not in version:
        argv += ["--exclude", "v*-*"]
    try:
        return git(repo, *argv, ref).strip() or None
    except subprocess.CalledProcessError:
        return None


def git_log_notes(repo: str, version: str, limit: int = 40) -> str:
    prev = previous_tag(repo, version)
    rng = f"{prev}..HEAD" if prev else "HEAD"
    subjects = [s for s in git(repo, "log", "--no-merges", "--format=%s", rng).splitlines() if s.strip()]
    groups: dict[str, list[str]] = {"New": [], "Fixes": [], "Improvements": []}
    for subject in subjects:
        if _RELEASE_NOISE_RE.match(subject):
            continue
        m = _CONVENTIONAL_RE.match(subject)
        if m:
            kind = m.group("type").lower()
            text = m.group("rest").strip()
            section = "New" if kind == "feat" else "Fixes" if kind == "fix" else "Improvements"
        else:
            text, section = subject.strip(), "Improvements"
        text = text[:1].upper() + text[1:]
        groups[section].append(text)
    total = sum(len(v) for v in groups.values())
    if total == 0:
        return "<ul><li>Bug fixes and improvements.</li></ul>"
    parts: list[str] = []
    budget = limit
    for title, entries in groups.items():
        if not entries or budget <= 0:
            continue
        shown = entries[:budget]
        budget -= len(shown)
        parts.append(f"<h3>{title}</h3>")
        parts.append("<ul>" + "".join(f"<li>{inline_md(e)}</li>" for e in shown) + "</ul>")
    if total > limit:
        parts.append(f"<p>…and {total - limit} more changes.</p>")
    return "\n".join(parts)


def cmd_notes(args: argparse.Namespace) -> int:
    repo = args.repo
    md_path = os.path.join(args.notes_dir or os.path.join(repo, "release-notes"), f"{args.version}.md")
    if os.path.isfile(md_path):
        with open(md_path, encoding="utf-8") as fh:
            body = markdown_to_html(fh.read())
        source = md_path
    else:
        body = git_log_notes(repo, args.version)
        source = "git log"
    result = STYLE_BLOCK + "\n" + body + "\n"
    if args.out:
        with open(args.out, "w", encoding="utf-8") as fh:
            fh.write(result)
    else:
        sys.stdout.write(result)
    print(f"notes: rendered from {source}", file=sys.stderr)
    return 0


# ---------------------------------------------------------------------------
# Markdown notes (CHANGELOG.md + GitHub Release):
#   ### Breaking Changes / ### Features / ### Bug Fixes / ### Chore / ### Other Changes
#   - <description> (<short hash>)
# A hand-written release-notes/<version>.md always wins over the generated text.
# ---------------------------------------------------------------------------

# "release(patch): …" is the commit title that asks CI for a release.
_RELEASE_NOISE_RE = re.compile(r"^(chore\(release\)|release\((patch|minor|major)(-beta)?\)|docs: release notes)", re.I)
_BREAKING_FOOTER_RE = re.compile(r"^BREAKING[ -]CHANGE:", re.M)
_CHORE_TYPES = {"chore", "refactor", "perf", "style", "ci", "docs", "build", "test", "tests"}


def git_log_markdown(repo: str, version: str, ref: str = "HEAD") -> str:
    prev = previous_tag(repo, version, ref)
    rng = f"{prev}..{ref}" if prev else ref
    raw = git(repo, "log", "--no-merges", "--format=%h%x1f%s%x1f%b%x1e", rng)
    sections: dict[str, list[str]] = {
        "Breaking Changes": [], "Features": [], "Bug Fixes": [], "Chore": [], "Other Changes": [],
    }
    for record in raw.split("\x1e"):
        record = record.strip("\n")
        if not record.strip():
            continue
        short, subject, body = (record.split("\x1f") + ["", ""])[:3]
        subject = subject.strip()
        if not subject or _RELEASE_NOISE_RE.match(subject):
            continue
        m = _CONVENTIONAL_RE.match(subject)
        if m:
            kind = m.group("type").lower()
            text = m.group("rest").strip()
            text = text[:1].upper() + text[1:]
            if m.group("bang") or _BREAKING_FOOTER_RE.search(body or ""):
                section = "Breaking Changes"
            elif kind == "feat":
                section = "Features"
            elif kind == "fix":
                section = "Bug Fixes"
            elif kind in _CHORE_TYPES:
                section, text = "Chore", subject
            else:
                section, text = "Other Changes", subject
        else:
            section, text = "Other Changes", subject
        sections[section].append(f"- {text} ({short})")
    parts = [f"### {title}\n" + "\n".join(lines) for title, lines in sections.items() if lines]
    return "\n\n".join(parts) if parts else "### Changes\n- Bug fixes and improvements."


def notes_markdown(repo: str, version: str, ref: str = "HEAD", notes_dir: str | None = None) -> tuple[str, str]:
    md_path = os.path.join(notes_dir or os.path.join(repo, "release-notes"), f"{version}.md")
    if os.path.isfile(md_path):
        with open(md_path, encoding="utf-8") as fh:
            return fh.read().strip(), md_path
    return git_log_markdown(repo, version, ref), "git log"


def cmd_notes_md(args: argparse.Namespace) -> int:
    text, source = notes_markdown(args.repo, args.version, args.ref, args.notes_dir)
    text += "\n"
    if args.out:
        with open(args.out, "w", encoding="utf-8") as fh:
            fh.write(text)
    else:
        sys.stdout.write(text)
    print(f"notes-md: from {source}", file=sys.stderr)
    return 0


CHANGELOG_HEADER = """# Changelog

All notable changes to Graph are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
"""

_ENTRY_RE = re.compile(r"^## \[", re.M)


def changelog_insert(text: str, version: str, date: str, body: str) -> str:
    if re.search(rf"^## \[{re.escape(version)}\]", text, re.M):
        raise AppcastError(f"CHANGELOG already has an entry for {version}")
    # keep entries parseable: the body may not open its own level-1/2 sections
    body = re.sub(r"^#{1,2} ", "### ", body.strip(), flags=re.M)
    entry = f"## [{version}] - {date}\n\n{body}\n"
    if not text.strip():
        text = CHANGELOG_HEADER
    m = _ENTRY_RE.search(text)
    if m:
        return text[:m.start()] + entry + "\n" + text[m.start():]
    return text.rstrip("\n") + "\n\n" + entry


def changelog_entry(text: str, version: str) -> str | None:
    m = re.search(rf"^## \[{re.escape(version)}\][^\n]*\n", text, re.M)
    if not m:
        return None
    nxt = _ENTRY_RE.search(text, m.end())
    return text[m.end():nxt.start() if nxt else len(text)].strip()


def cmd_changelog(args: argparse.Namespace) -> int:
    text = ""
    if os.path.isfile(args.file):
        with open(args.file, encoding="utf-8") as fh:
            text = fh.read()
    if args.extract:
        entry = changelog_entry(text, args.version)
        if entry is None:
            raise AppcastError(f"{args.file} has no entry for {args.version}")
        sys.stdout.write(entry + "\n")
        return 0
    if not args.notes:
        raise AppcastError("--notes FILE is required (or use --extract)")
    with open(args.notes, encoding="utf-8") as fh:
        body = fh.read()
    date = args.date or _dt.date.today().isoformat()
    result = changelog_insert(text, args.version, date, body)
    with open(args.out or args.file, "w", encoding="utf-8") as fh:
        fh.write(result)
    print(f"changelog: added {args.version} ({date}) to {args.out or args.file}", file=sys.stderr)
    return 0


# ---------------------------------------------------------------------------
# Ed25519 (RFC 8032 reference arithmetic) — verifies Sparkle's EdDSA signature
# against the public key compiled into the app, catching a mismatched key
# before it ships (a wrong key makes every client reject the update).
# ---------------------------------------------------------------------------

_P = 2**255 - 19
_D = -121665 * pow(121666, _P - 2, _P) % _P
_Q = 2**252 + 27742317777372353535851937790883648493
_SQRT_M1 = pow(2, (_P - 1) // 4, _P)


def _add(A, B):
    a = (A[1] - A[0]) * (B[1] - B[0]) % _P
    b = (A[1] + A[0]) * (B[1] + B[0]) % _P
    c = 2 * A[3] * B[3] * _D % _P
    d = 2 * A[2] * B[2] % _P
    e, f, g, h = b - a, d - c, d + c, b + a
    return (e * f % _P, g * h % _P, f * g % _P, e * h % _P)


def _mul(s, P):
    Q = (0, 1, 1, 0)
    while s > 0:
        if s & 1:
            Q = _add(Q, P)
        P = _add(P, P)
        s >>= 1
    return Q


def _equal(A, B):
    return (A[0] * B[2] - B[0] * A[2]) % _P == 0 and (A[1] * B[2] - B[1] * A[2]) % _P == 0


def _recover_x(y, sign):
    if y >= _P:
        return None
    x2 = (y * y - 1) * pow(_D * y * y + 1, _P - 2, _P)
    if x2 == 0:
        return None if sign else 0
    x = pow(x2, (_P + 3) // 8, _P)
    if (x * x - x2) % _P != 0:
        x = x * _SQRT_M1 % _P
    if (x * x - x2) % _P != 0:
        return None
    if (x & 1) != sign:
        x = _P - x
    return x


_GY = 4 * pow(5, _P - 2, _P) % _P
_GX = _recover_x(_GY, 0)
_G = (_GX, _GY, 1, _GX * _GY % _P)


def _compress(P) -> bytes:
    zinv = pow(P[2], _P - 2, _P)
    x, y = P[0] * zinv % _P, P[1] * zinv % _P
    return int.to_bytes(y | ((x & 1) << 255), 32, "little")


def _decompress(s: bytes):
    if len(s) != 32:
        return None
    y = int.from_bytes(s, "little")
    sign = y >> 255
    y &= (1 << 255) - 1
    x = _recover_x(y, sign)
    return None if x is None else (x, y, 1, x * y % _P)


def ed25519_public_from_seed(seed: bytes) -> bytes:
    h = hashlib.sha512(seed).digest()
    a = int.from_bytes(h[:32], "little")
    a &= (1 << 254) - 8
    a |= 1 << 254
    return _compress(_mul(a, _G))


def ed25519_verify_stream(public: bytes, signature: bytes, chunks) -> bool:
    if len(public) != 32 or len(signature) != 64:
        return False
    A = _decompress(public)
    R = _decompress(signature[:32])
    if A is None or R is None:
        return False
    s = int.from_bytes(signature[32:], "little")
    if s >= _Q:
        return False
    hasher = hashlib.sha512(signature[:32] + public)
    for chunk in chunks:
        hasher.update(chunk)
    h = int.from_bytes(hasher.digest(), "little") % _Q
    return _equal(_mul(s, _G), _add(R, _mul(h, A)))


def _file_chunks(path: str, size: int = 1 << 20):
    with open(path, "rb") as fh:
        while True:
            chunk = fh.read(size)
            if not chunk:
                return
            yield chunk


def cmd_verify_signature(args: argparse.Namespace) -> int:
    if args.public_key:
        key_b64 = args.public_key
    elif args.app:
        with open(os.path.join(args.app, "Contents", "Info.plist"), "rb") as fh:
            key_b64 = plistlib.load(fh).get("SUPublicEDKey") or ""
        if not key_b64 or key_b64.startswith("$("):
            raise AppcastError(f"{args.app} has no SUPublicEDKey (build setting SPARKLE_PUBLIC_ED_KEY is empty?)")
    else:
        raise AppcastError("pass --public-key or --app")
    try:
        public = base64.b64decode(key_b64, validate=True)
    except (ValueError, TypeError) as exc:
        raise AppcastError(f"public key is not base64: {key_b64!r}") from exc
    if len(public) != 32:
        raise AppcastError(f"public key must decode to 32 bytes, got {len(public)}")
    signature = decode_signature(args.signature)
    if ed25519_verify_stream(public, signature, _file_chunks(args.file)):
        print(f"signature OK for {os.path.basename(args.file)} (public key {key_b64})", file=sys.stderr)
        return 0
    print(f"signature does NOT verify for {args.file} with public key {key_b64}", file=sys.stderr)
    return 1


def public_key_from_key_file(path: str) -> bytes:
    """Sparkle key files are base64: 32 bytes (seed, current format) or
    96 bytes (legacy: 64-byte private key followed by the 32-byte public key)."""
    with open(path, encoding="utf-8") as fh:
        text = "".join(fh.read().split())
    try:
        raw = base64.b64decode(text, validate=True)
    except (ValueError, TypeError) as exc:
        raise AppcastError(f"{path}: not a base64 Sparkle private key") from exc
    if len(raw) == 32:
        return ed25519_public_from_seed(raw)
    if len(raw) == 96:
        return raw[64:]
    raise AppcastError(f"{path}: unexpected key length {len(raw)} bytes (expected 32 or 96)")


def cmd_public_key(args: argparse.Namespace) -> int:
    print(base64.b64encode(public_key_from_key_file(args.key_file)).decode())
    return 0


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="appcast.py", description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--appcast", default=os.path.normpath(DEFAULT_APPCAST),
                   help="appcast file (default: repo-root appcast.xml)")
    sub = p.add_subparsers(dest="command", required=True)

    a = sub.add_parser("add", help="insert a release item (newest first)")
    a.add_argument("--version", required=True, help="X.Y.Z or X.Y.Z-beta.N")
    a.add_argument("--build", required=True, help="sparkle:version (CFBundleVersion)")
    a.add_argument("--url", required=True, help="public https URL of the DMG")
    a.add_argument("--length", required=True, help="DMG size in bytes")
    a.add_argument("--ed-signature", required=True, help="sparkle:edSignature from sign_update")
    a.add_argument("--channel", choices=CHANNELS, required=True)
    a.add_argument("--app", help="built .app; LSMinimumSystemVersion is read from it")
    a.add_argument("--min-system-version", help="override instead of --app")
    a.add_argument("--notes-html", help="file with the full description HTML (see `notes`)")
    a.add_argument("--pub-date", help="RFC 2822 date (default: now, UTC)")
    a.add_argument("--base-url", default=os.environ.get("GRAPH_DOWNLOAD_BASE_URL"),
                   help="require the URL under this base and set <link> (default: $GRAPH_DOWNLOAD_BASE_URL)")
    a.add_argument("--feed-url", default=None, help="URL written to <link> (default: <base-url>/appcast.xml)")
    a.set_defaults(func=cmd_add)

    v = sub.add_parser("validate", help="check structure and content")
    v.add_argument("--base-url", default=None,
                   help="required enclosure URL prefix (default: $GRAPH_DOWNLOAD_BASE_URL)")
    v.add_argument("--feed-url", default=None, help="expected <link> (default: <base-url>/appcast.xml)")
    v.set_defaults(func=cmd_validate)

    m = sub.add_parser("max-build", help="print the highest sparkle:version")
    m.set_defaults(func=cmd_max_build)

    lt = sub.add_parser("latest", help="newest item per channel: channel, version, build, url")
    lt.set_defaults(func=cmd_latest)

    mg = sub.add_parser("merge", help="union items from other appcast files")
    mg.add_argument("sources", nargs="+", help="appcast files to merge from")
    mg.add_argument("--check", action="store_true",
                    help="do not modify; exit 3 when sources have items missing here")
    mg.set_defaults(func=cmd_merge)

    n = sub.add_parser("notes", help="render release notes HTML")
    n.add_argument("--version", required=True)
    n.add_argument("--repo", default=os.path.normpath(os.path.join(os.path.dirname(DEFAULT_APPCAST))))
    n.add_argument("--notes-dir", help="directory with <version>.md (default: <repo>/release-notes)")
    n.add_argument("--out", help="write to file instead of stdout")
    n.set_defaults(func=cmd_notes)

    nm = sub.add_parser("notes-md", help="release notes as markdown (CHANGELOG / GitHub Release)")
    nm.add_argument("--version", required=True)
    nm.add_argument("--repo", default=os.path.normpath(os.path.join(os.path.dirname(DEFAULT_APPCAST))))
    nm.add_argument("--ref", default="HEAD", help="last commit of the release (default: HEAD)")
    nm.add_argument("--notes-dir", help="directory with <version>.md (default: <repo>/release-notes)")
    nm.add_argument("--out", help="write to file instead of stdout")
    nm.set_defaults(func=cmd_notes_md)

    cl = sub.add_parser("changelog", help="add (or --extract) a CHANGELOG.md entry")
    cl.add_argument("--file", default=os.path.normpath(os.path.join(os.path.dirname(DEFAULT_APPCAST), "CHANGELOG.md")))
    cl.add_argument("--version", required=True)
    cl.add_argument("--notes", help="markdown body for the entry (see notes-md)")
    cl.add_argument("--date", help="YYYY-MM-DD (default: today)")
    cl.add_argument("--out", help="write the result here instead of --file")
    cl.add_argument("--extract", action="store_true", help="print the entry for --version and exit")
    cl.set_defaults(func=cmd_changelog)

    vs = sub.add_parser("verify-signature", help="verify a Sparkle EdDSA signature")
    vs.add_argument("--file", required=True)
    vs.add_argument("--signature", required=True)
    g = vs.add_mutually_exclusive_group(required=True)
    g.add_argument("--public-key", help="base64 Ed25519 public key")
    g.add_argument("--app", help="built .app; SUPublicEDKey is read from its Info.plist")
    vs.set_defaults(func=cmd_verify_signature)

    pk = sub.add_parser("public-key", help="public key of a Sparkle private key file")
    pk.add_argument("--key-file", required=True)
    pk.set_defaults(func=cmd_public_key)
    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        return args.func(args)
    except AppcastError as exc:
        print(f"appcast.py: error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
