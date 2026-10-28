# Source Repair Recipes

Repair recipes are deterministic, versioned and reversible. A recipe is not successful until a meaningful parser operation passes after the change. No recipe may download or execute untrusted code, solve a CAPTCHA, bypass access controls, rotate identities, or erase user library data.

## Registry fields

Every implemented recipe must declare:

- stable recipe ID and version;
- compatible source IDs/parser families;
- failure signature and negative examples;
- safe preconditions;
- exact operation;
- maximum two attempts;
- validation action;
- rollback action;
- cooldown and expiry/review date;
- regression test ID;
- implementation commit and evidence.

## Implemented repairs

### `transient-bounded-retry@1`

- Scope: any parser source with a recorded `RATE_LIMIT`, `DNS`, `TIMEOUT`, `TLS`, or `HTTP_SERVER` failure.
- Safe preconditions: typed status is `TEMPORARY_FAILURE`, `RATE_LIMITED`, or `RECHECK_PENDING`; any server-provided retry-after time has elapsed.
- Exact operation: use the normal parser/network/session stack for one bounded catalogue request, then validate one returned manga through the details parser.
- Attempt limit: two attempts for recipe version 1, with a six-hour cooldown between attempts.
- Success proof: the fresh validation record must have raw status `WORKING`; a user override cannot manufacture success.
- Rollback: this recipe changes no source configuration or user data. On failure, the prior health state is restored and the validation evidence is retained in repair history.
- Regression test: `SourceRepairEngineTest.transient retry requires meaningful validation`.

The local registry is compiled into the app; it cannot download or execute remote repair rules. Every attempt is written to the additive `source_repair_history` ledger. History is capped at 20 records per source, diagnostics are sanitized, stale interrupted attempts recover to `RECHECK_PENDING`, and rollback failure also forces `RECHECK_PENDING` rather than claiming restoration.

## Verification/session prevention rule

`VerificationSessionCoordinator` is not an automatic repair recipe and never changes cookies itself. When a user explicitly opens a source marked `NEEDS_VERIFICATION` or `NEEDS_LOGIN`, the existing Kotatsu browser/auth flow remains responsible for the human action and site-scoped session. Returning to Source Health consumes one pending event and runs one catalogue/details check. An unresolved challenge stays `NEEDS_VERIFICATION` and does not reopen the browser or loop. Regression tests: `VerificationSessionCoordinatorTest` and `CloudFlareInterceptorTest`.

## Developer-maintained fixes

### `developer.parser.manhuatop.api-v1`

- Scope: `TOPMANHUA` only.
- Signature: domain loads, old Madara selectors return no cards, and inherited login parsing cannot find a username.
- Root cause: incompatible site/API redesign.
- Action: replace generic Madara parser with reviewed site-specific Kotlin API implementation.
- Validation: live catalogue, pagination, search, tags, details, chapters, pages/images, domain and link tests.
- Rollback: Git revert parser commit `8a34d53f` and rebuild.
- Constraint: developer update only; this cannot be applied by the installed APK.

## Planned safe on-device recipes

| Recipe ID | Preconditions | Operation | Validation | Rollback |
|---|---|---|---|---|
| `cache.invalidate.source.v1` | reproducible stale cache for one source; no download deletion | clear only affected source response/index cache | meaningful parser list/details success | restore no data; cache repopulates |
| `domain.redirect.reviewed.v1` | HTTPS redirect from known domain to reviewed authentic mapping | update source domain transactionally | list plus representative details success | restore previous domain |
| `url.canonicalize.v1` | known source-specific canonical rule | rewrite only the affected stored URL mapping | resolver and details success | restore original URL |
| `session.verify.manual.v1` | challenge/auth evidence | open existing human verification/login flow | repeat original parser operation | leave previous session untouched |

These remaining entries are design placeholders, not executable recipes. They must not enter the registry until their source-scoped operations and rollback paths have deterministic tests.
