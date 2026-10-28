# Source Audit Results

Last updated: 2026-10-28

This file distinguishes verified results from hypotheses. No bulk live scan has been authorized or performed. Every source not listed as checked is `UNTESTED`.

The dashboard and explicitly confirmed **Scan all** control are implemented, but this development session did not activate either against live sites. A scan control is not evidence that a site was checked.

## Summary

| Scope | Count | Result |
|---|---:|---|
| Source recovery and build | 1 app + 1 parser repository | Verified |
| Focused live source audit | 1 source | Verified |
| Full parser static audit | 0 completed | Pending |
| Bulk live source audit | 0 sources | Not authorized / not run |
| Remaining registered sources | Not yet inventoried in this milestone | UNTESTED |

## Checked sources

### TOPMANHUA — ManhuaTop

- Domain: `manhuatop.org`
- Previous classification: parser failure despite live site; misleading inherited username lookup.
- Root cause: site moved from Madara/WordPress markup to custom JSON discovery/reader APIs.
- Repair: site-specific Kotlin parser; removed unsupported authentication-provider behavior.
- Evidence: catalogue, pagination, search, tags, details, chapters, reader pages/images, domain and link-resolution integration tests passed against the live source.
- Parser commit: `8a34d53f`.
- App packaging: verified through local composite dependency and debug build.
- Remaining: Android UI/WebView, reader rendering and downloads require on-device testing.

## Existing architecture findings

- M4 resolved the inconsistent normal-discovery filtering through `SourceEligibilityPolicy` in `MangaSourcesRepository`.
- static broken definitions now remain registered but disabled/hidden until a meaningful working result or explicit override restores them.
- Source Catalog has an explicit **Show hidden sources** control with typed status text; normal search/suggestions skip only confidently ineligible states.
- Cloudflare state already persists separately as `sources.cf_state`, and the CAPTCHA handler correctly uses human WebView verification. It must be integrated as `NEEDS_VERIFICATION`, not replaced.
- existing alternatives Auto Fix migrates manga records; it is a different responsibility from source health.
- the M3 probe runner now supplies the bounded, same-session parser validation foundation, but no source is scanned until a user-facing/manual caller explicitly selects it.

## Pending staged audit

1. Inventory registered source count, static broken annotations, duplicate IDs and parser-family distribution without making network requests.
2. Cluster shared parser families and select representative fixtures.
3. Review archived upstream issues as hypotheses.
4. With explicit scan authorization, validate enabled/favorite/recently failing sources first using bounded requests.
5. Record every attempted source here with evidence, date and limitations.
