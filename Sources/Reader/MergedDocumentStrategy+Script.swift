import Foundation

extension MergedDocumentStrategy {
    static var scriptSource: String {
        FlowJSCore.build(adapterJS: adapterJS)
    }

    private static let adapterJS = #"""
    var slots = Array.prototype.slice.call(document.querySelectorAll('section.hc-slot'));
    var windowed = document.body && document.body.getAttribute('data-hc-windowed') !== '0';
    var measuredHeights = Object.create(null);
    var measuredBytes = 0;
    var measuredPixels = 0;
    var calibratedPxPerByte = 0.3;
    var inFlight = Object.create(null);
    var fastScrolling = false;
    var scrollbarDragging = false;
    var settleTimer = null;
    var lastScrollY = window.scrollY || 0;
    var reportTimer = null;

    function slotFor(res) {
        return (res >= 0 && res < slots.length) ? slots[res] : null;
    }

    function isMounted(res) {
        var s = slotFor(res);
        return Boolean(s && s.getAttribute('data-hc-mounted') === '1');
    }

    function centerSlotIndex() {
        var refY = (window.innerHeight || 600) / 3;
        for (var i = 0; i < slots.length; i++) {
            var r = slots[i].getBoundingClientRect();
            if (r.bottom >= refY) return i;
        }
        return Math.max(0, slots.length - 1);
    }

    function updateCalibration(idx, sec) {
        var bytes = Number(sec.getAttribute('data-bytes') || 0);
        var h = sec.offsetHeight || 0;
        if (h <= 0) return;
        measuredHeights[idx] = h;
        if (bytes > 0) {
            measuredBytes += bytes;
            measuredPixels += h;
            var nextRatio = Math.min(1.5, Math.max(0.08, measuredPixels / measuredBytes));
            if (Math.abs(nextRatio - calibratedPxPerByte) / calibratedPxPerByte > 0.15 && !fastScrolling && !scrollbarDragging) {
                calibratedPxPerByte = nextRatio;
                var center = centerSlotIndex();
                var vh = window.innerHeight || 600;
                for (var j = center + 1; j < slots.length; j++) {
                    if (!isMounted(j) && !measuredHeights[j]) {
                        var b = Number(slots[j].getAttribute('data-bytes') || 0);
                        slots[j].style.height = Math.round(Math.max(vh, b * calibratedPxPerByte)) + 'px';
                    }
                }
            }
        }
    }

    function watchImages(sec) {
        var imgs = sec.querySelectorAll('img');
        for (var i = 0; i < imgs.length; i++) {
            var img = imgs[i];
            if (img.complete) continue;
            (function (imageEl) {
                var prevH = sec.offsetHeight;
                imageEl.addEventListener('load', function () {
                    var delta = sec.offsetHeight - prevH;
                    prevH = sec.offsetHeight;
                    if (delta !== 0 && !fastScrolling && !scrollbarDragging) {
                        var bottom = sec.offsetTop + sec.offsetHeight;
                        if (bottom < (window.scrollY || 0)) window.scrollBy(0, delta);
                    }
                }, { once: true });
            })(img);
        }
    }

    function mountSlot(idx) {
        var sec = slotFor(idx);
        if (!sec) return Promise.resolve(false);
        if (isMounted(idx)) return Promise.resolve(true);
        if (inFlight[idx]) return inFlight[idx];
        var p = fetch('honeycrisp-epub://book/__app/section/' + idx + '.html')
            .then(function (resp) { return resp.ok ? resp.text() : ''; })
            .then(function (html) {
                delete inFlight[idx];
                if (isMounted(idx)) return true;
                var prevH = sec.offsetHeight;
                var above = (sec.offsetTop + prevH) < (window.scrollY || 0);
                var dirMatch = html.match(/^<div data-hc-dir="(rtl|ltr|auto)">([\s\S]*)<\/div>$/);
                if (dirMatch) {
                    sec.setAttribute('dir', dirMatch[1]);
                    html = dirMatch[2];
                }
                sec.style.height = '';
                sec.innerHTML = html;
                sec.setAttribute('data-hc-mounted', '1');
                var delta = sec.offsetHeight - prevH;
                if (above && delta !== 0 && !fastScrolling && !scrollbarDragging) {
                    window.scrollBy(0, delta);
                }
                updateCalibration(idx, sec);
                watchImages(sec);
                notifySectionMounted(idx, sec);
                return true;
            })
            .catch(function () {
                delete inFlight[idx];
                return false;
            });
        inFlight[idx] = p;
        return p;
    }

