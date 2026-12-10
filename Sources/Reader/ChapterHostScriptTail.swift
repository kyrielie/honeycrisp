import Foundation

extension ChapterHostScript {
    /// Second half of `source`: windowing, position reporting, restore and the `honeycrispHost` export.
    static let sourceTail = #"""
          // Windowing (M4). Slots hold every chapter; only slots near the viewport hold an iframe. An evicted
          // slot keeps its last height, so the document never shrinks when a frame goes away.
          var XHTML = 'http://www.w3.org/1999/xhtml';
          var MOUNT_MARGIN = 2, EVICT_MARGIN = 4, MAX_MOUNTED = 5;
          var reconciling = false, ticking = false, suppressScrolls = 0;
          // A frame can be measured before its styles have been applied (the first measurement of the second
          // and third frame was about 500 px short, and nothing resized them again). Re-measure once the load
          // handlers have run, and again when the whole shell has finished loading.
          function wire(frame) {
            frame.addEventListener('load', function () {
              fit(frame);
              setTimeout(function () {
                fit(frame);
                if (activeSearchTerm) { try { highlightMatchesInDoc(frame.contentDocument, activeSearchTerm); } catch (e) {} }
                try {
                  if (frame.contentWindow) {
                    frame.contentWindow.addEventListener('wheel', markUserScrolled, { passive: true });
                  }
                } catch (e) {}
                frame.setAttribute('data-hc-ready', '1');
                if (pending && Number(frame.getAttribute('data-resource')) === pending.resource) { performRestore(); }
              }, 0);
            });
            fit(frame);
          }
          function mount(slot) {
            var idx = indexOfSlot(slot);
            if (idx >= 0 ? slotFrames[idx] : slot.querySelector('iframe.hc-frame')) { return; }
            var frame = document.createElementNS(XHTML, 'iframe');
            frame.setAttribute('class', 'hc-frame');
            frame.setAttribute('data-resource', slot.getAttribute('data-resource'));
            frame.setAttribute('scrolling', 'no');
            frame.setAttribute('src', slot.getAttribute('data-src'));
            slot.appendChild(frame);
            if (idx >= 0) {
              slotFrames[idx] = frame;
              mountedSet[idx] = true;
            }
            wire(frame);
          }
          function evict(slot) {
            var idx = indexOfSlot(slot);
            var frame = idx >= 0 ? slotFrames[idx] : slot.querySelector('iframe.hc-frame');
            if (!frame) { return; }
            var height = Math.round(slot.getBoundingClientRect().height);
            slot.style.height = height + 'px';
            slot.removeChild(frame);
            if (idx >= 0) {
              slotFrames[idx] = null;
              delete mountedSet[idx];
              if (slotHeights[idx] !== height) {
                slotHeights[idx] = height;
                topsDirty = true;
              }
            }
          }
          function mountedResources() {
            return Object.keys(mountedSet).map(function (k) { return slotResources[Number(k)]; })
              .sort(function (a, b) { return a - b; });
          }
          function firstSlotAtOrAfter(y) {
            var lo = 0, hi = slotCount;
            while (lo < hi) {
              var mid = (lo + hi) >>> 1;
              if (slotTops[mid] + slotHeights[mid] < y) { lo = mid + 1; }
              else { hi = mid; }
            }
            return lo;
          }
          // Distance in px between cached slot i and the viewport; 0 when they intersect.
          function slotDistanceAt(i, viewTop, viewBottom) {
            var top = slotTops[i];
            var bottom = top + slotHeights[i];
            if (bottom <= viewTop) { return viewTop - bottom; }
            if (top >= viewBottom) { return top - viewBottom; }
            return 0;
          }
          // Mounts slots within the mount margin, evicts mounted slots beyond the evict margin (hysteresis) and
          // enforces the cap, nearest first. Slots that intersect the viewport always stay. Uses binary search
          // over cached slotTops/slotHeights so scrolling stays O(log N) with zero per-slot DOM reads.
          function reconcile() {
            if (reconciling) { return Object.keys(mountedSet).length; }
            reconciling = true;
            try {
              syncTops();
              var vh = window.innerHeight;
              var viewTop = window.scrollY;
              var viewBottom = viewTop + vh;
              var mountMinY = viewTop - MOUNT_MARGIN * vh;
              var mountMaxY = viewBottom + MOUNT_MARGIN * vh;
              var inside = [];
              var near = [];
              var seen = Object.create(null);
              var start = firstSlotAtOrAfter(mountMinY);
              for (var i = start; i < slotCount && slotTops[i] <= mountMaxY; i++) {
                seen[i] = true;
                var d = slotDistanceAt(i, viewTop, viewBottom);
                if (d === 0) { inside.push(i); }
                else if (d <= MOUNT_MARGIN * vh) { near.push({ idx: i, d: d }); }
              }
              var mountedKeys = Object.keys(mountedSet);
              for (var m = 0; m < mountedKeys.length; m++) {
                var mi = Number(mountedKeys[m]);
                if (seen[mi]) { continue; }
                var md = slotDistanceAt(mi, viewTop, viewBottom);
                if (md === 0) { inside.push(mi); }
                else if (md <= EVICT_MARGIN * vh) { near.push({ idx: mi, d: md }); }
              }
              near.sort(function (a, b) { return a.d - b.d; });
              var keep = Object.create(null);
              for (var a = 0; a < inside.length; a++) { keep[inside[a]] = true; }
              var budget = Math.max(0, MAX_MOUNTED - inside.length);
              for (var b = 0; b < near.length && b < budget; b++) { keep[near[b].idx] = true; }
              for (var e = 0; e < mountedKeys.length; e++) {
                var ei = Number(mountedKeys[e]);
                if (!keep[ei]) { evict(allSlots[ei]); }
              }
              var keepKeys = Object.keys(keep);
              for (var k = 0; k < keepKeys.length; k++) {
                var ki = Number(keepKeys[k]);
                if (!slotFrames[ki]) { mount(allSlots[ki]); }
              }
            } catch (error) {
              document.documentElement.setAttribute('data-hc-error', String(error));
            }
            reconciling = false;
            return Object.keys(mountedSet).length;
          }
          function schedule() {
            if (suppressScrolls > 0) { suppressScrolls -= 1; return; }
            if (ticking) { return; }
            ticking = true;
            window.requestAnimationFrame(function () { ticking = false; reconcile(); });
          }
          // Position reporting (M4 pass 4): at most one post per 100 ms of scrolling, to the client-world
          // handler `hostPosition`. The body is a JSON string of numbers only (contract C6).
          var reportTimer = null;
          function reportPosition() {
            reportTimer = null;
            try {
              var pos = offsetOfFirstVisibleText();
              if (!pos) { return; }
              var rect = frameFor(pos.resource).getBoundingClientRect();
              var vh = Math.max(1, window.innerHeight);
              var pages = Math.max(1, Math.ceil(rect.height / vh));
              var page = Math.min(pages, Math.floor(Math.max(0, -rect.top) / vh) + 1);
              var scrollable = Math.max(1, rect.height - vh);
              var fraction = Math.max(0, Math.min(1, -rect.top / scrollable));
              window.webkit.messageHandlers.hostPosition.postMessage(JSON.stringify(
                { resource: pos.resource, offset: pos.offset, chapterPage: page, chapterPages: pages, fraction: fraction }));
            } catch (error) {
              document.documentElement.setAttribute('data-hc-error', String(error));
            }
          }
          function scheduleReport() { if (reportTimer === null) { reportTimer = setTimeout(reportPosition, 100); } }
          function onScroll() { schedule(); scheduleReport(); }
          // Restore (M4 pass 4): bring chapter `resource` into view, mounting it first when needed, wait until
          // its frame has loaded and been re-fitted, then land on `offset` (reference line), on `fraction` of
          // the chapter, or on the chapter start, and reveal the shell.
          var pending = null;
          function slotFor(resource) {
            var idx = slotIndexByResource[Number(resource)];
            return idx !== undefined ? allSlots[idx] : null;
          }
          function reveal() { if (document.body) { document.body.style.visibility = 'visible'; } }
          function loaded(frame) {
            if (frame.getAttribute('data-hc-ready') === '1') { return true; }
            try {
              var doc = frame.contentDocument;
              if (doc && doc.readyState === 'complete' && doc.location.href !== 'about:blank') {
                fit(frame);
                frame.setAttribute('data-hc-ready', '1');
                return true;
              }
            } catch (error) { frame.setAttribute('data-hc-error', String(error)); }
            return false;
          }
          function scrollToFragmentInFrame(frame, fragment) {
            try {
              var doc = frame && frame.contentDocument;
              if (!doc) { return false; }
              var el = doc.getElementById(fragment);
              if (!el && typeof CSS !== 'undefined' && CSS.escape) {
                el = doc.querySelector('[name="' + CSS.escape(fragment) + '"]');
              }
              if (!el) { return false; }
              var top = frame.getBoundingClientRect().top + el.getBoundingClientRect().top;
              window.scrollTo(0, Math.max(0, Math.round(window.scrollY + top - referenceY())));
              return true;
            } catch (error) {
              frame.setAttribute('data-hc-error', String(error));
              return false;
            }
          }
          // Puts the restore target on the reference line (or the chapter top for a bare chapter).
          function place(target) {
            var slot = slotFor(target.resource);
            if (!slot) { return; }
            var top = slot.getBoundingClientRect().top + window.scrollY;
            if (target.fragment) {
              var frame = frameOf(slot);
              if (!scrollToFragmentInFrame(frame, target.fragment)) {
                window.scrollTo(0, Math.max(0, Math.round(top)));
              }
            } else if (target.end) {
              var bottom = slot.getBoundingClientRect().bottom + window.scrollY;
              window.scrollTo(0, Math.max(0, Math.round(bottom - window.innerHeight)));
            } else if (target.offset !== null) { scrollTo(target.resource, target.offset); }
            else if (target.fraction !== null) {
              var height = slot.getBoundingClientRect().height;
              window.scrollTo(0, Math.max(0, Math.round(top + target.fraction * height - referenceY())));
            } else { window.scrollTo(0, Math.max(0, Math.round(top))); }
          }
          // While the shell is still loading, chapters measured late (or short at first) can change heights after the
          // placement. The target is placed once more when the shell has loaded, and the reveal waits for that.
          var settling = null;
          function performRestore() {
            var target = pending;
            pending = null;
            if (!target) { return; }
            place(target);
            emptyHeld = false;
            reconcile();
            if (document.readyState !== 'complete') { settling = target; } else { reveal(); }
            setTimeout(reportPosition, 0);
          }
          function settle() {
            fitAll();
            if (!settling) { return; }
            var target = settling;
            settling = null;
            place(target);
            reconcile();
            reveal();
            setTimeout(reportPosition, 0);
          }
          function restoreTo(resource, offset, fraction) {
            var slot = slotFor(resource);
            if (!slot) { reveal(); return false; }
            emptyHeld = true;
            pending = {
              resource: Number(resource), offset: offset === undefined ? null : offset,
              fraction: fraction === undefined ? null : fraction, fragment: null, end: false
            };
            mount(slot);
            window.scrollTo(0, Math.max(0, Math.round(slot.getBoundingClientRect().top + window.scrollY)));
            if (loaded(frameOf(slot))) { performRestore(); }
            return true;
          }
          function scrollToFragment(resource, fragment) {
            var slot = slotFor(resource);
            if (!slot) { return false; }
            emptyHeld = true;
            pending = { resource: Number(resource), offset: null, fraction: null, fragment: String(fragment || ''), end: false };
            mount(slot);
            window.scrollTo(0, Math.max(0, Math.round(slot.getBoundingClientRect().top + window.scrollY)));
            if (loaded(frameOf(slot))) { performRestore(); }
            return true;
          }
          function scrollToChapterEnd(resource) {
            var slot = slotFor(resource);
            if (!slot) { return false; }
            emptyHeld = true;
            pending = { resource: Number(resource), offset: null, fraction: null, fragment: null, end: true };
            mount(slot);
            var bottom = slot.getBoundingClientRect().bottom + window.scrollY;
            window.scrollTo(0, Math.max(0, Math.round(bottom - window.innerHeight)));
            if (loaded(frameOf(slot))) { performRestore(); }
            return true;
          }
          function numberAttribute(name) {
            var raw = document.body.getAttribute(name);
            return raw === null || isNaN(Number(raw)) ? null : Number(raw);
          }
          restoring = document.body.hasAttribute('data-hc-restore-resource');
          frames().forEach(wire);
          if (restoring) {
            restoreTo(numberAttribute('data-hc-restore-resource'), numberAttribute('data-hc-restore-offset'),
              numberAttribute('data-hc-restore-fraction'));
          } else {
            // The shell opens on its first mounted chapter, as the static window did, not on the empty slots
            // above it. This scroll must not trigger a reconcile: the first window stays as loaded.
            var mountedKeys = Object.keys(mountedSet); var firstMounted = mountedKeys.length ? allSlots[Number(mountedKeys[0])] : null;
            if (firstMounted) {
              var firstTop = Math.round(firstMounted.getBoundingClientRect().top + window.scrollY);
              if (firstTop > 0) { suppressScrolls = 1; window.scrollTo(0, firstTop); }
            }
          }
          window.addEventListener('load', settle);
          window.addEventListener('scroll', onScroll);
          window.addEventListener('wheel', markUserScrolled, { passive: true });
          window.addEventListener('resize', function () { setTimeout(function () { fitAll(); schedule(); }, 50); });
          window.honeycrispHost = {
            fitAll: fitAll, applyUserCSS: applyUserCSS,
            offsetOfFirstVisibleText: offsetOfFirstVisibleText, scrollTo: scrollTo,
            reconcile: reconcile, mountedResources: mountedResources, pixelsPerByte: ratio,
            restoreTo: restoreTo, reveal: reveal,
            scrollToFragment: scrollToFragment, scrollToChapterEnd: scrollToChapterEnd,
            visibleCharacterRange: visibleCharacterRange, snippetAtOffset: snippetAtOffset,
            pageLocation: pageLocation,
            setSearchTerm: setSearchTerm, activateHitAtOffset: activateHitAtOffset,
            selectedText: selectedText,
            speechHighlight: speechHighlight, speechClear: speechClear,
            speechStartOffset: speechStartOffset,
            startAutoScroll: startAutoScroll, stopAutoScroll: stopAutoScroll
          };
        })();
        """#
}
