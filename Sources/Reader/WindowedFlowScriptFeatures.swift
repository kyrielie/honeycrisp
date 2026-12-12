import Foundation

/// Speech, auto-scroll, lazy section mounting/eviction, restore, and host API export for `WindowedFlowScript`.
enum WindowedFlowScriptFeatures {
    static let source = #"""
          function selectedText() {
            var sel = window.getSelection();
            return sel ? String(sel) : '';
          }

          function speechStartOffset(resource, mode, x, y) {
            var res = Number(resource) || 0;
            var sec = slotFor(res);
            if (!sec || sec.getAttribute('data-hc-mounted') !== '1') { return null; }
            if (mode === 'point' && x !== null && y !== null && document.caretRangeFromPoint) {
              var range = document.caretRangeFromPoint(x, y);
              if (range && range.startContainer && range.startContainer.nodeType === Node.TEXT_NODE) {
                var hitSec = range.startContainer.parentElement
                  ? range.startContainer.parentElement.closest('section.hc-slot') : null;
                if (hitSec) {
                  var hitRes = Number(hitSec.getAttribute('data-resource'));
                  var off = offsetInSection(hitSec, range.startContainer, range.startOffset);
                  if (off !== null) { return JSON.stringify({ resource: hitRes, offset: off }); }
                }
              }
            }
            if (mode === 'selection') {
              var sel = window.getSelection();
              if (sel && sel.rangeCount > 0 && !sel.isCollapsed) {
                var r = sel.getRangeAt(0);
                var selEl = r.startContainer.nodeType === 1 ? r.startContainer : r.startContainer.parentElement;
                var selSec = selEl ? selEl.closest('section.hc-slot') : null;
                if (selSec && r.startContainer.nodeType === Node.TEXT_NODE) {
                  var selRes = Number(selSec.getAttribute('data-resource'));
                  var selOff = offsetInSection(selSec, r.startContainer, r.startOffset);
                  if (selOff !== null) { return JSON.stringify({ resource: selRes, offset: selOff }); }
                }
              }
            }
            var vis = offsetOfFirstVisibleText();
            return vis ? JSON.stringify(vis) : JSON.stringify({ resource: res, offset: 0 });
          }

          function rangeForSectionSpan(sec, start, end) {
            var walker = sectionWalker(sec), count = 0, node;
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
            var sec = slotFor(resource);
            if (!sec || sec.getAttribute('data-hc-mounted') !== '1') { return false; }
            var sRange = rangeForSectionSpan(sec, sStart, sEnd);
            if (!sRange) { return false; }
            var layer = document.createElement('div');
            layer.id = 'hc-speech-overlay';
            paintRects(layer, sRange.getClientRects(), 'hc-sp-s');
            if (wStart !== null && wEnd !== null && wStart >= 0 && wEnd > wStart) {
              var wRange = rangeForSectionSpan(sec, wStart, wEnd);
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
              if (nextY >= maxY) { stopAutoScroll(); return; }
            }
            autoScrollLastTs = ts;
            autoScrollRAF = requestAnimationFrame(stepAutoScroll);
          }
          function startAutoScroll(speed) {
            autoScrollSpeed = Number(speed) || 0;
            if (autoScrollSpeed <= 0) { stopAutoScroll(); return; }
            if (autoScrollRAF === null) { autoScrollLastTs = 0; autoScrollRAF = requestAnimationFrame(stepAutoScroll); }
          }

          function centerSlotIndex() {
            var y = window.scrollY + referenceY();
            var lo = 0, hi = slotCount - 1;
            while (lo < hi) {
              var mid = (lo + hi) >> 1;
              var top = allSlots[mid].offsetTop;
              var bottom = top + allSlots[mid].offsetHeight;
              if (y < top) { hi = mid; }
              else if (y >= bottom) { lo = mid + 1; }
              else { return mid; }
            }
            return lo;
          }

          function mountSlot(idx, cb) {
            if (idx < 0 || idx >= slotCount) { if (cb) { cb(false); } return; }
            var sec = allSlots[idx];
            if (mountedSet[idx]) { if (cb) { cb(true); } return; }
            if (loadingSet[idx]) {
              if (cb) { loadingSet[idx].push(cb); }
              return;
            }
            loadingSet[idx] = cb ? [cb] : [];
            var res = slotResources[idx];
            fetch('honeycrisp-epub://book/__app/section/' + res + '.html', { cache: 'no-store' })
              .then(function (r) { return r.ok ? r.text() : ''; })
              .then(function (html) {
                var prevH = sec.offsetHeight;
                var wasAbove = (sec.offsetTop + prevH) < window.scrollY;
                sec.innerHTML = html;
                var dirWrap = sec.firstElementChild;
                if (dirWrap && dirWrap.hasAttribute('data-hc-dir')) {
                  sec.setAttribute('dir', dirWrap.getAttribute('data-hc-dir'));
                }
                sec.setAttribute('data-hc-mounted', '1');
                sec.style.height = '';
                mountedSet[idx] = true;
                if (activeSearchTerm) { highlightMatchesIn(sec, activeSearchTerm); }
                var newH = sec.offsetHeight;
                if (wasAbove && newH !== prevH) { window.scrollBy(0, newH - prevH); }
                var callbacks = loadingSet[idx] || [];
                delete loadingSet[idx];
                callbacks.forEach(function (fn) { fn(true); });
                scheduleReport();
              })
              .catch(function () {
                var callbacks = loadingSet[idx] || [];
                delete loadingSet[idx];
                callbacks.forEach(function (fn) { fn(false); });
              });
          }