    function evictSlot(idx) {
        if (!windowed || !isMounted(idx)) return;
        var sec = slotFor(idx);
        if (!sec) return;
        var h = measuredHeights[idx] || sec.offsetHeight || (window.innerHeight || 600);
        measuredHeights[idx] = h;
        var above = (sec.offsetTop + sec.offsetHeight) < (window.scrollY || 0);
        var beforeH = sec.offsetHeight;
        sec.removeAttribute('data-hc-mounted');
        sec.innerHTML = '';
        sec.style.height = Math.round(h) + 'px';
        var delta = sec.offsetHeight - beforeH;
        if (above && delta !== 0 && !fastScrolling && !scrollbarDragging) {
            window.scrollBy(0, delta);
        }
    }

    function reconcileWindow() {
        if (!windowed || fastScrolling || scrollbarDragging) return;
        var center = centerSlotIndex();
        var keepMin = Math.max(0, center - 2);
        var keepMax = Math.min(slots.length - 1, center + 2);
        var order = [center, center + 1, center - 1, center + 2, center - 2];
        for (var i = 0; i < order.length; i++) {
            var idx = order[i];
            if (idx >= keepMin && idx <= keepMax && !isMounted(idx)) mountSlot(idx);
        }
        for (var j = 0; j < slots.length; j++) {
            if ((j < keepMin - 1 || j > keepMax + 1) && isMounted(j)) evictSlot(j);
        }
    }

    function reportPosition() {
        var pos = offsetOfFirstVisibleText(null);
        var sec = slotFor(pos.resource);
        var vh = Math.max(1, window.innerHeight || 600);
        var h = sec ? Math.max(1, sec.offsetHeight) : vh;
        var top = sec ? sec.offsetTop : 0;
        var rel = Math.max(0, (window.scrollY || 0) - top);
        var pages = Math.max(1, Math.ceil(h / vh));
        var page = Math.min(pages, Math.max(1, Math.floor(rel / vh) + 1));
        var frac = h > vh ? Math.min(1, Math.max(0, rel / (h - vh))) : 0;
        postHostEvent('position', {
            resource: pos.resource,
            offset: pos.offset,
            chapterPage: page,
            chapterPages: pages,
            fraction: frac
        });
    }

    function scheduleReport() {
        if (reportTimer) clearTimeout(reportTimer);
        reportTimer = setTimeout(reportPosition, 120);
    }

    function reveal() {
        if (document.body) {
            document.body.removeAttribute('data-hc-restore-resource');
            document.body.style.visibility = 'visible';
        }
    }

    function applyRestore(res, offset, fraction) {
        var sec = slotFor(res);
        if (!sec) { reveal(); return Promise.resolve(false); }
        return mountSlot(res).then(function () {
            var applyNow = function () {
                if (typeof offset === 'number' && isFinite(offset) && offset > 0) {
                    var r = rangeForSpan(sec, offset, offset + 1);
                    if (r) {
                        var rc = r.getBoundingClientRect();
                        if (rc && rc.height > 0) {
                            window.scrollBy(0, rc.top - referenceY());
                            return;
                        }
                    }
                }
                if (typeof fraction === 'number' && isFinite(fraction) && fraction > 0) {
                    var vh = window.innerHeight || 600;
                    var maxRel = Math.max(0, sec.offsetHeight - vh);
                    window.scrollTo(0, Math.round(sec.offsetTop + maxRel * Math.min(1, Math.max(0, fraction))));
                    return;
                }
                window.scrollTo(0, sec.offsetTop);
            };
            applyNow();
            armSettlePin(applyNow);
            reveal();
            reconcileWindow();
            reportPosition();
            return true;
        });
    }

