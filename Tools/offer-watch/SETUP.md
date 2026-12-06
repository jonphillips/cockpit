# Offer Watch setup (S-w1, S-w2)

Offer Watch is a read-only process running in Jon's login session. It has no listener. From the
repository root, run `Tools/offer-watch/install` to build, sign, verify, and atomically install the
Release executable at `~/bin/offerwatch`, then restart the loaded LaunchAgent. Preview its commands
with `Tools/offer-watch/install --dry-run`. The installer selects the single valid Apple Development
identity for team `7MQEE539G9`; use `OFFERWATCH_SIGNING_IDENTITY` to name it explicitly. Copy the plist template to
`~/Library/LaunchAgents/com.jonphillips.offerwatch.plist` and replace its uppercase placeholders.
The binary and OAuth client JSON must be readable by Jon only; the refresh token and APNs key are
stored in the login keychain.

Do not reinstall an older build over this one's `state.json`; older builds cannot read its new delivery outcomes.

The first signed launch prompts once for each keychain item (the APNs key, then the Gmail refresh
token). Choose Always Allow for both. The stable signing identity keeps those permissions across
future rebuilds.

1. In the Google Cloud project, use a Desktop OAuth client published to Production and enable
   `gmail.readonly`.
2. Run `offerwatch auth --client <secret.json>` once in Terminal and complete Google sign-in.
3. Run `offerwatch apns-key <key.p8>`. Put the APNs Key ID and Apple Team ID in the LaunchAgent's
   environment values.
4. Run `offerwatch pair <device-name> <device-token> <production|sandbox>` for each Cockpit device.
   Run `offerwatch test <device-name>` for each pairing to send a passive test alert and print Apple's
   answer. It reads the same Key ID and Team ID as the LaunchAgent, so pass them in Terminal:
   `OFFERWATCH_APNS_KEY_ID=<key-id> OFFERWATCH_TEAM_ID=<team-id> offerwatch test <device-name>`.
   `offerwatch pairs` lists pair names and environments only.
5. Create `~/Library/Mobile Documents/iCloud~com~jonphillips~platform/Documents/Offer Watch/watched.txt`, one sender address
   per line. The match is exact, so check each address against real mail first. A Toast sender's
   `no-reply+<tag>@toast-restaurants.com` tag is stable, but one tag can cover a whole restaurant
   group. Lines beginning with `#` are comments. On the first live run (2026-11-28), macOS held the
   LaunchAgent's first read of the folder until Jon allowed an iCloud Drive access prompt; after
   that it read normally. The new shared-container location may prompt once more.
   The watcher mirrors readable contents to
   `~/Library/Application Support/OfferWatch/watched.txt`; if iCloud Drive cannot be read, it uses
   the last-good local copy and sends a status report. Full Disk Access has not been tested.
6. S-w2 also reads Primary and Promotions mail through Gmail's history cursor. Its local
   `~/Library/Application Support/OfferWatch/offerwatch.json` is created with
   `{"filterAlerts":false}`. Keep that value through the silent trial. The local `muted.txt` accepts
   one sender address per line and prevents that sender's bulk mail from reaching the model.
   `offerwatch report [--days N]` writes `report.md` in the same folder with trial rows and counts.
7. Load it with `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.jonphillips.offerwatch.plist`.
   Inspect `~/Library/Logs/OfferWatch.error.log`; stop it with `launchctl bootout gui/$(id -u)/com.jonphillips.offerwatch`.
   After fixing a terminal error, restart it with `launchctl kickstart gui/$(id -u)/com.jonphillips.offerwatch`.

Choose one restart posture: keep FileVault on and unlock the Mac manually after a restart, or turn
FileVault off and enable automatic login. After a restart, the
LaunchAgent starts when Jon logs in. The watcher searches watched addresses and checks the silent
filter every two minutes. Watched mail requires an exact From address and aligned DKIM/SPF
authentication, then sends the subject as a short time-sensitive alert. The filter requires bulk
headers and a scarcity marker before on-device judgment. Its would-alert rows stay silent until
`filterAlerts` is deliberately enabled after the trial. It stores message IDs and outcomes locally
for 90 days. No mail body is sent in the push payload.
