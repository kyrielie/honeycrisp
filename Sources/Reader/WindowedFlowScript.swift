import Foundation

/// Client-world script for Option C (`WindowedFlowSurface`): single-DOM windowed `<section>` engine.
/// Mounts 3-5 nearby chapters by fetching `/__app/section/{N}.html` into `<section class="hc-slot">`,
/// evicts distant sections back to their measured height, anchors reading position on cosmetic/resize
/// reflow, and runs search, speech, selection, and auto-scroll directly on one `document` (no iframes).
enum WindowedFlowScript {
    static let source = sourceHead + sourceFeatures + WindowedFlowScriptFeatures.source

    private static let sourceHead = #"""
        (function () {
          if (window.honeycrispHost) { return; }
          var allSlots = Array.prototype.slice.call(document.querySelectorAll('section.hc-slot'));
          var slotCount = allSlots.length;
          var slotResources = new Array(slotCount);
          var slotIndexByResource = Object.create(null);
          var mountedSet = Object.create(null);
          var loadingSet = Object.create(null);
          for (var i = 0; i < slotCount; i++) {
            var s = allSlots[i];
            s._hcIndex = i;
            var res = Number(s.getAttribute('data-resource'));
            slotResources[i] = res;
            slotIndexByResource[res] = i;
            if (s.getAttribute('data-hc-mounted') === '1') { mountedSet[i] = true; }
          }
          var MOUNT_MARGIN = 2, EVICT_MARGIN = 4, MAX_MOUNTED = 5;
          var reconciling = false, ticking = false, emptyHeld = true, pending = null;

          function slotFor(resource) {
            var idx = slotIndexByResource[Number(resource)];
            return idx !== undefined ? allSlots[idx] : null;
          }
          function referenceY() { return Math.round(window.innerHeight / 3); }
          function sectionWalker(section) { return document.createTreeWalker(section, NodeFilter.SHOW_TEXT, null); }
          function mountedResources() {
            return Object.keys(mountedSet).map(function (k) { return slotResources[Number(k)]; })
              .sort(function (a, b) { return a - b; });
          }

          function sectionAtY(y) {
            var keys = Object.keys(mountedSet);
            for (var i = 0; i < keys.length; i++) {
              var sec = allSlots[Number(keys[i])];
              var r = sec.getBoundingClientRect();
              if (y >= r.top && y < r.bottom) { return sec; }
            }
            return null;
          }

          function offsetInSection(section, node, localOffset) {
            var walker = sectionWalker(section), count = 0, cur;
            while ((cur = walker.nextNode()) !== null) {
              if (cur === node) { return count + localOffset; }
              count += cur.length;
            }
            return null;
          }

          function fallbackOffsetInSection(section, refY) {
            var walker = sectionWalker(section), count = 0, node;
            var range = document.createRange();
            while ((node = walker.nextNode()) !== null) {
              var len = node.length;
              if (len > 0 && /\S/.test(node.nodeValue || '')) {
                range.selectNodeContents(node);
                var r = range.getBoundingClientRect();
                if (r.height > 0 && r.bottom >= refY) {
                  return count;
                }
              }
              count += len;
            }
            return 0;
          }

          function offsetOfFirstVisibleText(x) {
            var y = referenceY();
            var sec = sectionAtY(y);
            if (!sec) { return null; }
            var res = Number(sec.getAttribute('data-resource'));
            var probeX = (x === undefined || x === null) ? Math.round(window.innerWidth / 2) : x;
            if (document.caretRangeFromPoint) {
              var range = document.caretRangeFromPoint(probeX, y);
              if (range && range.startContainer && range.startContainer.nodeType === Node.TEXT_NODE &&
                  sec.contains(range.startContainer)) {
                var off = offsetInSection(sec, range.startContainer, range.startOffset);
                if (off !== null) { return { resource: res, offset: off }; }
              }
            }
            return { resource: res, offset: fallbackOffsetInSection(sec, y) };
          }

          function scrollTo(resource, offset) {
            var sec = slotFor(resource);
            if (!sec || sec.getAttribute('data-hc-mounted') !== '1') { return false; }
            var walker = sectionWalker(sec), count = 0, node, last = null, found = null, local = 0;
            while ((node = walker.nextNode()) !== null) {
              last = node;
              if (offset < count + node.length) { found = node; local = offset - count; break; }
              count += node.length;
            }
            if (!found && last) { found = last; local = last.length; }
            if (!found) { return false; }
            local = Math.max(0, Math.min(found.length, local));
            var range = document.createRange();
            range.setStart(found, local);
            range.setEnd(found, local);
            var r = range.getBoundingClientRect();
            var rtop = r && r.height > 0 ? r.top : 0;
            if (rtop === 0) {
              var el = found.nodeType === 1 ? found : found.parentElement;
              if (el && el !== sec) { rtop = el.getBoundingClientRect().top; }
              else { rtop = sec.getBoundingClientRect().top; }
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

        """#

    private static let sourceFeatures = #"""
          var activeSearchTerm = '';
          function clearHighlightsIn(root) {
            var marks = Array.prototype.slice.call(root.querySelectorAll('mark.epub-search-hit'));
            marks.forEach(function (m) {
              var parent = m.parentNode;
              if (!parent) { return; }
              while (m.firstChild) { parent.insertBefore(m.firstChild, m); }
              parent.removeChild(m);
            });
            if (marks.length > 0) { root.normalize(); }
          }
          function highlightMatchesIn(root, term) {
            clearHighlightsIn(root);
            if (!root || !term) { return 0; }
            var needle = term.toLowerCase();
            var nodes = [], walker = sectionWalker(root), node;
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
                mark.textContent = value.slice(hit, hit + term.length);
                frag.appendChild(mark);
                count += 1;
                idx = hit + term.length;
                hit = lower.indexOf(needle, idx);
              }
              if (idx < value.length) { frag.appendChild(document.createTextNode(value.slice(idx))); }
              textNode.parentNode.replaceChild(frag, textNode);
            });
            return count;
          }
          function setSearchTerm(term) {
            activeSearchTerm = String(term || '');
            var keys = Object.keys(mountedSet), total = 0;
            for (var i = 0; i < keys.length; i++) {
              total += highlightMatchesIn(allSlots[Number(keys[i])], activeSearchTerm);
            }
            return total;
          }
          function activateHitAtOffset(resource, offset, isPaged) {
            var sec = slotFor(resource);
            if (!sec || sec.getAttribute('data-hc-mounted') !== '1') { return false; }
            var marks = Array.prototype.slice.call(sec.querySelectorAll('mark.epub-search-hit'));
            if (!marks.length) { return false; }
            marks.forEach(function (m) { m.classList.remove('active'); });
            var target = Math.max(0, Number(offset) || 0);
            var walker = sectionWalker(sec), count = 0, node, best = marks[0], bestDist = Infinity;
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
              var top = best.getBoundingClientRect().top;
              window.scrollTo(0, Math.max(0, Math.round(window.scrollY + top - referenceY())));
            }
            return true;
          }
          function visibleCharacterRange(resource, isPaged) {
            var sec = slotFor(resource);
            if (!sec || sec.getAttribute('data-hc-mounted') !== '1') { return null; }
            var vw = window.innerWidth, vh = window.innerHeight;
            var walker = sectionWalker(sec), count = 0, node, first = -1, last = -1;
            var range = document.createRange();
            while ((node = walker.nextNode()) !== null) {
              var len = node.length;
              if (len > 0 && /\S/.test(node.nodeValue || '')) {
                range.selectNodeContents(node);
                var r = range.getBoundingClientRect();
                var visible = isPaged ? (r.right > 0 && r.left < vw && r.bottom > 0 && r.top < vh) : (r.bottom > 0 && r.top < vh);
                if (visible) { if (first < 0) { first = count; } last = count + len; }
              }
              count += len;
            }
            return first >= 0 && last >= first ? [first, last] : null;
          }
          function snippetAtOffset(resource, offset, maxLen) {
            var sec = slotFor(resource);
            if (!sec) { return ''; }
            var limit = maxLen > 0 ? maxLen : 120;
            var target = Math.max(0, Number(offset) || 0);
            var walker = sectionWalker(sec), count = 0, node, out = '';
            while ((node = walker.nextNode()) !== null) {
              var text = node.nodeValue || '';
              var end = count + text.length;
              if (end > target) {
                out += text.slice(Math.max(0, target - count));
                if (out.length >= limit * 2) { break; }
              }
              count = end;
            }
            out = out.replace(/\s+/g, ' ').trim();
            return out.length > limit ? out.slice(0, limit).trim() : out;
          }
          function pageLocation(resource, isPaged) {
            var res = Number(resource) || 0;
            var pos = offsetOfFirstVisibleText();
            var offset = (pos && pos.resource === res) ? pos.offset : 0;
            return JSON.stringify({
              offset: offset,
              range: visibleCharacterRange(res, !!isPaged),
              snippet: snippetAtOffset(res, offset, 120)
            });
          }
        """#
}
