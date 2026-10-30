# Kids protection

## Behavior

The existing `no_nsfw` preference is the master kids-protection state. Enabling it now requires creation of a 4–8 digit PIN. Turning it off always requires that PIN.

With protection enabled, adult manga are removed from normal app surfaces by default without deleting or modifying the user's library data. This includes Explore recommendations, search and suggestions, favorites, history, updates, related/alternative manga, bookmarks, downloads, statistics, home-screen widgets and tracker notifications. Details and Reader independently enforce the same policy, including when opened from a deep link, shortcut, stale screen or Android widget.

A separately PIN-authorized **Show censored adult cards everywhere** option may keep adult manga entries visible throughout the app. Generic lists, Explore recommendations, search suggestions, alternatives, Feed, downloads, bookmark thumbnails and home-screen widgets replace adult cover/page images with a local lock image and do not request the real image. Details, Reader, previews, page picking, bookmark export and alternative migration remain blocked for those entries. Notifications continue to suppress adult titles and covers because they appear outside the protected in-app card context.

## Detection

The evaluator treats a manga as adult when any of these apply:

- parser content rating is `ADULT`;
- the source is marked NSFW;
- a known explicit/adult tag is present;
- the title contains an explicit marker such as `[18+]` or `(Adult)`;
- the synopsis contains a strong adult-content marker in a supported language;
- the user's manga override marks the content rating as adult.

The same expanded classification is persisted for newly updated database records, so existing SFW database filters and the runtime evaluator converge over time. The runtime evaluator remains the final authority and applies the user override before making a decision.

Global multi-source search uses a stricter fail-closed path while kids protection is enabled. If a remote result has neither a rating nor a synopsis, the app loads its details before displaying it. A result is hidden when details fail to load or still provide no rating or synopsis. This costs an extra cached details request for unclassified results, but prevents unknown search cards from being assumed safe.

No text classifier can infer every unlabelled or deliberately misleading title. Strong markers are intentionally narrow to avoid hiding ordinary stories that merely mention becoming an adult, romance or pregnancy. A source can still evade detection when it incorrectly marks a title safe and provides no explicit adult language; the parser should then be corrected or the user should mark that manga Adult through the existing override feature.

## PIN security and recovery

The PIN is stored as a salted, versioned PBKDF2-HMAC-SHA1 hash (120,000 iterations), never as plaintext. Verification uses a constant-time hash comparison and a delay after a wrong PIN. PIN entry screens use `FLAG_SECURE` and do not place the confirmation PIN in saved instance state.

Kids-protection state, PIN hash and censored-card choice are deliberately excluded from both backup export and restore. This prevents an old backup from disabling the lock or replacing its PIN. Clearing app data or uninstalling the app still removes the PIN, as it removes all local app data; users should create a normal data backup before doing either.

There is currently no forgotten-PIN reset inside the app because that would provide a bypass. The PIN is retained when protection is temporarily turned off.

## Main implementation points

- `core/security/ChildProtectionEvaluator.kt` — one override-aware policy boundary.
- `core/security/ChildProtectionPin.kt` — PIN creation and verification.
- `settings/protect/ChildProtectionPinActivity.kt` — setup and authorized changes.
- `list/domain/MangaListMapper.kt` — list hiding and Feed censor metadata.
- `core/nav/AppRouter.kt`, `DetailsActivity` and `ReaderActivity` — navigation backstops.
- `backups/data/BackupRepository.kt` — protected-setting backup boundary.
