import Foundation

/// Assembles the single `window.honeycrispHost` JS core with a strategy-specific adapter.
enum FlowJSCore {
    /// Wraps `adapterJS` (which must define `var adapter = { ... }`) with the shared walker,
    /// search, speech, settle guard, and unified `{v: 1, type: ...}` event posting.
    static func build(adapterJS: String) -> String {
        """
        (function () {
        'use strict';

        function postHostEvent(type, payload) {
            var handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.hostEvent;
            if (!handler) return;
            var msg = Object.assign({ v: 1, type: type }, payload || {});
            handler.postMessage(JSON.stringify(msg));
        }

        \(adapterJS)
        \(FlowJSWalker.source)
        \(FlowJSSearch.source)
        \(FlowJSSpeech.source)
        \(FlowJSSettle.source)
        \(hostExportJS)

        if (adapter.init) adapter.init();
        })();
        """
    }

    private static let hostExportJS = """
        window.honeycrispHost = {
            offsetOfFirstVisibleText: offsetOfFirstVisibleText,
            pageLocation: pageLocation,
            selectedText: selectedText,
            setSearchTerm: setSearchTerm,
            activateHitAtOffset: activateHitAtOffset,
            speechStartOffset: speechStartOffset,
            speechHighlight: speechHighlight,
            clearSpeechHighlight: clearSpeechHighlight,
            speechClear: clearSpeechHighlight,
            startAutoScroll: startAutoScroll,
            stopAutoScroll: stopAutoScroll,
            applyUserCSS: applyUserCSS,
            registerSectionMountHook: registerSectionMountHook,
            ensureResident: function (res) {
                return adapter.ensureResident ? adapter.ensureResident(res) : Promise.resolve(true);
            },
            restoreTo: function (res, offset, fraction) {
                return adapter.restoreTo(res, offset, fraction);
            },
            scrollToFragment: function (res, fragment) {
                return adapter.scrollToFragment(res, fragment);
            },
            scrollToChapterEnd: function (res) {
                return adapter.scrollToChapterEnd(res);
            },
            reconcile: function () {
                return adapter.reconcile ? adapter.reconcile() : 0;
            },
            reveal: function () {
                if (adapter.reveal) adapter.reveal();
            }
        };
        """
}
