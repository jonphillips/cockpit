import Foundation

extension MarkUpHighlightScript {
  /// Which painted mark sits under a tap. Pass `x`, `y` and the web view's `width`, all in points. Returns the mark's
  /// index in the list that was painted and its rectangle in points, or null. Page scripts are off, so this only
  /// reads the ranges `paint` left behind.
  public static let hit = #"""
  const k = width > 0 ? window.innerWidth / width : 1;
  const px = x * k, py = y * k, slop = 4;
  for (const entry of (window.__cockpitMarkRanges || [])) {
    for (const r of entry.range.getClientRects()) {
      if (px >= r.left - slop && px <= r.right + slop && py >= r.top - slop && py <= r.bottom + slop) {
        return { mark: entry.mark, x: r.left / k, y: r.top / k, width: r.width / k, height: r.height / k };
      }
    }
  }
  return null;
  """#

  /// Where a painted mark sits, in points from the top of the page, so the Reader can scroll to it.
  public static let locate = #"""
  const k = width > 0 ? window.innerWidth / width : 1;
  const entry = (window.__cockpitMarkRanges || []).find((e) => e.mark === index);
  if (!entry) { return null; }
  const r = entry.range.getBoundingClientRect();
  return { y: (r.top + window.scrollY) / k };
  """#
}
