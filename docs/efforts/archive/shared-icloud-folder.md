# Effort — Offer Watch's `watched.txt` moves under iCloud Drive's `jon-platform` folder

Status: Ready
Summary: Offer Watch reads `watched.txt` from `jon-platform/Offer Watch/` instead of a top-level *Offer Watch* folder, with the shared root named once in cockpit. The architect moves the file on the mini at deploy. No schema, sync, or sharing change.

**Implements:** jon-platform [ADR-0013](../../../../jon-platform/docs/adr/0013-one-jon-platform-folder-in-icloud-drive.md)
Rollout step 3, per D5 and D6. Read the ADR first. Offer Watch is the smallest case: it only reads the folder,
and it already falls back to its local last-good copy when the iCloud file is missing.

## Where the file goes

Today: `~/Library/Mobile Documents/com~apple~CloudDocs/Offer Watch/watched.txt`
After: `~/Library/Mobile Documents/iCloud~com~jonphillips~platform/Documents/Offer Watch/watched.txt`

## The work

1. **One constant for the shared root** (ADR-0013 D6): the Mac path of
   `iCloud~com~jonphillips~platform/Documents`, defined once in `CockpitCore`. `OfferWatchStore`'s default
   `cloudFolder` becomes `<root>/Offer Watch`. The `cloudFolder:` parameter and the fallback stay as they are.
2. **A test** that pins the default `cloudFolder` to the new path, relative to the home directory.
3. **Live docs:** `Tools/offer-watch/SETUP.md` step 5 names the new path, and its note about macOS's first-read
   prompt says the new location may ask once more. Point any live mention in `docs/efforts/offer-watch.md` at
   `jon-platform/Offer Watch/` too. Leave `DONE-LOG.md` as history.

**Verification:** per `docs/verification.md`. The move, and the LaunchAgent reading the new path, are
device-only. Name them in the PR as unverified.

## After merge (architect, on the mini)

Offer Watch only reads the folder, so the order is safe either way. The old build finds nothing at the new path,
and both builds fall back to the local copy.

1. `Tools/offer-watch/install`, which builds Release and kickstarts the LaunchAgent.
2. `mkdir -p` the container's `Documents/`, then
   `mv ".../com~apple~CloudDocs/Offer Watch" ".../iCloud~com~jonphillips~platform/Documents/"`, refusing if
   `Documents/Offer Watch` already exists.
3. `launchctl kickstart -k gui/$(id -u)/com.jonphillips.offerwatch`, then confirm that
   `~/Library/Application Support/OfferWatch/watched.txt` matches the moved file. A wrong path would fail
   silently onto the local copy, so this check is what proves the new path works.

## Device gate (Jon)

1. **Finder on the Mac:** iCloud Drive's top level has no *Offer Watch* folder, and `jon-platform/Offer Watch`
   holds `watched.txt`. If macOS asks Offer Watch for iCloud Drive access, allow it.
2. **Edit from the iPhone:** in Files, add a `# gate` comment line to `jon-platform/Offer Watch/watched.txt`.
   After the next poll, the Mac's mirror in `~/Library/Application Support/OfferWatch/watched.txt` has that
   line. The architect can read the mirror for you.
3. No "Offer Watch needs attention" alert about the watched list arrives.

## Done when

The PR is green per `docs/verification.md`, nothing outside tests and history names the old path, and closeout
runs (ADR-0005 D16) and adds the gate above to `device-passes.md`.
