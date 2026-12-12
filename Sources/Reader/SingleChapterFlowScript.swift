import Foundation

/// Client-world script for Option A (`SingleChapterFlowSurface`): Calibre-inspired
/// single-chapter top-level flow document with logical position anchoring, edge reporting
/// for passive overscroll handoff, and full search/speech/auto-scroll parity.
enum SingleChapterFlowScript {
    static let source = sourceHead + SingleChapterFlowScriptFeatures.source

    static func bootstrap(
        resource: Int,
        spineCount: Int,
        restoreOffset: Int?,
        restoreFraction: Double?,
        restoreEnd: Bool
    ) -> String {
        var config: [String: Any] = [
            "resource": resource,
            "spineCount": max(1, spineCount),
            "restoreEnd": restoreEnd,
        ]
        if let offset = restoreOffset { config["restoreOffset"] = max(0, offset) }
        if let fraction = restoreFraction, fraction.isFinite {
            config["restoreFraction"] = min(1.0, max(0.0, fraction))
        }
        let data = (try? JSONSerialization.data(withJSONObject: config)) ?? Data("{}".utf8)
        let json = String(decoding: data, as: UTF8.self)
        return "window.__hcSingleChapterConfig = \(json);"
    }

    private static let sourceHead = #"""
        (function () {
          if (window.honeycrispHost) { return; }
          var cfg = window.__hcSingleChapterConfig || { resource: 0, spineCount: 1, restoreEnd: false };
          var RESOURCE = Number(cfg.resource) || 0;
          var SPINE_COUNT = Math.max(1, Number(cfg.spineCount) || 1);
          var EDGE_EPSILON = 2;

          function referenceY() { return Math.round(window.innerHeight / 3); }
          function bodyWalker() {
            return document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT, {
              acceptNode: function (node) {
                var p = node.parentElement;
                if (p && p.closest && p.closest('#hc-chapter-edge-prev, #hc-chapter-edge-next, #hc-speech-overlay')) {
                  return NodeFilter.FILTER_REJECT;
                }
                return NodeFilter.FILTER_ACCEPT;
              }
            });
          }

          function offsetInBody(node, localOffset) {
            var walker = bodyWalker(), count = 0, cur;
            while ((cur = walker.nextNode()) !== null) {
              if (cur === node) { return count + localOffset; }
              count += cur.length;
            }
            return null;
          }

          function fallbackOffset(refY) {
            var walker = bodyWalker(), count = 0, node;
            var range = document.createRange();
            while ((node = walker.nextNode()) !== null) {
              var len = node.length;
              if (len > 0 && /\S/.test(node.nodeValue || '')) {
                range.selectNodeContents(node);
                var r = range.getBoundingClientRect();
                if (r.height > 0 && r.bottom >= refY) { return count; }
              }
              count += len;
            }
            return 0;
          }

          function offsetOfFirstVisibleText(x) {
            var y = referenceY();
            var probeX = (x === undefined || x === null) ? Math.round(window.innerWidth / 2) : x;
            if (document.caretRangeFromPoint) {
              var range = document.caretRangeFromPoint(probeX, y);
              if (range && range.startContainer && range.startContainer.nodeType === Node.TEXT_NODE) {
                var off = offsetInBody(range.startContainer, range.startOffset);
                if (off !== null) { return { resource: RESOURCE, offset: off }; }
              }
            }
            return { resource: RESOURCE, offset: fallbackOffset(y) };
          }

          function scrollTo(resource, offset) {
            if (Number(resource) !== RESOURCE) { return false; }
            var target = Math.max(0, Number(offset) || 0);
            var walker = bodyWalker(), count = 0, node, last = null, found = null, local = 0;
            while ((node = walker.nextNode()) !== null) {
              last = node;
              if (target < count + node.length) { found = node; local = target - count; break; }
              count += node.length;
            }
            if (!found && last) { found = last; local = last.length; }
            if (!found) { window.scrollTo(0, 0); return true; }
            local = Math.max(0, Math.min(found.length, local));
            var range = document.createRange();
            range.setStart(found, local);
            range.setEnd(found, local);
            var r = range.getBoundingClientRect();
            var rtop = r && r.height > 0 ? r.top : 0;
            if (rtop === 0) {
              var el = found.nodeType === 1 ? found : found.parentElement;
              if (el) { rtop = el.getBoundingClientRect().top; }
            }
            window.scrollTo(0, Math.max(0, Math.round(window.scrollY + rtop - referenceY())));
            return true;
          }

          function applyUserCSS(css) {
            var anchor = offsetOfFirstVisibleText();
            var style = document.getElementById('honeycrisp-user');
            if (!style) {
              style = document.createElement('style');
              style.id = 'honeycrisp-user';
              (document.head || document.documentElement).appendChild(style);
            }
            style.textContent = css;
            if (anchor) { scrollTo(anchor.resource, anchor.offset); }
            scheduleReport();
            return 1;
          }

          function clearHighlights() {
            var marks = Array.prototype.slice.call(document.querySelectorAll('mark.epub-search-hit'));
            marks.forEach(function (m) {
              var parent = m.parentNode;
              if (!parent) { return; }
              while (m.firstChild) { parent.insertBefore(m.firstChild, m); }
              parent.removeChild(m);
            });
            if (marks.length > 0 && document.body) { document.body.normalize(); }
          }

          function setSearchTerm(term) {
            clearHighlights();
            var clean = String(term || '');
            if (!clean) { return 0; }
            var needle = clean.toLowerCase();
            var nodes = [], walker = bodyWalker(), node;
            while ((node = walker.nextNode()) !== null) {
              if (node.nodeValue && node.nodeValue.toLowerCase().indexOf(needle) !== -1) { nodes.push(node); }
            }
            var count = 0;
            nodes.forEach(function (textNode) {
              var value = textNode.nodeValue || '';
              var lower = value.toLowerCase();
              var idx = 0, hit = lower.indexOf(needle, idx);
              if (hit === -1 || !textNode.parentNode) { return; }
              var frag = document.createDocumentFragment();
              while (hit !== -1) {
                if (hit > idx) { frag.appendChild(document.createTextNode(value.slice(idx, hit))); }
                var mark = document.createElement('mark');
                mark.className = 'epub-search-hit';
                mark.textContent = value.slice(hit, hit + clean.length);
                frag.appendChild(mark);
                count += 1;
                idx = hit + clean.length;
                hit = lower.indexOf(needle, idx);
              }
              if (idx < value.length) { frag.appendChild(document.createTextNode(value.slice(idx))); }
              textNode.parentNode.replaceChild(frag, textNode);
            });
            return count;
          }

          function activateHitAtOffset(resource, offset, isPaged) {
            if (Number(resource) !== RESOURCE) { return false; }
            var marks = Array.prototype.slice.call(document.querySelectorAll('mark.epub-search-hit'));
            if (!marks.length) { return false; }
            marks.forEach(function (m) { m.classList.remove('active'); });
            var target = Math.max(0, Number(offset) || 0);
            var walker = bodyWalker(), count = 0, node, best = marks[0], bestDist = Infinity;
            while ((node = walker.nextNode()) !== null) {
              var parent = node.parentElement;
              if (parent && parent.classList && parent.classList.contains('epub-search-hit')) {
                var dist = Math.abs(count - target);
                if (dist < bestDist) { bestDist = dist; best = parent; }
              }
              count += node.length;
            }
            best.classList.add('active');
            if (isPaged && window.qlTurnToRange) {
              var range = document.createRange();
              range.selectNodeContents(best);
              window.qlTurnToRange(range);
            } else {
              window.scrollTo(0, Math.max(0, Math.round(window.scrollY + best.getBoundingClientRect().top - referenceY())));
            }
            return true;
          }
        """#
}
