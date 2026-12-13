"""Shared helpers for talking to a Mastodon instance's public API."""

import html
import json
import re
import urllib.request

USER_AGENT = "mastodometer/1.0"


def fetch_json(url):
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req) as resp:
        return json.load(resp)


def fetch_json_paged(url):
    """Fetch url, returning (data, next_url) from the Link header's rel="next"."""
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req) as resp:
        data = json.load(resp)
        link = resp.headers.get("Link", "")
    m = re.search(r'<([^>]+)>;\s*rel="next"', link)
    return data, (m.group(1) if m else None)


def parse_status_url(url):
    """Extract (instance, status_id) from a Mastodon status URL."""
    m = re.match(r"https?://([^/]+)/(?:@[^/]+|users/[^/]+)/(?:statuses/)?(\d+)/?$", url)
    if not m:
        raise ValueError(f"Could not parse status URL: {url}")
    return m.group(1), m.group(2)


def parse_account_url(url):
    """Extract (instance, acct) from a Mastodon profile URL.

    acct keeps the @domain suffix for accounts the instance only knows
    remotely, which is what /accounts/lookup wants.
    """
    m = re.match(r"https?://([^/]+)/(?:@|users/)([^/@]+(?:@[^/]+)?)/?$", url)
    if not m:
        raise ValueError(f"Could not parse account URL: {url}")
    return m.group(1), m.group(2)


def strip_html(content):
    """Turn a status's HTML content into plain text."""
    text = re.sub(r"(?i)<br\s*/?>", "\n", content)
    text = re.sub(r"(?i)</p>", "\n\n", text)
    text = re.sub(r"<[^>]+>", "", text)
    text = html.unescape(text)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()
