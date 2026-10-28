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

None are enabled on-device yet. M2 provides the persisted `lastRemedyId` and health evidence needed by the future registry, but running a partially implemented repair engine would be unsafe.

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
| `network.retry.transient.v1` | typed timeout/DNS/5xx; device online; cooldown elapsed | one paced retry, maximum two total attempts | meaningful parser operation | stop and retain temporary state |
| `domain.redirect.reviewed.v1` | HTTPS redirect from known domain to reviewed authentic mapping | update source domain transactionally | list plus representative details success | restore previous domain |
| `url.canonicalize.v1` | known source-specific canonical rule | rewrite only the affected stored URL mapping | resolver and details success | restore original URL |
| `session.verify.manual.v1` | challenge/auth evidence | open existing human verification/login flow | repeat original parser operation | leave previous session untouched |

These entries are design placeholders, not executable recipes, until M5 adds the registry, attempt ledger, validation and rollback tests.