          function evictSlot(idx) {
            if (!mountedSet[idx]) { return; }
            var sec = allSlots[idx];
            var h = Math.max(100, Math.round(sec.offsetHeight));
            sec.style.height = h + 'px';
            sec.removeAttribute('data-hc-mounted');
            sec.innerHTML = '';
            delete mountedSet[idx];
          }

          function reconcileWindow(center) {
            if (reconciling || slotCount === 0) { return; }
            reconciling = true;
            var lo = Math.max(0, center - MOUNT_MARGIN);
            var hi = Math.min(slotCount - 1, center + MOUNT_MARGIN);
            for (var i = lo; i <= hi; i++) {
              if (!mountedSet[i] && !loadingSet[i]) { mountSlot(i); }
            }
            var keys = Object.keys(mountedSet).map(Number);
            if (keys.length > MAX_MOUNTED) {
              keys.sort(function (a, b) { return Math.abs(b - center) - Math.abs(a - center); });
              for (var k = 0; k < keys.length && Object.keys(mountedSet).length > MAX_MOUNTED; k++) {
                if (Math.abs(keys[k] - center) > EVICT_MARGIN) { evictSlot(keys[k]); }
              }
            }
            reconciling = false;
          }

          var reportTimer = null;
          function postPosition() {
            var pos = offsetOfFirstVisibleText();
            if (!pos) { return; }
            var sec = slotFor(pos.resource);
            var vh = Math.max(1, window.innerHeight);
            var h = sec ? Math.max(1, sec.offsetHeight) : vh;
            var pages = Math.max(1, Math.ceil(h / vh));
            var relTop = sec ? Math.max(0, window.scrollY - sec.offsetTop) : 0;
            var page = Math.min(pages, Math.max(1, Math.floor(relTop / vh) + 1));
            var frac = Math.min(1, Math.max(0, relTop / Math.max(1, h - vh)));
            try {
              window.webkit.messageHandlers.hostPosition.postMessage(JSON.stringify({
                resource: pos.resource, offset: pos.offset,
                chapterPage: page, chapterPages: pages, fraction: frac
              }));
            } catch (_) {}
          }
          function scheduleReport() {
            if (reportTimer) { return; }
            reportTimer = setTimeout(function () { reportTimer = null; postPosition(); }, 120);
          }

          function reveal() {
            if (document.body) {
              document.body.removeAttribute('data-hc-restore-resource');
              document.body.removeAttribute('data-hc-restore-offset');
              document.body.removeAttribute('data-hc-restore-fraction');
              document.body.style.visibility = '';
            }
          }

          function restoreTo(resource, offset, fraction) {
            var idx = slotIndexByResource[Number(resource)];
            if (idx === undefined) { reveal(); return false; }
            var sec = allSlots[idx];
            var finish = function () {
              if (offset !== null && offset !== undefined) {
                scrollTo(resource, Number(offset));
              } else if (fraction !== null && fraction !== undefined) {
                var h = Math.max(0, sec.offsetHeight - window.innerHeight);
                window.scrollTo(0, Math.max(0, Math.round(sec.offsetTop + h * Number(fraction))));
              } else {
                window.scrollTo(0, Math.max(0, Math.round(sec.offsetTop)));
              }
              reconcileWindow(idx);
              reveal();
              scheduleReport();
            };
            if (mountedSet[idx]) { finish(); return true; }
            window.scrollTo(0, Math.max(0, Math.round(sec.offsetTop)));
            mountSlot(idx, function () { finish(); });
            return true;
          }

          function scrollToFragment(resource, fragment) {
            var idx = slotIndexByResource[Number(resource)];
            if (idx === undefined) { return false; }
            var jump = function () {
              var id = 'hc-r' + resource + '-' + fragment;
              var el = document.getElementById(id) || document.getElementById(fragment);
              if (el) {
                window.scrollTo(0, Math.max(0, Math.round(window.scrollY + el.getBoundingClientRect().top - referenceY())));
                scheduleReport();
                return true;
              }
              return restoreTo(resource, 0, null);
            };
            if (mountedSet[idx]) { return jump(); }
            mountSlot(idx, function () { jump(); });
            return true;
          }

          function scrollToChapterEnd(resource) {
            var idx = slotIndexByResource[Number(resource)];
            if (idx === undefined) { return false; }
            var sec = allSlots[idx];
            var finish = function () {
              var bottom = sec.offsetTop + Math.max(0, sec.offsetHeight - window.innerHeight);
              window.scrollTo(0, Math.max(0, Math.round(bottom)));
              scheduleReport();
            };
            if (mountedSet[idx]) { finish(); return true; }
            mountSlot(idx, function () { finish(); });
            return true;
          }

          window.addEventListener('scroll', function () {
            if (!ticking) {
              ticking = true;
              requestAnimationFrame(function () {
                ticking = false;
                reconcileWindow(centerSlotIndex());
                scheduleReport();
              });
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
              scheduleReport();
            }, 80);
          });

          window.honeycrispHost = {
            mountedResources: mountedResources,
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

          var b = document.body;
          if (b && b.hasAttribute('data-hc-restore-resource')) {
            var rRes = Number(b.getAttribute('data-hc-restore-resource'));
            var rOff = b.hasAttribute('data-hc-restore-offset') ? Number(b.getAttribute('data-hc-restore-offset')) : null;
            var rFrac = b.hasAttribute('data-hc-restore-fraction') ? Number(b.getAttribute('data-hc-restore-fraction')) : null;
            restoreTo(rRes, rOff, rFrac);
          } else {
            reconcileWindow(0);
            reveal();
            scheduleReport();
          }
        })();
        """#
}
