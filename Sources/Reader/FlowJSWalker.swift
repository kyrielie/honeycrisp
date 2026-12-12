import Foundation

/// Shared JS text-node walker, offset math, selection, and page-location helpers (FRAMEWORK C2).
/// Parameterized by `adapter.root(res)`, `adapter.resourceAt(y)`, and `adapter.excludes(node)`.
enum FlowJSWalker {
    static let source = #"""
    function isExcluded(node) {
        if (!node) return true;
        if (adapter.excludes && adapter.excludes(node)) return true;
        var el = node.nodeType === 1 ? node : node.parentElement;
        if (!el) return false;
        return Boolean(el.closest && el.closest('#hc-speech-overlay, #hc-speech-hl'));
    }

    function textWalker(root) {
        return document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
            acceptNode: function (node) {
                return isExcluded(node) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
            }
        });
    }

    function offsetInRoot(root, targetNode, targetOffset) {
        if (!root || !targetNode) return 0;
        var w = textWalker(root);
        var count = 0, n;
        if (targetNode.nodeType === 3) {
            while ((n = w.nextNode())) {
                if (n === targetNode) return count + Math.min(targetOffset, n.nodeValue.length);
                count += n.nodeValue.length;
            }
            return count;
        }
        var probe = document.createRange();
        try {
            probe.setStart(root, 0);
            probe.setEnd(targetNode, targetOffset);
        } catch (e) {
            return 0;
        }
        while ((n = w.nextNode())) {
            var cmp = probe.comparePoint(n, 0);
            if (cmp < 0) {
                count += n.nodeValue.length;
            } else if (cmp === 0) {
                if (probe.comparePoint(n, n.nodeValue.length) <= 0) {
                    count += n.nodeValue.length;
                } else {
                    break;
                }
            } else {
                break;
            }
        }
        return count;
    }

    function rangeForSpan(root, startOffset, endOffset) {
        if (!root) return null;
        var s = Math.max(0, startOffset | 0);
        var e = Math.max(s, endOffset | 0);
        var w = textWalker(root);
        var count = 0, n;
        var sNode = null, sOff = 0, eNode = null, eOff = 0;
        while ((n = w.nextNode())) {
            var len = n.nodeValue.length;
            if (!sNode && count + len >= s) {
                sNode = n;
                sOff = s - count;
            }
            if (count + len >= e) {
                eNode = n;
                eOff = e - count;
                break;
            }
            count += len;
        }
        if (!sNode) return null;
        if (!eNode) { eNode = sNode; eOff = sNode.nodeValue.length; }
        var r = document.createRange();
        try {
            r.setStart(sNode, Math.max(0, Math.min(sOff, sNode.nodeValue.length)));
            r.setEnd(eNode, Math.max(0, Math.min(eOff, eNode.nodeValue.length)));
            return r;
        } catch (err) {
            return null;
        }
    }

    function referenceY() {
        return Math.round((window.innerHeight || 600) / 3);
    }

    function fallbackOffset(root, refY) {
        if (!root) return 0;
        var w = textWalker(root);
        var count = 0, n;
        while ((n = w.nextNode())) {
            if (n.nodeValue && /\S/.test(n.nodeValue)) {
                var r = document.createRange();
                r.selectNodeContents(n);
                var rect = r.getBoundingClientRect();
                if (rect.height > 0 && rect.bottom >= refY) {
                    return count;
                }
            }
            count += n.nodeValue.length;
        }
        return 0;
    }

    function offsetOfFirstVisibleText(xOpt) {
        var refY = referenceY();
        var refX = (typeof xOpt === 'number' && isFinite(xOpt)) ? xOpt : Math.round((window.innerWidth || 800) / 2);
        var res = adapter.resourceAt(refY);
        var root = adapter.root(res);
        if (!root) return { resource: res, offset: 0 };

        if (document.caretRangeFromPoint) {
            var ys = [refY, refY + 12, refY - 12, refY + 28, Math.round((window.innerHeight || 600) * 0.2)];
            for (var i = 0; i < ys.length; i++) {
                var cr = document.caretRangeFromPoint(refX, ys[i]);
                if (cr && cr.startContainer && root.contains(cr.startContainer) && !isExcluded(cr.startContainer)) {
                    if (cr.startContainer.nodeType === 3 && /\S/.test(cr.startContainer.nodeValue || '')) {
                        return { resource: res, offset: offsetInRoot(root, cr.startContainer, cr.startOffset) };
                    }
                }
            }
        }
        return { resource: res, offset: fallbackOffset(root, refY) };
    }

    function snippetAtOffset(root, offset, maxLen) {
        if (!root) return '';
        var limit = maxLen || 120;
        var w = textWalker(root);
        var count = 0, n, buf = '';
        while ((n = w.nextNode())) {
            var val = n.nodeValue || '';
            var len = val.length;
            if (count + len > offset) {
                var sliceStart = Math.max(0, offset - count);
                buf += val.slice(sliceStart);
                if (buf.length >= limit) break;
            }
            count += len;
        }
        return buf.replace(/\s+/g, ' ').trim().slice(0, limit);
    }

    function selectedText() {
        var sel = window.getSelection ? window.getSelection() : null;
        return sel ? String(sel.toString() || '') : '';
    }

    function pageLocation(resource, isPaged) {
        if (isPaged && window.qlOffsetAtCurrentColumn) {
            var pOff = window.qlOffsetAtCurrentColumn() | 0;
            var pRoot = adapter.root(resource);
            var pSnip = snippetAtOffset(pRoot, pOff, 120);
            return JSON.stringify({ offset: pOff, range: [pOff, pOff + pSnip.length], snippet: pSnip });
        }
        var pos = offsetOfFirstVisibleText(null);
        var targetRes = (typeof resource === 'number' && adapter.resident(resource)) ? resource : pos.resource;
        var root = adapter.root(targetRes);
        var off = targetRes === pos.resource ? pos.offset : fallbackOffset(root, 0);
        var endOff = fallbackOffset(root, window.innerHeight || 600);
        if (endOff < off) endOff = off;
        var snip = snippetAtOffset(root, off, 120);
        return JSON.stringify({ offset: off, range: [off, endOff], snippet: snip });
    }
    """#
}
