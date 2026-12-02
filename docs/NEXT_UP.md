# Next Up — Offer Watch's `watched.txt` moves under iCloud Drive's `jon-platform` folder · Dispatch 1

**Slices:** shared-icloud-folder Dispatch 1
**Briefs:** docs/efforts/shared-icloud-folder.md
**Done when:** per the brief. `OfferWatchStore` reads `jon-platform/Offer Watch/watched.txt` through one shared-root constant in `CockpitCore`, a test pins it, and `SETUP.md` follows, green per `docs/verification.md`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Owed:** see [device-passes.md](device-passes.md)
**Notes:** jon-platform ADR-0013 Rollout step 3. The file moves on the mini, by the architect, after merge. Nothing in this PR moves it.
