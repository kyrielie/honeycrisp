import Foundation

extension ChapterHostScript {
    /// Feature helpers (bookmarks, search, selection, speech overlay, auto-scroll).
    static let sourceFeatures = #"""
          function docFor(resource) {
            var frame = frameFor(resource);
            if (frame) { return frame.contentDocument; }
            if (!document.querySelector('div.hc-slot')) { return document; }
            return null;
          }
          function visibleCharacterRange(resource, isPaged) {
            var doc = docFor(resource);
            if (!doc || !doc.body) { return null; }
            var frame = frameFor(resource);
            var frameTop = frame ? frame.getBoundingClientRect().top : 0;
            var vw = window.innerWidth, vh = window.innerHeight;
            var walker = bodyWalker(doc), count = 0, node;
            var first = -1, last = -1;
            var range = doc.createRange();
            while ((node = walker.nextNode()) !== null) {
              var len = node.length;
              if (len > 0 && /\S/.test(node.nodeValue || '')) {
                range.selectNodeContents(node);
                var r = range.getBoundingClientRect();
                var top = r.top + frameTop, bottom = r.bottom + frameTop;
                var visible = isPaged
                  ? (r.right > 0 && r.left < vw && r.bottom > 0 && r.top < vh)
                  : (bottom > 0 && top < vh);
                if (visible) {
                  if (first < 0) { first = count; }
                  last = count + len;
                }
              }
              count += len;
            }
            return first >= 0 && last >= first ? [first, last] : null;
          }
          function snippetAtOffset(resource, offset, maxLen) {
            var doc = docFor(resource);
            if (!doc || !doc.body) { return ''; }
            var limit = maxLen > 0 ? maxLen : 120;
            var target = Math.max(0, Number(offset) || 0);
            var walker = bodyWalker(doc), count = 0, node, out = '';
            while ((node = walker.nextNode()) !== null) {
              var text = node.nodeValue || '';
              var end = count + text.length;
              if (end > target) {
                var startInNode = Math.max(0, target - count);
                out += text.slice(startInNode);
                if (out.length >= limit * 2) { break; }
              }
              count = end;
            }
            out = out.replace(/\s+/g, ' ').trim();
            return out.length > limit ? out.slice(0, limit).trim() : out;
          }
          function pageLocation(resource, isPaged) {
            var res = Number(resource) || 0;
            var offset = 0;
            if (isPaged) {
              offset = window.qlOffsetAtCurrentColumn ? window.qlOffsetAtCurrentColumn() : 0;
            } else {
              var pos = offsetOfFirstVisibleText();
              if (pos && pos.resource === res) { offset = pos.offset; }
            }
            var range = visibleCharacterRange(res, !!isPaged);
            var snippet = snippetAtOffset(res, offset, 120);
            return JSON.stringify({ offset: offset, range: range, snippet: snippet });
          }
          var activeSearchTerm = '';
          function clearHighlightsInDoc(doc) {
            if (!doc || !doc.body) { return; }
            var marks = Array.prototype.slice.call(doc.querySelectorAll('mark.epub-search-hit'));
            marks.forEach(function (m) {
              var parent = m.parentNode;
              if (!parent) { return; }
              while (m.firstChild) { parent.insertBefore(m.firstChild, m); }
              parent.removeChild(m);
            });
            if (marks.length > 0) { doc.body.normalize(); }
          }
          function highlightMatchesInDoc(doc, term) {
            clearHighlightsInDoc(doc);
            if (!doc || !doc.body || !term) { return 0; }
            var needle = term.toLowerCase();
            var nodes = [], walker = bodyWalker(doc), node;
            while ((node = walker.nextNode()) !== null) {
              if (node.nodeValue && node.nodeValue.toLowerCase().indexOf(needle) !== -1) { nodes.push(node); }
            }
            var count = 0;
            nodes.forEach(function (textNode) {
              var value = textNode.nodeValue || '';
              var lower = value.toLowerCase();
              var idx = 0, hit = lower.indexOf(needle, idx);
              if (hit === -1 || !textNode.parentNode) { return; }
              var frag = doc.createDocumentFragment();
              while (hit !== -1) {
                if (hit > idx) { frag.appendChild(doc.createTextNode(value.slice(idx, hit))); }
                var mark = doc.createElementNS('http://www.w3.org/1999/xhtml', 'mark');
                mark.setAttribute('class', 'epub-search-hit');
                mark.textContent = value.slice(hit, hit + term.length);
                frag.appendChild(mark);
                count += 1;
                idx = hit + term.length;
                hit = lower.indexOf(needle, idx);
              }
              if (idx < value.length) { frag.appendChild(doc.createTextNode(value.slice(idx))); }
              textNode.parentNode.replaceChild(frag, textNode);
            });
            return count;
          }
          function setSearchTerm(term) {
            activeSearchTerm = String(term || '');
            var list = frames();
            if (list.length > 0) {
              var total = 0;
              list.forEach(function (frame) {
                try { total += highlightMatchesInDoc(frame.contentDocument, activeSearchTerm); } catch (e) {}
              });
              return total;
            }
            return highlightMatchesInDoc(document, activeSearchTerm);
          }
          function activateHitAtOffset(resource, offset, isPaged) {
            var doc = docFor(resource);
            if (!doc || !doc.body) { return false; }
            var marks = Array.prototype.slice.call(doc.querySelectorAll('mark.epub-search-hit'));
            if (!marks.length) { return false; }
            marks.forEach(function (m) { m.classList.remove('active'); });
            var target = Math.max(0, Number(offset) || 0);
            var walker = bodyWalker(doc), count = 0, node, best = marks[0], bestDist = Infinity;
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
              var range = doc.createRange();
              range.selectNodeContents(best);
              window.qlTurnToRange(range);
            } else {
              var frame = frameFor(resource);
              if (frame) {
                var top = frame.getBoundingClientRect().top + best.getBoundingClientRect().top;
                window.scrollTo(0, Math.max(0, Math.round(window.scrollY + top - referenceY())));
              }
            }
            return true;
          }
          function selectedText() {
            var direct = window.getSelection ? String(window.getSelection()) : '';
            if (direct) { return direct; }
            var list = frames();
            for (var i = 0; i < list.length; i++) {
              try {
                var win = list[i].contentWindow;
                var text = win && win.getSelection ? String(win.getSelection()) : '';
                if (text) { return text; }
              } catch (e) {}
            }
            return '';
          }
          var autoScrollFrame = null, speechUserScrolled = false, activeSpeechTarget = null;
          function markUserScrolled() { if (activeSpeechTarget) { speechUserScrolled = true; } }
          function hcLocate(doc, start, end) {
            if (!doc || !doc.body || start < 0 || end <= start) { return null; }
            var walker = bodyWalker(doc), count = 0, node;
            var sNode = null, sOff = 0, eNode = null, eOff = 0;
            while ((node = walker.nextNode()) !== null) {
              var len = node.length, next = count + len;
              if (!sNode && start < next) { sNode = node; sOff = Math.max(0, start - count); }
              if (sNode && end <= next) { eNode = node; eOff = Math.max(0, end - count); break; }
              count = next;
            }
            if (!sNode) { return null; }
            if (!eNode) { eNode = sNode; eOff = sNode.length; }
            var range = doc.createRange();
            range.setStart(sNode, Math.min(sNode.length, sOff));
            range.setEnd(eNode, Math.min(eNode.length, eOff));
            return range;
          }
          function hcGetMergedRects(range) {
            var raw = Array.prototype.slice.call(range.getClientRects()).filter(function (r) {
              return r.width > 0.5 && r.height > 0.5;
            });
            var merged = [];
            raw.forEach(function (r) {
              var prev = merged[merged.length - 1];
              if (prev && Math.abs(prev.top - r.top) < 3 && Math.abs(prev.height - r.height) < 3 &&
                  r.left <= prev.left + prev.width + 2) {
                var right = Math.max(prev.left + prev.width, r.left + r.width);
                prev.left = Math.min(prev.left, r.left);
                prev.width = right - prev.left;
              } else {
                merged.push({ left: r.left, top: r.top, width: r.width, height: r.height });
              }
            });
            return merged;
          }
          function clearSpeechInDoc(doc) {
            if (!doc) { return; }
            var old = doc.getElementById('hc-speech-overlay');
            if (old && old.parentNode) { old.parentNode.removeChild(old); }
          }
          function speechClear() {
            activeSpeechTarget = null;
            speechUserScrolled = false;
            var list = frames();
            if (list.length > 0) {
              list.forEach(function (f) { try { clearSpeechInDoc(f.contentDocument); } catch (e) {} });
            } else {
              clearSpeechInDoc(document);
            }
          }
          function speechHighlight(resource, sStart, sEnd, wStart, wEnd, follow) {
            var res = Number(resource) || 0;
            if (!activeSpeechTarget || activeSpeechTarget.resource !== res) { speechUserScrolled = false; }
            activeSpeechTarget = { resource: res, sStart: sStart, sEnd: sEnd, wStart: wStart, wEnd: wEnd, follow: !!follow };
            var doc = docFor(res);
            if (!doc || !doc.body) {
              if (follow && slotFor(res)) { restoreTo(res, sStart, null); }
              return false;
            }
            var list = frames();
            list.forEach(function (f) {
              if (Number(f.getAttribute('data-resource')) !== res) {
                try { clearSpeechInDoc(f.contentDocument); } catch (e) {}
              }
            });
            clearSpeechInDoc(doc);
            var sRange = hcLocate(doc, sStart, sEnd);
            if (!sRange) { return false; }
            if (doc.defaultView && doc.defaultView.getComputedStyle(doc.body).position === 'static') {
              doc.body.style.position = 'relative';
            }
            var overlay = doc.createElementNS('http://www.w3.org/1999/xhtml', 'div');
            overlay.setAttribute('id', 'hc-speech-overlay');
            overlay.style.cssText = 'position:absolute;inset:0;pointer-events:none;z-index:9999;';
            var bodyRect = doc.body.getBoundingClientRect();
            function addBoxes(range, cls) {
              hcGetMergedRects(range).forEach(function (r) {
                var box = doc.createElementNS('http://www.w3.org/1999/xhtml', 'div');
                box.setAttribute('class', cls);
                box.style.cssText = 'position:absolute;left:' + (r.left - bodyRect.left) + 'px;top:' +
                  (r.top - bodyRect.top) + 'px;width:' + r.width + 'px;height:' + r.height + 'px;';
                overlay.appendChild(box);
              });
            }
            addBoxes(sRange, 'epub-speech-sentence');
            if (wStart >= 0 && wEnd > wStart) {
              var wRange = hcLocate(doc, wStart, wEnd);
              if (wRange) { addBoxes(wRange, 'epub-speech-word'); }
            }
            doc.body.appendChild(overlay);
            if (follow && !speechUserScrolled) {
              if (window.qlTurnToRange && !frameFor(res)) {
                window.qlTurnToRange(sRange);
              } else {
                var frame = frameFor(res);
                var rect = sRange.getBoundingClientRect();
                var topInWin = (frame ? frame.getBoundingClientRect().top : 0) + rect.top;
                if (topInWin < window.innerHeight * 0.15 || topInWin > window.innerHeight * 0.75) {
                  window.scrollTo(0, Math.max(0, Math.round(window.scrollY + topInWin - referenceY())));
                }
              }
            }
            return true;
          }
          function offsetFromRangeInDoc(doc, range) {
            if (!doc || !range || !range.startContainer || range.startContainer.nodeType !== Node.TEXT_NODE) { return null; }
            var walker = bodyWalker(doc), count = 0, node;
            while ((node = walker.nextNode()) !== null) {
              if (node === range.startContainer) { return count + range.startOffset; }
              count += node.length;
            }
            return null;
          }
          function speechStartOffset(resource, mode, x, y) {
            var res = Number(resource) || 0;
            if (mode === 'point' && x !== null && y !== null) {
              var list = frames();
              for (var i = 0; i < list.length; i++) {
                var rect = list[i].getBoundingClientRect();
                if (y >= rect.top && y < rect.bottom) {
                  var fDoc = list[i].contentDocument;
                  var r = fDoc && fDoc.caretRangeFromPoint ? fDoc.caretRangeFromPoint(x - rect.left, y - rect.top) : null;
                  var off = offsetFromRangeInDoc(fDoc, r);
                  if (off !== null) {
                    return JSON.stringify({ resource: Number(list[i].getAttribute('data-resource')), offset: off, source: 'point' });
                  }
                }
              }
              if (!list.length && document.caretRangeFromPoint) {
                var pr = document.caretRangeFromPoint(x, y);
                var poff = offsetFromRangeInDoc(document, pr);
                if (poff !== null) { return JSON.stringify({ resource: res, offset: poff, source: 'point' }); }
              }
            }
            if (window.qlOffsetAtCurrentColumn && !frames().length) {
              return JSON.stringify({ resource: res, offset: window.qlOffsetAtCurrentColumn(), source: 'viewport' });
            }
            var pos = offsetOfFirstVisibleText();
            if (pos) { return JSON.stringify({ resource: pos.resource, offset: pos.offset, source: 'viewport' }); }
            return JSON.stringify({ resource: res, offset: 0, source: 'start' });
          }
          function stopAutoScroll() {
            if (autoScrollFrame !== null) { cancelAnimationFrame(autoScrollFrame); autoScrollFrame = null; }
          }
          function startAutoScroll(speed) {
            stopAutoScroll();
            var pxPerSec = Number(speed) || 60;
            var last = 0;
            function step(ts) {
              if (!last) { last = ts; }
              var elapsed = Math.min(50, ts - last);
              last = ts;
              window.scrollBy(0, pxPerSec * elapsed / 1000);
              if (window.scrollY + window.innerHeight < document.documentElement.scrollHeight - 1) {
                autoScrollFrame = requestAnimationFrame(step);
              } else {
                autoScrollFrame = null;
              }
            }
            autoScrollFrame = requestAnimationFrame(step);
          }

        """#
}
