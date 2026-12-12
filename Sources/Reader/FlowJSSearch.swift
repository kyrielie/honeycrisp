import Foundation

/// Shared JS in-book search highlighting and hit activation across all flow strategies.
enum FlowJSSearch {
    static let source = #"""
    var activeSearchTerm = '';

    function clearHighlightsIn(root) {
        if (!root) return;
        var marks = root.querySelectorAll('mark.ql-hit');
        for (var i = 0; i < marks.length; i++) {
            var m = marks[i];
            var parent = m.parentNode;
            if (!parent) continue;
            while (m.firstChild) parent.insertBefore(m.firstChild, m);
            parent.removeChild(m);
            parent.normalize();
        }
    }

    function highlightMatchesIn(root, term) {
        clearHighlightsIn(root);
        if (!root || !term) return 0;
        var needle = term.toLowerCase();
        var w = textWalker(root);
        var nodes = [], n;
        while ((n = w.nextNode())) {
            if (n.nodeValue && n.nodeValue.toLowerCase().indexOf(needle) !== -1) {
                nodes.push(n);
            }
        }
        var total = 0;
        for (var i = 0; i < nodes.length; i++) {
            var node = nodes[i];
            var text = node.nodeValue;
            var lower = text.toLowerCase();
            var idx = 0, pos;
            var frag = document.createDocumentFragment();
            while ((pos = lower.indexOf(needle, idx)) !== -1) {
                if (pos > idx) frag.appendChild(document.createTextNode(text.slice(idx, pos)));
                var mark = document.createElement('mark');
                mark.className = 'ql-hit';
                mark.textContent = text.slice(pos, pos + term.length);
                frag.appendChild(mark);
                total += 1;
                idx = pos + term.length;
            }
            if (idx < text.length) frag.appendChild(document.createTextNode(text.slice(idx)));
            if (node.parentNode) node.parentNode.replaceChild(frag, node);
        }
        return total;
    }

    function setSearchTerm(term) {
        activeSearchTerm = String(term || '');
        var roots = adapter.allResidentRoots ? adapter.allResidentRoots() : [adapter.root(adapter.resourceAt(0))];
        var count = 0;
        for (var i = 0; i < roots.length; i++) {
            if (roots[i]) count += highlightMatchesIn(roots[i], activeSearchTerm);
        }
        return count;
    }

    function activateHitAtOffset(resource, offset, isPaged) {
        var root = adapter.root(resource);
        if (!root) return false;
        if (activeSearchTerm && !root.querySelector('mark.ql-hit')) {
            highlightMatchesIn(root, activeSearchTerm);
        }
        var oldActive = document.querySelectorAll('mark.ql-hit.ql-active');
        for (var i = 0; i < oldActive.length; i++) oldActive[i].classList.remove('ql-active');

        var marks = root.querySelectorAll('mark.ql-hit');
        var best = null, bestDist = Infinity;
        for (var j = 0; j < marks.length; j++) {
            var mOff = offsetInRoot(root, marks[j], 0);
            var dist = Math.abs(mOff - offset);
            if (dist < bestDist) {
                bestDist = dist;
                best = marks[j];
            }
        }
        if (best) {
            best.classList.add('ql-active');
            if (isPaged && window.qlNavigateToOffset) {
                window.qlNavigateToOffset(offset);
            } else {
                best.scrollIntoView({ block: 'center', behavior: 'instant' });
            }
            return true;
        }
        if (isPaged && window.qlNavigateToOffset) {
            window.qlNavigateToOffset(offset);
            return true;
        }
        var range = rangeForSpan(root, offset, offset + 1);
        if (range) {
            var rect = range.getBoundingClientRect();
            if (rect && rect.height > 0) {
                window.scrollBy(0, rect.top - referenceY());
                return true;
            }
        }
        return false;
    }
    """#
}
