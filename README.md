# Mastodometer

A web app with two tools for public Mastodon data:

- **Reach** (`/reach?url=<post URL>`): estimates how many people a post reached, from the author's followers and the followers of each booster. Port of `mastodometer.py`.
- **Quotes** (`/quotes?url=<profile URL>`): lists an account's recent posts that have quote posts. Needs Mastodon 4.5 or later on the instance. Port of `quotefinder.py`.

Swift and Hummingbird, rendered with Elementary, run on AWS Lambda in ca-central-1 behind an API Gateway HTTP API, with one DynamoDB table.

## Opt-outs

| Signal on an account | Effect |
| --- | --- |
| `#nobot` or `#nobots` in the bio or a profile field value; `noindex: true` | Not processed. As the looked-up account, the request is refused. As a booster, it is left out of the estimate and the page shows only a count. |
| `indexable: false` or `discoverable: false` | Processed live, never written to long-term storage. |
| Missing or null fields | No opt-out. |

Seeing an opted-out account also deletes anything stored about it earlier.

## Limits

- 10 seconds of upstream work per request, 4 seconds per upstream call. Results cut short by the deadline are shown with a notice and not cached.
- Up to 4 pages of 80 boosters, and up to 200 recent posts for quotes.
- Results are cached for 10 minutes (reach) and 15 minutes (quotes). `overlap`, `decay`, `limit` and `all` are applied to the cached data, so changing them doesn't refetch.
- Per client IP, per 10-minute window: 60 lookups, of which 10 may miss the cache. Client IPs are stored only as an HMAC.
- API Gateway throttles all traffic to 5 requests per second (burst 10).

## Storage

One table, `pk`/`sk` string keys, TTL on `expiresAt`. Cache and rate-limit items expire. Long-term items (`ACCT#…`, `STATUS#…`) are documented in `Sources/MastodometerWeb/Archive.swift` and aren't read by any page yet.

## Develop

Swift 6.4.3 (`.swift-version`). Inside the nono sandbox, add `--disable-sandbox` to SwiftPM commands.

```
swift test
swift run MastodometerServer
```

The local server listens on `127.0.0.1:8080` (`HTTP_HOST`, `HTTP_PORT`) and uses an in-memory store unless `TABLE_NAME` is set. `LOG_LEVEL=debug` logs each upstream request, cache hit and rate-limit count.

Settings are environment variables, read in `Sources/MastodometerWeb/AppConfig.swift`.

## Deploy

Build needs the Static Linux SDK for the same Swift version:

```
swift sdk install https://download.swift.org/swift-6.4.3-release/static-sdk/swift-6.4.3-RELEASE/swift-6.4.3-RELEASE_static-linux-0.1.0.artifactbundle.tar.gz \
  --checksum 529e6982974de78793c8348c1459105a772f54b464a51edf074e5b9c4bfe7c73
```

`scripts/build-lambda.sh` writes `build/lambda.zip`, holding a static arm64 `bootstrap` for `provided.al2023`.

`scripts/deploy.sh <bucket> [stack]` runs `aws cloudformation package` and `deploy` on `deploy/template.yaml`. The bucket stores the uploaded zip and must be in ca-central-1. The first deploy needs `RATE_SALT` (16 or more characters) in the environment; later deploys keep the stack's value when it's unset.

The stack outputs the app's URL, table name and log group. The table has `DeletionPolicy: Retain`, so deleting the stack leaves it in place.
