import Foundation

/// Shared JS `LayoutSettleGuard`, live cosmetic CSS patching with `caretRangeFromPoint`
/// re-anchoring, and roadmap `registerSectionMountHook` for future Highlights/Footnotes.
enum FlowJSSettle {
    static let source = #"""
    var sectionMountHooks = [];

    function registerSectionMountHook(fn) {
        if (typeof fn === 'function') sectionMountHooks.push(fn);
    }

    function notifySectionMounted(resource, root) {
        if (activeSearchTerm && root) highlightMatchesIn(root, activeSearchTerm);
        for (var i = 0; i < sectionMountHooks.length; i++) {
            try { sectionMountHooks[i](resource, root); } catch (e) {}
        }
    }

    var settlePin = null;
    var settleObserver = null;

    function clearSettlePin() {
        settlePin = null;
        if (settleObserver) {
            try { settleObserver.disconnect(); } catch (e) {}
            settleObserver = null;
        }
    }

    function armSettlePin(reapplyFn) {
        clearSettlePin();
        settlePin = reapplyFn;
        var disarm = function () { clearSettlePin(); };
        window.addEventListener('wheel', disarm, { passive: true, once: true });
        window.addEventListener('pointerdown', disarm, { passive: true, once: true });
        window.addEventListener('keydown', disarm, { passive: true, once: true });
        window.addEventListener('touchstart', disarm, { passive: true, once: true });
        window.addEventListener('load', function () {
            if (settlePin) settlePin();
        }, { once: true });
        if (typeof ResizeObserver === 'function' && document.body) {
            settleObserver = new ResizeObserver(function () {
                if (settlePin) settlePin();
            });
            settleObserver.observe(document.body);
        }
    }

    function applyUserCSS(css) {
        var style = document.getElementById('honeycrisp-user');
        if (!style) {
            style = document.createElement('style');
            style.id = 'honeycrisp-user';
            document.head.appendChild(style);
        }
        var anchor = offsetOfFirstVisibleText(null);
        style.textContent = String(css || '');
        if (adapter.onAfterCSSPatch) adapter.onAfterCSSPatch();
        if (anchor && typeof anchor.resource === 'number') {
            var root = adapter.root(anchor.resource);
            var range = rangeForSpan(root, anchor.offset, anchor.offset + 1);
            if (range) {
                var rect = range.getBoundingClientRect();
                if (rect && rect.height > 0) {
                    window.scrollBy(0, rect.top - referenceY());
                }
            }
        }
        if (adapter.reportPosition) adapter.reportPosition();
        return 1;
    }
    """#
}