    var adapter = {
        root: function (res) { return isMounted(res) ? slotFor(res) : null; },
        resident: isMounted,
        resourceAt: function (refY) {
            for (var i = 0; i < slots.length; i++) {
                var r = slots[i].getBoundingClientRect();
                if (r.bottom >= refY) return i;
            }
            return Math.max(0, slots.length - 1);
        },
        resourceForNode: function (node) {
            var el = node && node.nodeType === 1 ? node : (node && node.parentElement);
            var sec = el && el.closest ? el.closest('section.hc-slot') : null;
            return sec ? Number(sec.getAttribute('data-resource') || 0) : centerSlotIndex();
        },
        allResidentRoots: function () {
            return slots.filter(function (s) { return s.getAttribute('data-hc-mounted') === '1'; });
        },
        ensureResident: mountSlot,
        restoreTo: applyRestore,
        scrollToFragment: function (res, fragment) {
            return mountSlot(res).then(function () {
                var el = document.getElementById('hc-r' + res + '-' + fragment) || document.getElementById(fragment);
                if (!el) return false;
                el.scrollIntoView({ block: 'start', behavior: 'instant' });
                reportPosition();
                return true;
            });
        },
        scrollToChapterEnd: function (res) {
            return applyRestore(res, null, 1.0);
        },
        onAfterCSSPatch: function () {
            measuredHeights = Object.create(null);
            measuredBytes = 0;
            measuredPixels = 0;
        },
        reconcile: function () {
            reconcileWindow();
            var count = 0;
            for (var i = 0; i < slots.length; i++) {
                if (isMounted(i)) count += 1;
            }
            return count;
        },
        reportPosition: reportPosition,
        reveal: reveal,
        init: function () {
            for (var i = 0; i < slots.length; i++) {
                if (isMounted(i)) {
                    updateCalibration(i, slots[i]);
                    watchImages(slots[i]);
                    notifySectionMounted(i, slots[i]);
                }
            }
            window.addEventListener('mousedown', function (e) {
                if (e.clientX >= (window.innerWidth || 800) - 20) scrollbarDragging = true;
            }, { passive: true });
            window.addEventListener('mouseup', function () {
                if (scrollbarDragging) {
                    scrollbarDragging = false;
                    fastScrolling = false;
                    reconcileWindow();
                    scheduleReport();
                }
            }, { passive: true });
            window.addEventListener('scroll', function () {
                var y = window.scrollY || 0;
                var jump = Math.abs(y - lastScrollY);
                lastScrollY = y;
                if (jump > (window.innerHeight || 600) * 1.25) fastScrolling = true;
                if (settleTimer) clearTimeout(settleTimer);
                settleTimer = setTimeout(function () {
                    fastScrolling = false;
                    reconcileWindow();
                }, 100);
                if (!fastScrolling && !scrollbarDragging) reconcileWindow();
                scheduleReport();
            }, { passive: true });

            var rRes = document.body && document.body.getAttribute('data-hc-restore-resource');
            if (rRes !== null && rRes !== '') {
                var offAttr = document.body.getAttribute('data-hc-restore-offset');
                var fracAttr = document.body.getAttribute('data-hc-restore-fraction');
                applyRestore(
                    Number(rRes),
                    offAttr !== null ? Number(offAttr) : null,
                    fracAttr !== null ? Number(fracAttr) : null
                );
            } else {
                reveal();
                reconcileWindow();
                reportPosition();
            }
            postHostEvent('ready', { resource: centerSlotIndex() });
        }
    };
    """#
}
