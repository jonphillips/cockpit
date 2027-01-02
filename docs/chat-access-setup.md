# Chat access setup

**Status:** Active · **Summary:** Install, connect, check and refresh the Cockpit chat helper.

Chat assistants can read Cockpit's notes, kept Finds and Personal Knowledge ([DECISIONS §47](DECISIONS.md)). They
change nothing, with one exception: `stage_find_results` keeps answers for you to review in Cockpit, and only you
saving them changes a Find ([DECISIONS §50](DECISIONS.md)). Three parts must be in place before a chat can use it:

| Part | Where | What it is |
| --- | --- | --- |
| Helper | Mac | `~/.local/bin/cockpit-mcp`, built from `CockpitMCP/` |
| Tunnel | Mac and OpenAI | The `cockpit` `tunnel-client` profile on health port **8086**, run by a login agent (ChatGPT only) |
| Export | iPad | **Share with chat assistants** turned on in Settings, which writes the export to iCloud Drive |

The general mechanics are in jon-platform `docs/ios/mcp-access.md`. This page holds Cockpit's values.

## Before the first TestFlight build (Jon)

At developer.apple.com → Identifiers → `com.jonphillips.cockpit` → **iCloud** → Edit, make sure
**iCloud Documents** is on and the container `iCloud.com.jonphillips.cockpit` is ticked.

## First-time setup

1. **Turn on sharing.** On the iPad, Settings → **Share with chat assistants**. Last export and Size appear under it.
2. **Install the helper** on the Mac, from this repo: `install-mcp-helper`. It ends by printing
   `/Users/jon/.local/bin/cockpit-mcp`.
3. **Claude Code:** `claude mcp add --scope user cockpit ~/.local/bin/cockpit-mcp`.
4. **ChatGPT** (optional): create a tunnel named `cockpit` as in `mcp-access.md` steps 1–3, then

   ```sh
   ~/code/jon-platform/scripts/mcp-tunnel init cockpit tunnel_XXXX ~/.local/bin/cockpit-mcp --health-port 8086
   ~/code/jon-platform/scripts/mcp-tunnel install-agent cockpit
   ~/code/jon-platform/scripts/mcp-tunnel status cockpit
   ```

   Add the plugin as in step 6 there.

It offers three read tools, `find_notes`, `list_finds` and `list_personal_knowledge`, and one that stages,
`stage_find_results`.

## Hand off your picks

In a marked-up article, tap **Hand Off** in the bottom bar; in Finds, use the **Chat** menu or a Find's context menu.
Share the text with ChatGPT or Claude. Only Finds you kept leave, and only a reference, name, kind, quote and source
title (a Find the export withholds leaves with just its name and kind). The chat looks up shops, then calls
`stage_find_results`; if that fails it prints a `CK-FINDS v1` block, and **Chat → Paste Answers** takes it.
Answers appear in Finds under **From Chat**. **Accept** stores the shop in the Find (the New York list reminder then
carries it); **Dismiss** throws it away. Hand off and review on the same device: a device that didn't hand a Find off
leaves its answer in the inbox.

## When it's written

On each return to Cockpit, a few seconds after a change while it's open, and on leaving it if something changed.
A change made on another device reaches the export when the iPad next opens Cockpit. The tools say how old the
export is. Turning the switch off removes this device's export.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| "No Cockpit export yet" | No device has written one. Do step 1, then look in `~/Library/Mobile Documents/iCloud~com~jonphillips~cockpit/MCP/Exports`. |
| "The iCloud Drive container is unavailable" | The Mac has never synced the container. Check iCloud Drive is on, and that the portal step above was done. |
| "still downloading from iCloud" | Try again in a minute. |
| "uses a newer format" | Run `install-mcp-helper` here again. |
| `stage_find_results` says a reference is unknown | The export hasn't caught up with the hand-off (it's rewritten a few seconds after a change), or the Find was handed off on another device. Try again in a minute. |
| An answer never appears in From Chat | Open Finds on the device that did the Hand Off; the inbox is read while that tab is open. |
| A Find shows only its name and kind | Cockpit couldn't show it didn't come from private mail. That's by design (`IMPLEMENTATION-CONTRACT.md` § 2). |
