import Foundation

/// Paints Mark Up's quotes with the CSS Custom Highlight API, styled through `adoptedStyleSheets`. It
/// never adds, wraps or edits a node, so the email's HTML is identical before and after (DECISIONS §50).
/// Run it with `callAsyncJavaScript` in `.defaultClient`, passing `marks`, each one's quotes, after the page finishes
/// loading and after each part. Running it twice replaces the highlight; nothing doubles.
public enum MarkUpHighlightScript {
  public static let name = "cockpit-markup"

  public static let clear = #"""
  window.__cockpitMarkRanges = [];
  if (window.CSS && CSS.highlights) {
    for (const name of ['cockpit-markup', 'cockpit-markup-wanted', 'cockpit-markup-skipped']) { CSS.highlights.delete(name); }
  }
  return 0;
  """#
}

extension MarkUpHighlightScript {
  /// Returns how many quotes were found.
  public static let paint = #"""
  if (!window.CSS || !CSS.highlights || typeof Highlight === 'undefined') { return -1; }
  const norm = (s) => s.replace(/\s+/g, ' ').trim();
  const shown = new Map();
  // Newsletters open with preview text nobody sees. A mark there would be lost, so only visible words count.
  const isShown = (e) => {
    if (!shown.has(e)) {
      const size = parseFloat(getComputedStyle(e).fontSize);
      shown.set(e, size > 1 && (!e.checkVisibility || e.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })));
    }
    return shown.get(e);
  };
  const blocks = new Map();
  // The nearest ancestor laid out as a box of its own. A floated drop cap stays part of its word.
  const blockOf = (e) => {
    if (!blocks.has(e)) {
      const style = getComputedStyle(e);
      const inline = style.display.startsWith('inline') || style.display === 'contents' || style.float !== 'none';
      blocks.set(e, inline && e.parentElement ? blockOf(e.parentElement) : e);
    }
    return blocks.get(e);
  };
  let text = '';
  const nodes = [];
  const offsets = [];
  const walker = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, {
    acceptNode: (n) => {
      if (n.nodeType === Node.ELEMENT_NODE) return n.tagName === 'BR' ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP;
      const p = n.parentElement;
      if (!p) return NodeFilter.FILTER_REJECT;
      const tag = p.tagName;
      return (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'NOSCRIPT' || tag === 'TITLE' || !isShown(p))
        ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
    }
  });
  let lastWasSpace = true;
  let block = null;
  let broke = false;
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (node.nodeType === Node.ELEMENT_NODE) { broke = true; continue; }
    // Minified mail has no whitespace between boxes, and "Bakery" then "is" must not read as one word.
    const here = blockOf(node.parentElement);
    if ((broke || here !== block) && !lastWasSpace) {
      text += ' ';
      nodes.push(node);
      offsets.push(0);
      lastWasSpace = true;
    }
    block = here;
    broke = false;
    const data = node.data;
    for (let i = 0; i < data.length; i++) {
      const ch = data[i];
      if (/\s/.test(ch)) {
        if (lastWasSpace) continue;
        text += ' ';
        lastWasSpace = true;
      } else {
        text += ch;
        lastWasSpace = false;
      }
      nodes.push(node);
      offsets.push(i);
    }
  }
  const fold = (s) => Array.from({ length: s.length }, (_, i) => {
    const lower = s[i].toLowerCase();
    return lower.length === 1 ? lower : s[i];
  }).join('');
  const folded = fold(text);
  const isWord = (c) => c !== undefined && /[\p{L}\p{N}]/u.test(c);
  // Whole words only: "pan" is not in "company".
  const search = (where, needle, from) => {
    for (let at = where.indexOf(needle, from); at >= 0; at = where.indexOf(needle, at + 1)) {
      const end = at + needle.length;
      if (!(isWord(where[at]) && isWord(where[at - 1])) && !(isWord(where[end - 1]) && isWord(where[end]))) return at;
    }
    return -1;
  };
  // The same capitals first, so "Heart" the roaster isn't the "heart" before it; then onward before the top.
  const find = (quote, from) => {
    for (const [where, needle] of [[text, quote], [folded, fold(quote)]]) {
      for (const start of [from, 0]) {
        const at = search(where, needle, start);
        if (at >= 0) return at;
      }
    }
    return -1;
  };
  const states = typeof decisions === 'undefined' ? [] : decisions;
  const byState = { undecided: [], wanted: [], skipped: [], hidden: [] };
  const located = [];
  const spans = [];
  const repeats = [];
  const paintAt = (at, end, state, mark) => {
    const range = new Range();
    range.setStart(nodes[at], offsets[at]);
    range.setEnd(nodes[end - 1], offsets[end - 1] + 1);
    byState[state].push(range);
    located.push({ mark, range });
  };
  let cursor = 0;
  let found = 0;
  for (const [markIndex, quotes] of marks.entries()) {
    const state = byState[states[markIndex]] ? states[markIndex] : 'undecided';
    let from = cursor;
    quotes.forEach((quote, index) => {
      const needle = norm(quote);
      const at = needle ? find(needle, from) : -1;
      if (at < 0) return;
      const end = at + needle.length;
      spans.push([at, end]);
      from = end;
      // A thing's later mentions don't move where the next thing is looked for.
      if (index === 0) cursor = from;
      // A hidden mark still takes its place in the search, so the others stay where they were.
      if (state === 'hidden') return;
      paintAt(at, end, state, markIndex);
      found++;
      // Only a proper name is looked for again: "pan" would light up every pan.
      const name = needle.replace(/^(the|a|an) /i, '');
      if (name.length > 2 && /\p{Lu}/u.test(name)) repeats.push({ name, state, mark: markIndex });
    });
  }
  // A thing is quoted once but named again and again, so its name lights up wherever it's said.
  // The longest first, so "New York Post" isn't claimed by "New York".
  // Two words or more are that name in any capitals. One word isn't: "Heart" the roaster is not every "heart".
  for (const { name, state, mark } of repeats.sort((a, b) => b.name.length - a.name.length)) {
    const [where, needle] = name.includes(' ') ? [folded, fold(name)] : [text, name];
    for (let at = search(where, needle, 0); at >= 0; at = search(where, needle, at + 1)) {
      const end = at + name.length;
      if (spans.some(([from, to]) => at < to && end > from)) continue;
      spans.push([at, end]);
      paintAt(at, end, state, mark);
    }
  }
  window.__cockpitMarkRanges = located;
  const sheet = window.__cockpitMarkSheet || (window.__cockpitMarkSheet = new CSSStyleSheet());
  sheet.replaceSync(
    '::highlight(cockpit-markup) { background-color: rgba(255, 204, 0, 0.38); color: inherit; }' +
    '::highlight(cockpit-markup-wanted) { background-color: rgba(52, 199, 89, 0.42); color: inherit; }' +
    '::highlight(cockpit-markup-skipped) { background-color: rgba(142, 142, 147, 0.26); color: inherit; }' +
    '@media (prefers-color-scheme: dark) { ::highlight(cockpit-markup) { background-color: rgba(255, 214, 10, 0.34); }' +
    ' ::highlight(cockpit-markup-wanted) { background-color: rgba(48, 209, 88, 0.40); }' +
    ' ::highlight(cockpit-markup-skipped) { background-color: rgba(152, 152, 157, 0.30); } }');
  if (!document.adoptedStyleSheets.includes(sheet)) {
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
  }
  for (const [state, list] of Object.entries(byState)) {
    if (state === 'hidden') continue;
    const name = state === 'undecided' ? 'cockpit-markup' : 'cockpit-markup-' + state;
    if (list.length === 0) { CSS.highlights.delete(name); } else { CSS.highlights.set(name, new Highlight(...list)); }
  }
  return found;
  """#
}
