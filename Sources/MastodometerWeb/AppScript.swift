import Crypto
import Foundation

/// The site's one script, served at `/app.js?v=<hash>`. It:
/// - swaps a submitted form's button for a spinner and disables it;
/// - on the popular-posts page, pages the account's posts from its server's
///   Mastodon API in the visitor's browser, shows progress, keeps the posts
///   in `sessionStorage` for 15 minutes (with text only for posts that can
///   reach a list, so large accounts fit), ranks them, and asks
///   `/popular/render` to lay out the list.
///
/// `Tests/js/app.test.mjs` runs the `Popular` functions under Node; it reads
/// them from this file, between the raw string's delimiters.
enum AppScript {
    static let js = #"""
        "use strict";

        var Popular = {
          /** The `rel="next"` target of a Link header, or null. */
          nextLink: function (header) {
            var match = /<([^>]+)>;\s*rel="next"/.exec(header || "");
            return match ? match[1] : null;
          },

          /** `url` if it's https on `host`, so paging can't wander to another server. */
          sameHost: function (url, host) {
            if (!url) { return null; }
            try {
              var parsed = new URL(url);
              return parsed.protocol === "https:" && parsed.hostname === host && parsed.port === "" ? url : null;
            } catch (error) {
              return null;
            }
          },

          /** The fields the list needs, in the API's own names. */
          compact: function (status) {
            return {
              id: String(status.id),
              url: status.url || null,
              created_at: status.created_at || "",
              content: status.content || "",
              spoiler_text: status.spoiler_text || "",
              sensitive: !!status.sensitive,
              media_attachments: (status.media_attachments || []).slice(0, 4).map(function (media) {
                return {
                  type: media.type || null,
                  url: media.url || null,
                  preview_url: media.preview_url || null,
                  remote_url: media.remote_url || null,
                  description: media.description || null
                };
              }),
              reblogs_count: status.reblogs_count || 0,
              favourites_count: status.favourites_count || 0
            };
          },

          /**
           * Pages through an account's posts, one request at a time. Stops at
           * `limit` posts, the last page, when the server's rate limit runs
           * below `minRemaining`, or when `shouldStop()` says so. `stopped` is
           * "complete", "limit", "rateLimit", "stopped", "error" (a later page
           * failed) or "failed" (the first page failed).
           */
          collect: async function (options) {
            var posts = [];
            var url = options.firstURL;
            var stopped = "complete";
            while (url) {
              if (posts.length >= options.limit) { stopped = "limit"; break; }
              if (options.shouldStop()) { stopped = "stopped"; break; }
              var response = null;
              try {
                response = await options.fetch(url, { headers: { Accept: "application/json" }, credentials: "omit" });
              } catch (error) {
                response = null;
              }
              var page = null;
              if (response && response.ok) {
                try { page = await response.json(); } catch (error) { page = null; }
              }
              if (!Array.isArray(page)) { stopped = posts.length ? "error" : "failed"; break; }
              if (page.length === 0) { break; }
              for (var i = 0; i < page.length; i++) { posts.push(Popular.compact(page[i])); }
              options.onProgress(Math.min(posts.length, options.limit));
              url = Popular.sameHost(Popular.nextLink(response.headers.get("Link")), options.host);
              var remaining = parseInt(response.headers.get("X-RateLimit-Remaining"), 10);
              if (url && remaining < options.minRemaining) { stopped = "rateLimit"; break; }
            }
            return { posts: posts.slice(0, options.limit), stopped: stopped };
          },

          /**
           * A copy for `sessionStorage`, which holds about 5 MB. Posts in the
           * top `keep` by boosts, by favourites or by date keep their text and
           * attachments; the rest keep only what ranking needs, marked `trimmed`.
           */
          trimmed: function (posts, keep) {
            var full = {};
            function mark(key) {
              posts.map(function (post, index) { return { post: post, index: index }; })
                .sort(function (a, b) { return (b.post[key] - a.post[key]) || (a.index - b.index); })
                .slice(0, keep)
                .forEach(function (item) { full[item.index] = true; });
            }
            mark("reblogs_count");
            mark("favourites_count");
            for (var i = 0; i < Math.min(keep, posts.length); i++) { full[i] = true; }
            return posts.map(function (post, index) {
              if (full[index]) { return post; }
              return {
                id: post.id,
                created_at: post.created_at,
                reblogs_count: post.reblogs_count,
                favourites_count: post.favourites_count,
                trimmed: true
              };
            });
          },

          /**
           * The posts to list: the `limit` most recent, sorted most first with
           * ties in newest-first order (as the server sorts), cut to
           * `shortList`, or `maxRender` when showing all.
           */
          select: function (posts, sort, limit, showAll, shortList, maxRender) {
            var examined = posts.slice(0, limit);
            var ranked = examined.map(function (post, index) { return { post: post, index: index }; });
            var key = sort === "favourites" ? "favourites_count" : (sort === "boosts" ? "reblogs_count" : null);
            if (key) {
              ranked.sort(function (a, b) { return (b.post[key] - a.post[key]) || (a.index - b.index); });
            }
            return {
              listed: ranked.slice(0, showAll ? maxRender : shortList).map(function (item) { return item.post; }),
              examined: examined.length
            };
          }
        };

