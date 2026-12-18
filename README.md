# Mastodometer

A web app with two tools for public Fediverse data:

- **Reach** (`/reach/<post URL without https://>`): estimates how many people a post reached, from the author's followers and the followers of each booster. Port of `mastodometer.py`.
- **Popular posts** (`/popular/<profile URL without https://>`): a Mastodon account's recent posts, without boosts of other people's posts, sorted by favourites, boosts or date. The 25 at the top of the order are listed, or all of them with `all=1` (up to 500 when the browser fetches them). Each links to its reach estimate.

## Popular posts are fetched by the visitor's browser

The server looks up the account (one request, cached) and applies the opt-out rules, then sends a page whose script (`/app.js`) pages the account's posts from its server's Mastodon API, 40 at a time, in the visitor's browser. Mastodon and Akkoma send CORS headers that allow this, including `Link` for paging. The page shows progress and a button to stop early. Paging stops at `limit` (default and maximum 10,000, `LIMITS_POPULAR_BROWSER_MAX`), at the last page, or when the server's `X-RateLimit-Remaining` drops below 50, which on Mastodon (300 requests per 5 minutes per IP) comes at about the same point. The requests come from the visitor's own connection.

The browser keeps the posts in `sessionStorage` for 15 minutes, with text and attachments only for the top 500 by boosts, by favourites and by date, so large accounts fit in its 5 MB; if a list after a reload needs a trimmed post, it pages again. It ranks the posts and posts the ones to show to `/popular/render`, which cleans and lays them out like posts fetched here and keeps nothing. That endpoint only accepts JSON, which a form on another site can't send. Sort and "show all" links re-render in place.

Without JavaScript, a `<noscript>` refresh sends the visitor to the same URL with `fetch=server`, where this site fetches up to 200 posts as before.

`node --test Tests/js/app.test.mjs` (Node from `nix-shell -p nodejs`) tests the script's paging and ranking.

The forms submit `?url=`, which redirects (303) to the path form, leaving out options set to their defaults. URLs with `%`, `?` or `#` stay in `?url=` form. A URL without a scheme gets `https://`. HEAD requests are answered as GET without the body.

The reach page shows the post's text with its links (other formatting is dropped, and only https links are kept), behind its content warning if it has one, and its quote count, on servers running Mastodon 4.5 or later. Quotes aren't part of the estimate. If the username in the URL doesn't match the post's author, which happens when an ID is cut short, the lookup is refused.

## How a post is read

1. The post URL is fetched over ActivityPub, asking for `application/activity+json`. An HTML page is followed to its `<link rel="alternate" type="application/activity+json">`. Up to 3 redirects are followed; every host has to be a public DNS name.
2. A post served from a host other than the one in its `id` is fetched again from its `id`, so a copy on another server leads to the original.
3. When the post's `id` or `url` has a Mastodon API shape (`/users/<user>/statuses/<id>`, `/@<user>/<id>` or `/notice/<id>`), the boosters come from that server's `reblogged_by` (Mastodon, Akkoma and Pleroma).
4. Otherwise the author's actor gives the follower count and opt-outs, and the post's `shares` gives the boost count. ActivityPub doesn't say who boosted, so the page shows the author's followers as a floor.
5. If the post can't be read over ActivityPub (some servers only answer signed requests), a Mastodon API URL is looked up through that API.

ActivityPub requests are signed (HTTP Signatures, rsa-sha256 over `(request-target) host date`) as the app's actor, `/actor`, an `Application` with WebFinger at `acct:mastodometer@<domain>`. Server admins can see and block it. Its inbox accepts deliveries and discards them.

Attachments are listed by kind and alt text, with a link to the file. Each preview image sits inside a closed `<details>` element with `loading="lazy"`, so the visitor's browser fetches it from the instance's media host only when they open "Load preview". The content security policy allows `img-src https:` for this, and `connect-src https:` for the popular-posts page's requests to the account's server; everything else is limited to the site itself. The one script, `/app.js`, also turns a submitted form's button into a spinner and disables it.

Swift and Hummingbird, rendered with Elementary, run on AWS Lambda in ca-central-1 behind an API Gateway HTTP API, with one DynamoDB table.

## Opt-outs

| Signal on an account | Effect |
| --- | --- |
| `#nobot` or `#nobots` in the bio or a profile field value | Not processed. As the post's author or the looked-up account, the request is refused. As a booster, it is left out of the estimate and the page shows only a count. |
| `noindex: true` ("Include profile page in search engines" off; Mastodon API only), `indexable: false` ("Include public posts in search results" off) or `discoverable: false` ("Feature me in discovery experiences" off) | Processed live, never written to long-term storage. |
| Missing or null fields | No opt-out. |

`noindex` only limits storage because it's aimed at search engines, and Mastodon admins can make it the default ("Opt users out of search engine indexing by default"); on chaos.social most accounts have it.

Each result page has an "Opt-outs" section naming the settings that kept the account out of storage and counting the boosters left out or not stored. A refusal names the tag and where it was found. Seeing an opted-out account also deletes anything stored about it earlier.

## Limits

- 10 seconds of upstream work per request, 4 seconds per upstream call. Results cut short by the deadline are shown with a notice and not cached.
- Up to 4 pages of 80 boosters. Popular posts: up to 10,000 recent posts fetched by the browser, or 200 (`limit`, default 100) fetched here for visitors without JavaScript.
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

The actor's private key is the SSM SecureString parameter `/mastodometer/actor-key` (an RSA key of 2048 bits or more, PEM), read by the function at startup. Without it, requests go unsigned and `/actor` is a 404. Locally, `ACTOR_KEY_FILE` names a PEM file, and `PUBLIC_URL` sets the base of the actor's ID.

The stack outputs the app's URL, table name and log group. The table has `DeletionPolicy: Retain`, so deleting the stack leaves it in place.
