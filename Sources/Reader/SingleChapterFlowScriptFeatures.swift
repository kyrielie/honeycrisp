import Foundation

/// Speech, auto-scroll, chapter-edge cues, position reporting, and host API export
/// for `SingleChapterFlowScript` (Option A).
enum SingleChapterFlowScriptFeatures {
    static let source = #"""
          function visibleCharacterRange(isPaged) {
            var vw = window.innerWidth, vh = window.innerHeight;
            var walker = bodyWalker(), count = 0, node, first = -1, last = -1;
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

          function snippetAtOffset(offset, maxLen) {
            var limit = maxLen > 0 ? maxLen : 120;
            var target = Math.max(0, Number(offset) || 0);
            var walker = bodyWalker(), count = 0, node, out = '';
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
            var pos = offsetOfFirstVisibleText();
            var offset = pos ? pos.offset : 0;
            return JSON.stringify({
              offset: offset,
              range: visibleCharacterRange(!!isPaged),
              snippet: snippetAtOffset(offset, 120)
            });
          }

          function selectedText() {
            var sel = window.getSelection();
            return sel ? String(sel) : '';
          }

          function speechStartOffset(resource, mode, x, y) {
            if (mode === 'point' && x !== null && y !== null && document.caretRangeFromPoint) {
              var range = document.caretRangeFromPoint(x, y);
              if (range && range.startContainer && range.startContainer.nodeType === Node.TEXT_NODE) {
                var off = offsetInBody(range.startContainer, range.startOffset);
                if (off !== null) { return JSON.stringify({ resource: RESOURCE, offset: off }); }
              }
            }
            if (mode === 'selection') {
              var sel = window.getSelection();
              if (sel && sel.rangeCount > 0 && !sel.isCollapsed) {
                var r = sel.getRangeAt(0);
                if (r.startContainer.nodeType === Node.TEXT_NODE) {
                  var selOff = offsetInBody(r.startContainer, r.startOffset);
                  if (selOff !== null) { return JSON.stringify({ resource: RESOURCE, offset: selOff }); }
                }
              }
            }
            var vis = offsetOfFirstVisibleText();
            return vis ? JSON.stringify(vis) : JSON.stringify({ resource: RESOURCE, offset: 0 });
          }

          function rangeForSpan(start, end) {
            var walker = bodyWalker(), count = 0, node;
            var sNode = null, sOff = 0, eNode = null, eOff = 0;
            while ((node = walker.nextNode()) !== null) {
              var len = node.length, next = count + len;
              if (!sNode && start < next) { sNode = node; sOff = Math.max(0, start - count); }
              if (sNode && end <= next) { eNode = node; eOff = Math.max(0, end - count); break; }
              count = next;
            }
            if (!sNode) { return null; }
            if (!eNode) { eNode = sNode; eOff = sNode.length; }
            var range = document.createRange();
            range.setStart(sNode, sOff);
            range.setEnd(eNode, eOff);
            return range;
          }

          function clearSpeechHighlight() {
            var layer = document.getElementById('hc-speech-overlay');
            if (layer && layer.parentNode) { layer.parentNode.removeChild(layer); }
          }

          function paintRects(layer, rects, cls) {
            for (var i = 0; i < rects.length; i++) {
              var r = rects[i];
              if (r.width <= 0 || r.height <= 0) { continue; }
              var box = document.createElement('div');
              box.className = cls;
              box.style.left = r.left + 'px';
              box.style.top = r.top + 'px';
              box.style.width = r.width + 'px';
              box.style.height = r.height + 'px';
              layer.appendChild(box);
            }
          }

          function speechHighlight(resource, sStart, sEnd, wStart, wEnd, follow) {
            clearSpeechHighlight();
            if (Number(resource) !== RESOURCE) { return false; }
            var sRange = rangeForSpan(sStart, sEnd);
            if (!sRange) { return false; }
            var layer = document.createElement('div');
            layer.id = 'hc-speech-overlay';
            paintRects(layer, sRange.getClientRects(), 'hc-sp-s');
            if (wStart !== null && wEnd !== null && wStart >= 0 && wEnd > wStart) {
              var wRange = rangeForSpan(wStart, wEnd);
              if (wRange) { paintRects(layer, wRange.getClientRects(), 'hc-sp-w'); }
            }
            document.body.appendChild(layer);
            if (follow) {
              var rect = sRange.getBoundingClientRect();
              if (rect.top < 40 || rect.bottom > window.innerHeight - 40) {
                window.scrollTo(0, Math.max(0, Math.round(window.scrollY + rect.top - referenceY())));
              }
            }
            return true;
          }

          function postPageAction(action) {
            try { window.webkit.messageHandlers.pageAction.postMessage(JSON.stringify({ action: action })); } catch (_) {}
          }

          var autoScrollSpeed = 0, autoScrollRAF = null, autoScrollLastTs = 0;
          function stopAutoScroll() {
            autoScrollSpeed = 0;
            if (autoScrollRAF !== null) { cancelAnimationFrame(autoScrollRAF); autoScrollRAF = null; }
            autoScrollLastTs = 0;
          }
          function stepAutoScroll(ts) {
            if (autoScrollSpeed <= 0) { stopAutoScroll(); return; }
            if (document.hidden) { autoScrollLastTs = ts; autoScrollRAF = requestAnimationFrame(stepAutoScroll); return; }
            if (autoScrollLastTs > 0) {
              var dt = Math.min(0.1, (ts - autoScrollLastTs) / 1000);
              var maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
              var nextY = Math.min(maxY, window.scrollY + autoScrollSpeed * dt);
              window.scrollTo(0, nextY);
              if (nextY >= maxY) {
                stopAutoScroll();
                if (RESOURCE + 1 < SPINE_COUNT) { postPageAction('nextSpineItem'); }
                return;
              }
            }
            autoScrollLastTs = ts;
            autoScrollRAF = requestAnimationFrame(stepAutoScroll);
          }
          function startAutoScroll(speed) {
            autoScrollSpeed = Number(speed) || 0;
            if (autoScrollSpeed <= 0) { stopAutoScroll(); return; }
            if (autoScrollRAF === null) { autoScrollLastTs = 0; autoScrollRAF = requestAnimationFrame(stepAutoScroll); }
          }

          var reportTimer = null;
          function postPosition() {
            var pos = offsetOfFirstVisibleText();
            var offset = pos ? pos.offset : 0;
            var vh = Math.max(1, window.innerHeight);
            var sh = Math.max(vh, document.documentElement.scrollHeight);
            var maxY = Math.max(0, sh - vh);
            var sy = Math.max(0, window.scrollY);
            var pages = Math.max(1, Math.ceil(sh / vh));
            var page = Math.min(pages, Math.max(1, Math.floor(sy / vh) + 1));
            var frac = maxY > 0 ? Math.min(1, Math.max(0, sy / maxY)) : 0;
            var atTop = sy <= EDGE_EPSILON;
            var atBottom = (sy + vh) >= (sh - EDGE_EPSILON);
            try {
              window.webkit.messageHandlers.hostPosition.postMessage(JSON.stringify({
                resource: RESOURCE, offset: offset,
                chapterPage: page, chapterPages: pages, fraction: frac,
                atTop: atTop, atBottom: atBottom
              }));
            } catch (_) {}
          }
          function scheduleReport() {
            if (reportTimer) { return; }
            reportTimer = setTimeout(function () { reportTimer = null; postPosition(); }, 100);
          }

          function reveal() {
            if (document.documentElement) { document.documentElement.style.visibility = ''; }
          }

          function scrollToFragment(resource, fragment) {
            if (Number(resource) !== RESOURCE) { return false; }
            var el = document.getElementById(fragment);
            if (!el) { return false; }
            window.scrollTo(0, Math.max(0, Math.round(window.scrollY + el.getBoundingClientRect().top - referenceY())));
            scheduleReport();
            return true;
          }

          function scrollToChapterEnd(resource) {
            if (Number(resource) !== RESOURCE) { return false; }
            var maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
            window.scrollTo(0, maxY);
            scheduleReport();
            return true;
          }

          function restoreTo(resource, offset, fraction) {
            if (Number(resource) !== RESOURCE) { return false; }
            if (offset !== null && offset !== undefined) {
              scrollTo(resource, Number(offset));
            } else if (fraction !== null && fraction !== undefined) {
              var maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
              window.scrollTo(0, Math.max(0, Math.round(maxY * Number(fraction))));
            } else {
              window.scrollTo(0, 0);
            }
            reveal();
            scheduleReport();
            return true;
          }

          function installEdgeCues() {
            if (!document.body) { return; }
            var style = 'display:block;text-align:center;font-size:0.8em;opacity:0.45;padding:24px 0 12px;cursor:pointer;user-select:none;';
            if (RESOURCE > 0 && !document.getElementById('hc-chapter-edge-prev')) {
              var prev = document.createElement('div');
              prev.id = 'hc-chapter-edge-prev';
              prev.setAttribute('style', style);
              prev.textContent = 'Scroll up for previous chapter';
              prev.addEventListener('click', function () { postPageAction('prevSpineItem'); });
              document.body.insertBefore(prev, document.body.firstChild);
            }
            if (RESOURCE + 1 < SPINE_COUNT && !document.getElementById('hc-chapter-edge-next')) {
              var next = document.createElement('div');
              next.id = 'hc-chapter-edge-next';
              next.setAttribute('style', style);
              next.textContent = 'Scroll down for next chapter';
              next.addEventListener('click', function () { postPageAction('nextSpineItem'); });
              document.body.appendChild(next);
            }
          }

          var ticking = false;
          window.addEventListener('scroll', function () {
            if (!ticking) {
              ticking = true;
              requestAnimationFrame(function () { ticking = false; postPosition(); });
            }
          }, { passive: true });

          var resizeTimer = null, resizeAnchor = null;
          window.addEventListener('resize', function () {
            if (!resizeAnchor) { resizeAnchor = offsetOfFirstVisibleText(); }
            if (resizeTimer) { clearTimeout(resizeTimer); }
            resizeTimer = setTimeout(function () {
              var a = resizeAnchor;
              resizeAnchor = null;
              resizeTimer = null;
              if (a) { scrollTo(a.resource, a.offset); }
              postPosition();
            }, 80);
          });

          window.honeycrispHost = {
            offsetOfFirstVisibleText: offsetOfFirstVisibleText,
            scrollTo: scrollTo,
            applyUserCSS: applyUserCSS,
            setSearchTerm: setSearchTerm,
            activateHitAtOffset: activateHitAtOffset,
            pageLocation: pageLocation,
            selectedText: selectedText,
            speechStartOffset: speechStartOffset,
            speechHighlight: speechHighlight,
            clearSpeechHighlight: clearSpeechHighlight,
            speechClear: clearSpeechHighlight,
            startAutoScroll: startAutoScroll,
            stopAutoScroll: stopAutoScroll,
            restoreTo: restoreTo,
            scrollToFragment: scrollToFragment,
            scrollToChapterEnd: scrollToChapterEnd,
            reveal: reveal
          };

          installEdgeCues();
          if (cfg.restoreEnd) {
            scrollToChapterEnd(RESOURCE);
            reveal();
          } else if (cfg.restoreOffset !== undefined && cfg.restoreOffset !== null) {
            restoreTo(RESOURCE, cfg.restoreOffset, null);
          } else if (cfg.restoreFraction !== undefined && cfg.restoreFraction !== null) {
            restoreTo(RESOURCE, null, cfg.restoreFraction);
          } else {
            reveal();
            postPosition();
          }
        })();
        """#
}
