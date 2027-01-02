import Foundation

/// Paints Mark Up's quotes with the CSS Custom Highlight API, styled through `adoptedStyleSheets`. It
/// never adds, wraps or edits a node, so the email's HTML is identical before and after (DECISIONS §50).
/// Run it with `callAsyncJavaScript` in `.defaultClient`, passing `quotes`, after the page finishes
/// loading and after each part. Running it twice replaces the highlight; nothing doubles.
public enum MarkUpHighlightScript {
  public static let name = "cockpit-markup"

  /// Returns how many quotes were found.
  public static let paint = #"""
  if (!window.CSS || !CSS.highlights || typeof Highlight === 'undefined') { return -1; }
  const norm = (s) => s.replace(/\s+/g, ' ').trim().toLowerCase();
  let text = '';
  const nodes = [];
  const offsets = [];
  const walker = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => {
      const p = n.parentElement;
      if (!p) return NodeFilter.FILTER_REJECT;
      const tag = p.tagName;
      return (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'NOSCRIPT' || tag === 'TITLE')
        ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
    }
  });
  let lastWasSpace = true;
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const data = node.data;
    for (let i = 0; i < data.length; i++) {
      const ch = data[i];
      if (/\s/.test(ch)) {
        if (lastWasSpace) continue;
        text += ' ';
        lastWasSpace = true;
      } else {
        const lower = ch.toLowerCase();
        text += lower.length === 1 ? lower : ch;
        lastWasSpace = false;
      }
      nodes.push(node);
      offsets.push(i);
    }
  }
  const ranges = [];
  let cursor = 0;
  let found = 0;
  for (const quote of quotes) {
    const needle = norm(quote);
    if (!needle) continue;
    let at = text.indexOf(needle, cursor);
    if (at < 0) at = text.indexOf(needle, 0);
    if (at < 0) continue;
    const last = at + needle.length - 1;
    const range = new Range();
    range.setStart(nodes[at], offsets[at]);
    range.setEnd(nodes[last], offsets[last] + 1);
    ranges.push(range);
    cursor = at + needle.length;
    found++;
  }
  const sheet = window.__cockpitMarkSheet || (window.__cockpitMarkSheet = new CSSStyleSheet());
  sheet.replaceSync(
    '::highlight(cockpit-markup) { background-color: rgba(255, 204, 0, 0.38); color: inherit; }' +
    '@media (prefers-color-scheme: dark) { ::highlight(cockpit-markup) { background-color: rgba(255, 214, 10, 0.34); } }');
  if (!document.adoptedStyleSheets.includes(sheet)) {
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  }
  if (ranges.length === 0) { CSS.highlights.delete('cockpit-markup'); return 0; }
  CSS.highlights.set('cockpit-markup', new Highlight(...ranges));
  return found;
  """#

  public static let clear = #"""
  if (window.CSS && CSS.highlights) { CSS.highlights.delete('cockpit-markup'); }
  return 0;
  """#
}
