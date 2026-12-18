# Mastodometer

A web app with two tools for public Mastodon data:

- **Reach** (`/reach/<post URL without https://>`): estimates how many people a post reached, from the author's followers and the followers of each booster. Port of `mastodometer.py`.
- **Popular posts** (`/popular/<profile URL without https://>`): an account's recent posts, without boosts of other people's posts, sorted by favourites, boosts or date. The 25 at the top of the order are listed, or all of them with `all=1`. Each links to its reach estimate.

The forms submit `?url=`, which redirects (301) to the path form, leaving out options set to their defaults. URLs with `%`, `?` or `#` stay in `?url=` form. A URL without a scheme gets `https://`. HEAD requests are answered as GET without the body.

The reach page shows the post's text with its links (other formatting is dropped, and only https links are kept), behind its content warning if it has one, and its quote count, on instances running Mastodon 4.5 or later. Quotes aren't part of the estimate. If the username in the URL doesn't match the post's author, which happens when an ID is cut short, the lookup is refused.

Attachments are listed by kind and alt text, with a link to the file. Each preview image sits inside a closed `<details>` element with `loading="lazy"`, so the visitor's browser fetches it from the instance's media host only when they open "Load preview". The content security policy allows `img-src https:` for this; everything else is limited to the page itself.

Swift and Hummingbird, rendered with Elementary, run on AWS Lambda in ca-central-1 behind an API Gateway HTTP API, with one DynamoDB table.

## Opt-outs

| Signal on an account | Effect |
| --- | --- |
| `#nobot` or `#nobots` in the bio or a profile field value; `noindex: true` | Not processed. As the post's author or the looked-up account, the request is refused. As a booster, it is left out of the estimate and the page shows only a count. |
| `indexable: false` or `discoverable: false` | Processed live, never written to long-term storage. |
| Missing or null fields | No opt-out. |

Seeing an opted-out account also deletes anything stored about it earlier.

## Limits

- 10 seconds of upstream work per request, 4 seconds per upstream call. Results cut short by the deadline are shown with a notice and not cached.
- Up to 4 pages of 80 boosters, and up to 200 recent posts for popular posts (`limit`, default 100).
- Results are cached for 10 minutes (reach) and 15 minutes (popular posts). `overlap`, `decay`, `sort`, `limit` and `all` are applied to the cached data, so changing them doesn't refetch.
- Per client IP, per 10-minute window: 60 lookups, of which 10 may miss the cache. Client IPs are stored only as an HMAC.
- API Gateway throttles all traffic to 5 requests per second (burst 10).

## Storage

One table, `pk`/`sk` string keys, TTL on `expiresAt`. Cache and rate-limit items expire. Post text is only in the cache; popular posts keep the first 280 characters of each. Long-term items (`ACCT#…`, `STATUS#…`) are documented in `Sources/MastodometerWeb/Archive.swift` and aren't read by any page yet.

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

Deploy files:

- `deploy/bootstrap.yaml`: a one-time stack with the bucket for Lambda zips, the service role CloudFormation uses for the app stack, and the role CloudFormation Git sync assumes.
- `deploy/template.yaml`: the app stack.
- `deploy/stack.yaml`: the Git sync deployment file, holding the app stack's parameters.

`scripts/release.sh [bucket]` uploads `build/lambda.zip` under a key named for the binary's hash and writes the bucket and key into `deploy/stack.yaml`. Pushing that change deploys it through Git sync.

`scripts/deploy.sh [stack] [Key=Value ...]` deploys the same template and parameters with `aws cloudformation deploy`, for creating the stack before Git sync is connected or previewing a change (`REVIEW=1`). `ROLE_ARN` sets the stack's service role.

The rate-limit salt is the SSM String parameter `/mastodometer/rate-salt`, read at deploy time.

The stack outputs the app's URL, table name and log group. The table has `DeletionPolicy: Retain`, so deleting the stack leaves it in place.
