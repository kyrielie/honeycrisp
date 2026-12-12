import Foundation

/// Shared JS speech highlight overlay and auto-scroll loop across all flow strategies.
enum FlowJSSpeech {
    static let source = #"""
    var autoScrollRaf = null;
    var autoScrollLast = 0;
    var autoScrollSpeed = 0;

    function ensureSpeechOverlay() {
        var el = document.getElementById('hc-speech-hl');
        if (!el) {
            el = document.createElement('div');
            el.id = 'hc-speech-hl';
            document.body.appendChild(el);
        }
        return el;
    }

    function clearSpeechHighlight() {
        var el = document.getElementById('hc-speech-hl');
        if (el) el.innerHTML = '';
    }

    function paintRangeRects(overlay, range, className) {
        if (!range) return null;
        var rects = range.getClientRects();
        var sx = window.scrollX || 0, sy = window.scrollY || 0;
        var firstRect = null;
        for (var i = 0; i < rects.length; i++) {
            var rc = rects[i];
            if (rc.width <= 0 || rc.height <= 0) continue;
            if (!firstRect) firstRect = rc;
            var box = document.createElement('div');
            box.className = className;
            box.style.left = (rc.left + sx) + 'px';
            box.style.top = (rc.top + sy) + 'px';
            box.style.width = rc.width + 'px';
            box.style.height = rc.height + 'px';
            overlay.appendChild(box);
        }
        return firstRect;
    }

    function speechHighlight(res, sStart, sEnd, wStart, wEnd, follow) {
        var root = adapter.root(res);
        if (!root) return false;
        var overlay = ensureSpeechOverlay();
        overlay.innerHTML = '';
        var sRange = rangeForSpan(root, sStart, sEnd);
        var firstRect = paintRangeRects(overlay, sRange, 'hc-sp-s');
        if (wStart >= 0 && wEnd > wStart) {
            paintRangeRects(overlay, rangeForSpan(root, wStart, wEnd), 'hc-sp-w');
        }
        if (follow && firstRect) {
            if (window.qlNavigateToOffset) {
                window.qlNavigateToOffset(sStart);
            } else {
                var vh = window.innerHeight || 600;
                if (firstRect.top < vh * 0.15 || firstRect.bottom > vh * 0.85) {
                    window.scrollBy(0, firstRect.top - referenceY());
                }
            }
        }
        return Boolean(sRange);
    }

    function speechStartOffset(resource, mode, x, y) {
        if (mode === 'point' && typeof x === 'number' && typeof y === 'number' && document.caretRangeFromPoint) {
            var cr = document.caretRangeFromPoint(x, y);
            if (cr && cr.startContainer) {
                var pRes = adapter.resourceForNode ? adapter.resourceForNode(cr.startContainer) : resource;
                var pRoot = adapter.root(pRes);
                if (pRoot && pRoot.contains(cr.startContainer)) {
                    return JSON.stringify({
                        resource: pRes,
                        offset: offsetInRoot(pRoot, cr.startContainer, cr.startOffset)
                    });
                }
            }
        }
        if (mode === 'selection') {
            var sel = window.getSelection ? window.getSelection() : null;
            if (sel && sel.rangeCount > 0 && !sel.isCollapsed) {
                var r = sel.getRangeAt(0);
                var sRes = adapter.resourceForNode ? adapter.resourceForNode(r.startContainer) : resource;
                var sRoot = adapter.root(sRes);
                if (sRoot && sRoot.contains(r.startContainer)) {
                    return JSON.stringify({
                        resource: sRes,
                        offset: offsetInRoot(sRoot, r.startContainer, r.startOffset)
                    });
                }
            }
        }
        var pos = offsetOfFirstVisibleText(null);
        return JSON.stringify(pos);
    }

    function stopAutoScroll() {
        if (autoScrollRaf !== null) {
            cancelAnimationFrame(autoScrollRaf);
            autoScrollRaf = null;
        }
        autoScrollSpeed = 0;
        autoScrollLast = 0;
    }

    function startAutoScroll(speed) {
        stopAutoScroll();
        autoScrollSpeed = Number(speed) || 60;
        autoScrollLast = performance.now();
        function step(now) {
            if (autoScrollRaf === null) return;
            if (!document.hidden) {
                var elapsed = Math.min(100, Math.max(0, now - autoScrollLast));
                window.scrollBy(0, autoScrollSpeed * elapsed / 1000);
            }
            autoScrollLast = now;
            autoScrollRaf = requestAnimationFrame(step);
        }
        autoScrollRaf = requestAnimationFrame(step);
    }
    """#
}
