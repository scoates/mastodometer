#!/usr/bin/env python3
"""Estimate the potential reach of a Mastodon post.

Usage:
    ./mastodometer.py <status-url> [--overlap 0.6]

Example:
    ./mastodometer.py https://mastodon.social/@Gargron/110000000000000000
"""

import argparse
import sys
import urllib.error

from mastodon import fetch_json, parse_status_url


def estimate_reach(author_followers, booster_followers, overlap=0.6, decay_rate=0.95):
    """
    author_followers: follower count of the original poster
    booster_followers: list of follower counts of accounts that boosted
    overlap: 0 = no overlap, 1 = full overlap between audiences
    decay_rate: per-additional-boost diminishing returns multiplier
    """
    reach = author_followers
    decay = 1.0
    for b in booster_followers:
        reach += b * (1 - overlap) * decay
        decay *= decay_rate
    return int(reach)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("url", help="URL of the Mastodon status/post")
    parser.add_argument("--overlap", type=float, default=0.6,
                         help="audience overlap coefficient, 0-1 (default: 0.6)")
    parser.add_argument("--decay", type=float, default=0.95,
                         help="per-boost diminishing returns multiplier (default: 0.95)")
    args = parser.parse_args()

    instance, status_id = parse_status_url(args.url)
    api_base = f"https://{instance}/api/v1"

    status = fetch_json(f"{api_base}/statuses/{status_id}")
    author = status["account"]
    author_followers = author["followers_count"]

    reblogs_count = status.get("reblogs_count", 0)
    boosters = []
    if reblogs_count:
        boosters = fetch_json(f"{api_base}/statuses/{status_id}/reblogged_by")

    booster_followers = [b["followers_count"] for b in boosters]

    naive_upper_bound = author_followers + sum(booster_followers)
    estimated = estimate_reach(author_followers, booster_followers,
                                overlap=args.overlap, decay_rate=args.decay)

    print(f"Post by @{author['acct']} on {instance}")
    print(f"  Author followers:     {author_followers}")
    print(f"  Boosts:               {reblogs_count} (followers visible: {len(booster_followers)})")
    if boosters:
        top_boosters = sorted(boosters, key=lambda b: b["followers_count"], reverse=True)[:10]
        print("  Top boosters by followers:")
        width = max(len(f"{b['followers_count']:,}") for b in top_boosters)
        for b in top_boosters:
            count = f"{b['followers_count']:,}"
            print(f"    {count:>{width}}  @{b['acct']}")
    print()
    print(f"Naive upper bound:      {naive_upper_bound}")
    print(f"Estimated reach (overlap={args.overlap}): {estimated}")


if __name__ == "__main__":
    try:
        main()
    except (urllib.error.HTTPError, urllib.error.URLError) as e:
        print(f"Error fetching data: {e}", file=sys.stderr)
        sys.exit(1)
    except ValueError as e:
        print(f"Error: {e}", file=sys.stderr)
        sys.exit(1)
