//
//  AVFoundationTTSEngineRangeTests.swift
//  HoneycrispTests
//
//  Created on 2026-10-28.
//

import AVFoundation
import Foundation
@testable import Honeycrisp
import XCTest

final class AVFoundationTTSEngineRangeTests: XCTestCase {
    @MainActor
    func testStaleUtteranceWordCallbackIsSuppressedWhenNotPlaying() {
        final class SpyDelegate: TTSEngineDelegate {
            var wordCallbackCount = 0
            func ttsEngineDidStartUtterance(_ engine: TTSEngine) {}
            func ttsEngineDidFinishUtterance(_ engine: TTSEngine) {}
            func ttsEngine(_ engine: TTSEngine, willSpeakWordRange range: Range<String.Index>, in text: String) {
                wordCallbackCount += 1
            }
        }

        let engine = AVFoundationTTSEngine()
        let spy = SpyDelegate()
        engine.delegate = spy

        let staleUtterance = AVSpeechUtterance(string: "Hello world")
        engine.speechSynthesizer(
            AVSpeechSynthesizer(),
            willSpeakRangeOfSpeechString: NSRange(location: 0, length: 5),
            utterance: staleUtterance
        )

        XCTAssertEqual(spy.wordCallbackCount, 0)
    }
    func testRangeNearEndOfEmojiTextIsAccepted() {
        // "Hi \u{1F600} there" has 10 Characters but 11 UTF-16 code units (emoji is 2 units).
        // "there" is at location 6, length 5.
        let text = "Hi \u{1F600} there"
        let nsRange = NSRange(location: 6, length: 5)
        let range = AVFoundationTTSEngine.stringRange(for: nsRange, in: text)
        XCTAssertNotNil(range)
        if let range {
            XCTAssertEqual(String(text[range]), "there")
        }
    }

    func testCombiningSequenceRange() {
        let text = "e\u{0301}x"
        let nsRange = NSRange(location: 0, length: 2)
        let range = AVFoundationTTSEngine.stringRange(for: nsRange, in: text)
        XCTAssertNotNil(range)
        if let range {
            XCTAssertEqual(String(text[range]), "e\u{0301}")
        }
    }

    func testOutOfBoundsRangeIsNil() {
        let text = "abc"
        let nsRange = NSRange(location: 3, length: 10)
        let range = AVFoundationTTSEngine.stringRange(for: nsRange, in: text)
        XCTAssertNil(range)
    }

    func testNotFoundIsNil() {
        let text = "abc"
        let nsRange = NSRange(location: NSNotFound, length: 0)
        let range = AVFoundationTTSEngine.stringRange(for: nsRange, in: text)
        XCTAssertNil(range)
    }

    func testDelegateCallbacksFromBackgroundQueueAreSafe() {
        let expectation = expectation(description: "Background delegate callbacks completed")
        Task { @MainActor in
            let engine = AVFoundationTTSEngine()
            let staleUtterance = AVSpeechUtterance(string: "Hello world")
            let synthesizer = AVSpeechSynthesizer()
            DispatchQueue.global(qos: .userInitiated).async {
                engine.speechSynthesizer(synthesizer, didStart: staleUtterance)
                engine.speechSynthesizer(
                    synthesizer,
                    willSpeakRangeOfSpeechString: NSRange(location: 0, length: 5),
                    utterance: staleUtterance
                )
                engine.speechSynthesizer(synthesizer, didFinish: staleUtterance)
                engine.speechSynthesizer(synthesizer, didCancel: staleUtterance)
                expectation.fulfill()
            }
        }
        wait(for: [expectation], timeout: 5.0)
    }
}