        function startPopular(root) {
          var data = root.dataset;
          var results = document.getElementById("popular-results");
          var status = root.querySelector(".loading-status");
          var bar = root.querySelector("progress");
          var stopButton = root.querySelector("[data-stop]");
          var key = "mastodometer:popular:" + data.host + ":" + data.accountId;
          var maxAge = 15 * 60 * 1000;
          var stopRequested = false;
          var loaded = null;

          stopButton.addEventListener("click", function () {
            stopRequested = true;
            stopButton.disabled = true;
          });

          function params() {
            var query = new URLSearchParams(location.search);
            var sort = ["boosts", "favourites", "date"].indexOf(query.get("sort")) >= 0 ? query.get("sort") : "boosts";
            var max = parseInt(data.max, 10);
            var limit = parseInt(query.get("limit"), 10);
            if (!(limit >= 1)) { limit = parseInt(data.defaultLimit, 10); }
            return { sort: sort, limit: Math.min(limit, max), all: ["1", "on", "true"].indexOf(query.get("all")) >= 0 };
          }

          function stored() {
            try {
              var value = JSON.parse(sessionStorage.getItem(key));
              if (value && Date.now() - value.at < maxAge) { return value; }
            } catch (error) {}
            return null;
          }

          function store(value) {
            try { sessionStorage.setItem(key, JSON.stringify(value)); } catch (error) {}
          }

          function fail(message) {
            status.textContent = message + " ";
            var link = document.createElement("a");
            link.href = data.serverUrl;
            link.textContent = "Load the most recent posts through this site instead.";
            status.appendChild(link);
            bar.hidden = true;
            stopButton.hidden = true;
            root.hidden = false;
          }

          async function render() {
            var options = params();
            var picked = Popular.select(loaded.posts, options.sort, options.limit, options.all, 25, 500);
            if (picked.listed.some(function (post) { return post.trimmed; })) {
              // Stored without the text this list needs; page again.
              await load(options);
              if (!loaded) { return; }
              picked = Popular.select(loaded.posts, options.sort, options.limit, options.all, 25, 500);
            }
            var response;
            try {
              response = await fetch(data.render, {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify({
                  handle: data.handle,
                  url: data.url,
                  sort: options.sort,
                  limit: options.limit,
                  all: options.all,
                  examined: picked.examined,
                  stopped: loaded.stopped,
                  posts: picked.listed
                })
              });
            } catch (error) {
              fail("The list couldn't be laid out.");
              return;
            }
            var text = await response.text();
            if (!response.ok) {
              fail(text || "The list couldn't be laid out.");
              return;
            }
            results.innerHTML = text;
            root.hidden = true;
          }

          results.addEventListener("click", function (event) {
            var link = event.target.closest("a[data-popular]");
            if (!link || !loaded) { return; }
            event.preventDefault();
            history.pushState(null, "", link.href);
            render();
          });
          addEventListener("popstate", function () {
            if (loaded) { render(); }
          });

          /** Pages the posts, keeping them in `loaded` and a trimmed copy in storage. */
          async function load(options) {
            root.hidden = false;
            bar.hidden = false;
            stopButton.hidden = false;
            stopButton.disabled = false;
            stopRequested = false;
            var expected = Number(data.expected).toLocaleString("en-CA");
            var result = await Popular.collect({
              fetch: window.fetch.bind(window),
              firstURL: "https://" + data.host + "/api/v1/accounts/" + encodeURIComponent(data.accountId) + "/statuses?limit=40&exclude_reblogs=true",
              host: data.host,
              limit: options.limit,
              minRemaining: 50,
              shouldStop: function () { return stopRequested; },
              onProgress: function (count) {
                bar.value = count;
                status.textContent = "Loading posts by @" + data.handle + ": " + count.toLocaleString("en-CA") + " of up to " + expected + "…";
              }
            });
            if (result.stopped === "failed") {
              loaded = null;
              fail("Your browser couldn't fetch posts from " + data.host + ".");
              return;
            }
            loaded = { at: Date.now(), posts: result.posts, stopped: result.stopped };
            if (result.stopped !== "stopped" && result.stopped !== "error") {
              store({ at: loaded.at, posts: Popular.trimmed(loaded.posts, 500), stopped: loaded.stopped });
            }
          }

          (async function () {
            var options = params();
            var previous = stored();
            if (previous && (previous.posts.length >= options.limit || previous.stopped !== "limit")) {
              loaded = previous;
            } else {
              await load(options);
            }
            if (loaded) { render(); }
          })();
        }

        if (typeof module !== "undefined") { module.exports = Popular; }

        if (typeof document !== "undefined") {
          addEventListener("submit", function (event) {
            var button = event.target.querySelector("button[type=submit]");
            if (button) { button.disabled = true; button.classList.add("busy"); button.setAttribute("aria-busy", "true"); }
          });
          addEventListener("pageshow", function (event) {
            if (!event.persisted) { return; }
            document.querySelectorAll("button.busy").forEach(function (button) {
              button.disabled = false; button.classList.remove("busy"); button.removeAttribute("aria-busy");
            });
          });
          var popularRoot = document.getElementById("popular-loader");
          if (popularRoot) { startPopular(popularRoot); }
        }
        """#

    /// The first 16 hex digits of the script's SHA-256, so each deploy's
    /// script gets its own URL and can be cached for a long time.
    static let version: String = {
        SHA256.hash(data: Data(js.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16).description
    }()

    static var path: String {
        "/app.js?v=\(version)"
    }
}
