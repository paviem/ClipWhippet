import AppKit
import Testing
@testable import ClipWhippetCore

/// Each test gets its own named pasteboard so nothing touches the real clipboard.
@MainActor
private func withPasteboard(_ body: (NSPasteboard) throws -> Void) rethrows {
    let pb = NSPasteboard(name: .init("ClipWhippetTests-\(UUID().uuidString)"))
    defer { pb.releaseGlobally() }
    pb.clearContents()
    try body(pb)
}

@MainActor
@Suite struct PasteboardReaderTests {
    @Test func plainText() {
        withPasteboard { pb in
            pb.setString("hello there", forType: .string)
            #expect(PasteboardReader.read(pb)?.payload == .text("hello there"))
        }
    }

    @Test func whitespaceOnlyIsIgnored() {
        withPasteboard { pb in
            pb.setString("  \n\t ", forType: .string)
            #expect(PasteboardReader.read(pb) == nil)
        }
    }

    @Test func concealedItemsAreSkipped() {
        withPasteboard { pb in
            pb.declareTypes([.string, PasteboardReader.concealedType], owner: nil)
            pb.setString("hunter2", forType: .string)
            pb.setData(Data(), forType: PasteboardReader.concealedType)
            #expect(PasteboardReader.read(pb) == nil)
        }
    }

    @Test func transientItemsAreSkipped() {
        withPasteboard { pb in
            pb.declareTypes([.string, PasteboardReader.transientType], owner: nil)
            pb.setString("temp", forType: .string)
            pb.setData(Data(), forType: PasteboardReader.transientType)
            #expect(PasteboardReader.read(pb) == nil)
        }
    }

    @Test func singleLinkBecomesURL() {
        withPasteboard { pb in
            pb.setString("  https://example.com/a?b=1 \n", forType: .string)
            #expect(PasteboardReader.read(pb)?.payload == .url("https://example.com/a?b=1"))
        }
    }

    @Test func linkInsideTextStaysText() {
        withPasteboard { pb in
            pb.setString("see https://example.com", forType: .string)
            #expect(PasteboardReader.read(pb)?.kind == .text)
        }
    }

    @Test func rtfBecomesRichText() {
        withPasteboard { pb in
            let rtf = Data("{\\rtf1\\ansi {\\b bold} text}".utf8)
            pb.declareTypes([.rtf, .string], owner: nil)
            pb.setData(rtf, forType: .rtf)
            pb.setString("bold text", forType: .string)
            #expect(PasteboardReader.read(pb)?.payload == .richText(plain: "bold text", data: rtf, type: "public.rtf"))
        }
    }

    @Test func fileURLsBecomeFiles() {
        withPasteboard { pb in
            pb.writeObjects([URL(fileURLWithPath: "/tmp/a.txt") as NSURL, URL(fileURLWithPath: "/tmp/b.txt") as NSURL])
            #expect(PasteboardReader.read(pb)?.payload == .files(["/tmp/a.txt", "/tmp/b.txt"]))
        }
    }

    @Test func imageOnly() {
        withPasteboard { pb in
            let png = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
                NSColor.red.setFill(); rect.fill(); return true
            }.tiffRepresentation!
            pb.setData(png, forType: .tiff)
            #expect(PasteboardReader.read(pb)?.kind == .image)
        }
    }

    @Test func textBeatsImage() {
        withPasteboard { pb in
            pb.declareTypes([.string, .tiff], owner: nil)
            pb.setString("words", forType: .string)
            pb.setData(Data([1, 2, 3]), forType: .tiff)
            #expect(PasteboardReader.read(pb)?.kind == .text)
        }
    }

    @Test func sourceIsKept() {
        withPasteboard { pb in
            pb.setString("x", forType: .string)
            let source = SourceApp(bundleID: "com.apple.Safari", name: "Safari")
            #expect(PasteboardReader.read(pb, source: source)?.source == source)
        }
    }
}

@Suite struct PrivacyFilterTests {
    @Test func blocksPasswordManagers() {
        let filter = PrivacyFilter()
        #expect(!filter.allows(sourceBundleID: "com.1password.1password"))
        #expect(!filter.allows(sourceBundleID: "com.apple.Passwords"))
        #expect(filter.allows(sourceBundleID: "com.apple.Safari"))
        #expect(filter.allows(sourceBundleID: nil))
    }
}
