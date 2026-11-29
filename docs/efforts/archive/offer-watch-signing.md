# Effort — Offer Watch stable signing

Status: Ready
Summary: One install script builds, signs, and restarts Offer Watch with Jon's Apple Development identity, so a rebuild no longer stalls the watcher on a keychain prompt.

Implements: [ADR-0003](../../ADR-0003-OFFER-WATCH-CLIENT.md) D1's Mac-client boundary, unchanged. No change to the watcher's
behavior, Cockpit's schema, or CloudKit. If the slice seems to need one, stop and raise a `question-for-architect`.

**Evidence (2026-11-28 live setup).** `swift build` signs `OfferWatch` ad hoc, so every rebuild has a new code identity.
The login-keychain items (the APNs key and the Gmail refresh token) trust the identity that created or last used them.
After each of three rebuilds, macOS held the watcher at a keychain prompt: at startup it sat in
`OfferWatchKeychain.load` (`SecItemCopyMatching`) until Jon chose Always Allow at the Mac. While it waits, nothing polls,
no heartbeat goes out, and nothing reports the stall. A rebuild while Jon is away silently stops Offer Watch.

**The fix.** Signing with a stable certificate gives the binary a designated requirement that survives rebuilds (its
identifier plus the certificate), so one Always Allow holds. The Mac has one identity, `Apple Development: Jonathan
Phillips`, under team 7MQEE539G9.

One slice.

## S-s1 — Install script

**`Tools/offer-watch/install`** (bash, written for macOS's bash 3.2, `set -euo pipefail`), run from the repo root:

1. Build `OfferWatch` in Release (`swift build -c release --package-path CockpitCore --product OfferWatch`).
2. Copy it to the install path: `$OFFERWATCH_BINARY`, default `~/bin/offerwatch`. Create the folder, write to a temp file
   beside the target, then `mv` it into place, so a running process keeps its old file.
3. Sign it: `codesign --force --sign "$identity" --identifier com.jonphillips.offerwatch`. The identity is
   `$OFFERWATCH_SIGNING_IDENTITY` if set. Otherwise it's the single valid `Apple Development:` identity whose certificate
   is under team 7MQEE539G9 (`security find-identity -v -p codesigning`). With none, or more than one, stop with a message
   that names the variable. Never fall back to ad-hoc signing.
4. Verify it with `codesign --verify --strict` and print the designated requirement (`codesign -d -r-`). Stop if the
   requirement doesn't name the identifier and a certificate.
5. If the LaunchAgent `com.jonphillips.offerwatch` is loaded, restart it with `launchctl kickstart -k`. Otherwise print
   the SETUP.md step that loads it.

`--dry-run` prints each command without running it. No secrets in the script, and it never reads keychain contents.

**SETUP.md.** Replace the manual build-and-copy lines with `Tools/offer-watch/install`. Say that the first signed run
prompts once for each keychain item (the APNs key, then the Gmail token), and that Always Allow then holds across
rebuilds. Replace the paragraph that says rebuilding changes the signature, and drop the "choose Always Allow on every
rebuild" advice.

**Tests.** No Swift change, so the standing verification applies. Also run `bash -n Tools/offer-watch/install` and
`Tools/offer-watch/install --dry-run`, and name both in the PR. The executor doesn't sign or install: that uses Jon's
identity and his running watcher.

**Done when.** Lint and tests are green, and the dry run prints the five steps. The PR names Jon's check as owed: run
`install`, answer the two prompts with Always Allow, run `install` again, and confirm the second restart shows no prompt and
the watcher keeps polling (state.json's time advances).

## Out of scope

Developer ID signing or notarization, a Data Protection keychain or access groups, a self-report for a stalled watcher, and
any change to how the watcher reads the keychain.
