#!/usr/bin/env python3
"""Find which of an account's recent posts have quote posts.

Usage:
    ./quotefinder.py <account-url> [--limit 100] [--all] [--localtime]

Example:
    ./quotefinder.py https://scoat.es/@sean

Quote counts come from the public API's quotes_count field, added in
Mastodon 4.5. Listing who quoted a post needs an access token, so this
prints a link to the instance's own quotes page instead.
"""

import argparse
import sys
import textwrap
import urllib.error
import urllib.parse
from datetime import datetime, timezone

from mastodon import fetch_json, fetch_json_paged, parse_account_url, strip_html

PAGE_SIZE = 40
TEXT_LIMIT = 400


def fetch_statuses(api_base, account_id, limit):
    """Fetch up to limit of the account's own statuses, newest first, no boosts."""
    url = (f"{api_base}/accounts/{account_id}/statuses"
           f"?limit={PAGE_SIZE}&exclude_reblogs=true")
    statuses = []
    while url and len(statuses) < limit:
        page, url = fetch_json_paged(url)
        if not page:
            break
        statuses.extend(page)
    return statuses[:limit]


def format_time(created_at, localtime=False):
    when = datetime.fromisoformat(created_at.replace("Z", "+00:00"))
    if localtime:
        return when.astimezone().strftime("%Y-%m-%d %H:%M %Z")
    return when.astimezone(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")


def format_text(status):
    text = strip_html(status["content"])
    if not text:
        return "  (no text)"
    if len(text) > TEXT_LIMIT:
        text = text[:TEXT_LIMIT].rstrip() + "…"
    paragraphs = [textwrap.fill(p, width=76, initial_indent="  ",
                                subsequent_indent="  ")
                  for p in text.split("\n\n")]
    return "\n\n".join(paragraphs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url", help="URL of the account profile, e.g. https://scoat.es/@sean")
    parser.add_argument("--limit", type=int, default=100,
                        help="how many recent posts to examine (default: 100)")
    parser.add_argument("--all", action="store_true",
                        help="also list posts with no quotes")
    parser.add_argument("--localtime", action="store_true",
                        help="show timestamps in local time instead of UTC")
    args = parser.parse_args()

    instance, acct = parse_account_url(args.url)
    api_base = f"https://{instance}/api/v1"

    lookup = f"{api_base}/accounts/lookup?acct={urllib.parse.quote(acct)}"
    try:
        account = fetch_json(lookup)
    except urllib.error.HTTPError as e:
        if e.code == 404:
            raise ValueError(f"No account @{acct} on {instance}")
        raise

    statuses = fetch_statuses(api_base, account["id"], args.limit)
    if not statuses:
        print(f"@{account['acct']} on {instance} has no posts to examine.")
        return

    if not any("quotes_count" in s for s in statuses):
        print(f"{instance} does not report quotes_count; it predates "
              f"Mastodon 4.5, so quote counts are unavailable.", file=sys.stderr)
        sys.exit(1)

    quoted = [s for s in statuses if s.get("quotes_count", 0) > 0]

    print(f"@{account['acct']} on {instance} — {len(statuses)} posts examined, "
          f"{len(quoted)} with quotes")

    for status in (statuses if args.all else quoted):
        count = status.get("quotes_count", 0)
        plural = "quote" if count == 1 else "quotes"
        print()
        print(f"{format_time(status['created_at'], args.localtime)} · {count} {plural}")
        print(format_text(status))
        if count:
            print(f"  {status['url']}/quotes")
        else:
            print(f"  {status['url']}")


if __name__ == "__main__":
    try:
        main()
    except (urllib.error.HTTPError, urllib.error.URLError) as e:
        print(f"Error fetching data: {e}", file=sys.stderr)
        sys.exit(1)
    except ValueError as e:
        print(f"Error: {e}", file=sys.stderr)
        sys.exit(1)
