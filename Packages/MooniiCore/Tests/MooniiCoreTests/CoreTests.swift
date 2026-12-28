import XCTest
@testable import MooniiCore

final class CoreTests: XCTestCase {
    func testAES() throws {
        // Vecteur FIPS-197.
        let key = (0..<16).map { UInt8($0) }
        let plain = (0..<16).map { UInt8($0 * 0x11) }
        let zero = [UInt8](repeating: 0, count: 16)
        let aes = try AES128(key: key)
        let cipher = aes.encryptCBC(plain, iv: zero)
        XCTAssertEqual(Hex.string(cipher), "69c4e0d86a7b0430d8cdb78070b4c55a")
        XCTAssertEqual(aes.decryptCBC(cipher, iv: zero), plain)
    }

    func testHashes() {
        XCTAssertEqual(SHA1.hex("abc"), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(CRC32.of(Data("123456789".utf8)), 0xCBF43926)
        XCTAssertEqual(UUID.v5(namespace: .urlNamespace, name: "https://example.com/").version, 5)
    }

    func testPauseCountsAndCancelWins() throws {
        let control = TransferControl()
        control.pause()
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertGreaterThan(control.pausedDuration, 0.04)
        control.cancel()
        XCTAssertThrowsError(try control.checkpoint())
    }

    func testClock() {
        var clock = JobClock(estimates: [(.convert, 60), (.voice, 10), (.copy, 200)])
        XCTAssertEqual(clock.remaining(at: 0), 270)
        clock.start(.convert, at: 0)
        clock.update(0.5)
        XCTAssertEqual(clock.remaining(at: 20), 20 + 210)
        clock.start(.copy, at: 50)
        XCTAssertEqual(clock.remaining(at: 50, override: 100), 110)
        clock.start(.voice, at: 50)
        clock.finish(at: 60)
        XCTAssertEqual(clock.remaining(at: 60), 0)
    }

    func testRate() {
        var meter = RateMeter(window: 4)
        XCTAssertNil(meter.rate)
        for i in 0...10 { meter.add(bytes: i * 340_000, at: Double(i)) }
        XCTAssertEqual(meter.rate!, 340_000, accuracy: 1)
    }

    func testFormats() {
        XCTAssertEqual(Format.duration(41), "41 s")
        XCTAssertEqual(Format.duration(129), "2 min 09")
        XCTAssertEqual(Format.duration(3900), "1 h 05")
        XCTAssertEqual(Format.bytes(52_400_000), "52,4 Mo")
        XCTAssertEqual(Format.rate(340_000), "340 Ko/s")
    }

    func testFeed() throws {
        let xml = """
        <?xml version="1.0"?><rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>Les contes</title>
        <image><url>https://x.fr/c.jpg</url><title>Autre</title></image>
        <item><title>Deux &amp; demi</title><guid>b</guid><itunes:duration>12:30</itunes:duration><enclosure url="/b.mp3" type="audio/mpeg" length="9000000"/></item>
        <item><title>Bande-annonce</title><enclosure url="/t.mp3" type="audio/mpeg"/></item>
        <item><title><![CDATA[Un]]></title><guid>a</guid><itunes:title>Autre</itunes:title><itunes:duration>754</itunes:duration><enclosure url="https://x.fr/a.mp3" type="audio/mpeg"/></item>
        <item><title>Un bis</title><guid>a</guid><enclosure url="https://x.fr/a2.mp3" type="audio/mpeg"/></item>
        </channel></rss>
        """
        let feed = try PodcastFeed.parse(Data(xml.utf8), feed: URL(string: "https://x.fr/rss")!)
        XCTAssertEqual(feed.title, "Les contes")
        XCTAssertEqual(feed.episodes.map(\.title), ["Un", "Deux & demi"])
        XCTAssertEqual(feed.episodes.map(\.duration), [754, 750])
        XCTAssertEqual(feed.episodes[1].url.absoluteString, "https://x.fr/b.mp3")
        XCTAssertEqual(feed.coverURL?.absoluteString, "https://x.fr/c.jpg")
        XCTAssertEqual(try PodcastFeed.appleID(URL(string: "https://podcasts.apple.com/fr/podcast/x/id123")!), "123")
        XCTAssertThrowsError(try PodcastFeed.appleID(URL(string: "https://podcasts.apple.com/fr/podcast/x/id123?i=4")!))
        XCTAssertThrowsError(try PodcastFeed.validate("ftp://x"))
    }

    func testBitrateNeverGrows() {
        XCTAssertEqual(MP3File.bitrate(target: 64, sourceBytes: 16_000 * 600, seconds: 600), 64) // source à 128
        XCTAssertEqual(MP3File.bitrate(target: 96, sourceBytes: 8_000 * 600, seconds: 600), 64) // source à 64
        XCTAssertEqual(MP3File.bitrate(target: 48, sourceBytes: 3_000 * 600, seconds: 600), 32) // source à 24
        XCTAssertEqual(MP3File.bitrate(target: 64, sourceBytes: 0, seconds: 0), 64)
    }

    func testPrefix() {
        XCTAssertEqual(TitlePrefix().apply(3, to: "Le phare"), "Le phare")
        XCTAssertEqual(TitlePrefix(word: "Chapitre").apply(3, to: "Le phare"), "Chapitre 3 : Le phare")
        XCTAssertEqual(TitlePrefix(word: "Chapitre").apply(3, to: " "), "Chapitre 3")
        XCTAssertEqual(TitlePrefix(word: "").apply(3, to: "Le phare"), "3. Le phare")
    }

    func testRepairedNames() {
        XCTAssertEqual(FileName.repaired("Le d‚but des m‚saventures de l'oncle Andrew"), "Le début des mésaventures de l'oncle Andrew")
        XCTAssertEqual(FileName.repaired("La derniŠre fˆte – No‰l"), "La dernière fête – Noël")
        XCTAssertEqual(FileName.repaired("Partie 1 – L'été… encore"), "Partie 1 – L'été… encore")
        XCTAssertEqual(FileName.repaired("Œdipe, Marie"), "Œdipe, Marie")
    }

    func testCleanedNames() {
        XCTAssertEqual(PackContents.cleaned("01.mp3 item"), "01")
        XCTAssertEqual(PackContents.cleaned("00 Intro.mp3 Stage node"), "00 Intro")
        XCTAssertEqual(PackContents.cleaned("Saison 1"), "Saison 1")
    }

    func testGatherAndPlaceMany() throws {
        var marks = BlockMarks(), order = ["a", "b", "c", "d", "e"]
        func plan() -> String { marks.sections(order).map { $0.title + "=" + $0.ids.joined() }.joined(separator: " ") }
        marks.gather(["b", "d"], in: &order)
        XCTAssertEqual(plan(), "Partie 2=a Partie 1=bd Partie 3=ce")
        marks.clear()
        marks.place(["a", "c"], before: "e", in: &order)
        XCTAssertEqual(order.joined(), "bdace")
        marks.start(at: "a", title: "Deux", in: order)
        marks.gather(["a", "b"], in: &order)
        XCTAssertEqual(plan(), "Partie 2=ba Partie 1=d Deux=ce")
        // Les brouillons sont enregistrés tels quels.
        XCTAssertEqual(try JSONDecoder().decode(BlockMarks.self, from: JSONEncoder().encode(marks)), marks)
    }

    func testTea() throws {
        let plain = (0..<512).map { UInt8($0 * 7 % 256) }
        let cipher = StoryCipher.encryptLuniiV2Head(Data(plain))
        XCTAssertNotEqual(Array(cipher), plain)
        XCTAssertEqual(Array(try StoryCipher.decryptLuniiV2Head(cipher)), plain)
    }

    func testTitleOfBoxCopies() {
        func title(_ name: String) -> String { StoryPreparer.displayTitle(URL(fileURLWithPath: "/x/" + name)) }
        XCTAssertEqual(title("23023030A1B2.Mon titre.49d73975.zip"), "Mon titre")
        XCTAssertEqual(title("Mon titre.49d73975.plain.pk"), "Mon titre")
        XCTAssertEqual(title("Le loup.zip"), "Le loup")
    }

    func testAppRelease() throws {
        func release(_ tag: String, _ page: String = "https://github.com/a-mnt/Moonii/releases/tag/x") throws -> AppRelease {
            try AppRelease.read(JSONSerialization.data(withJSONObject: ["tag_name": tag, "html_url": page, "body": " Notes \n"]), repository: "a-mnt/Moonii")
        }
        XCTAssertEqual(try release("v0.3.0").version, "0.3.0")
        XCTAssertEqual(try release("v0.3.0").notes, "Notes")
        XCTAssertTrue(try release("v0.10").isNewer(than: "0.9.5"))
        XCTAssertFalse(try release("v0.2.1").isNewer(than: "0.2.1"))
        XCTAssertFalse(try release("0.2").isNewer(than: "0.2.0"))
        XCTAssertThrowsError(try release("bientôt"))
        XCTAssertThrowsError(try release("v9", "https://exemple.fr/a-mnt/Moonii/releases/tag/x"))
    }

    func testDetectPrefix() {
        let one = TitlePrefix.detect([["Chapitre 1 : Le phare", "Chapitre 2"], ["Chapitre 3 : La mer"]])
        XCTAssertEqual(one?.prefix, TitlePrefix(word: "Chapitre", restarts: false))
        XCTAssertEqual(one?.titles, [["Le phare", ""], ["La mer"]])
        XCTAssertEqual(TitlePrefix.detect([["1. A", "2. B"], ["1. C"]])?.prefix, TitlePrefix(word: "", restarts: true))
        XCTAssertNil(TitlePrefix.detect([["Chapitre 1 : A", "Autre"]]))
        XCTAssertNil(TitlePrefix.detect([["Le phare"]]))
    }

    func testBlocks() {
        var marks = BlockMarks(), order = ["a", "b", "c", "d", "e"]
        func plan() -> String { marks.sections(order).map { $0.title + "=" + $0.ids.joined() }.joined(separator: " ") }
        XCTAssertEqual(plan(), "=abcde")
        marks.start(at: "c", title: "Deux", in: order)
        XCTAssertEqual(plan(), "Partie 1=ab Deux=cde")
        marks.shift("b", by: 1, in: &order) // franchit la limite
        XCTAssertEqual(plan(), "Partie 1=a Deux=bcde")
        marks.shift("b", by: 1, in: &order) // la marque reste en tête du bloc
        XCTAssertEqual(plan(), "Partie 1=a Deux=cbde")
        marks.shift("c", by: -1, in: &order)
        XCTAssertEqual(plan(), "Partie 1=ac Deux=bde")
        marks.place("e", before: "a", in: &order)
        XCTAssertEqual(plan(), "Partie 1=eac Deux=bd")
        marks.shiftBlock("b", by: -1, in: &order)
        XCTAssertEqual(plan(), "Deux=bd Partie 1=eac")
        marks.remove("b", from: &order)
        XCTAssertEqual(plan(), "Deux=d Partie 1=eac")
        marks.remove("d", from: &order) // le bloc vide disparaît
        XCTAssertEqual(plan(), "Partie 1=eac")
        marks.group(by: 2, order, in: order)
        XCTAssertEqual(plan(), "Partie 1=ea Partie 2=c")
        marks.dissolve("e", in: order)
        XCTAssertEqual(plan(), "Partie 2=eac")
        marks.dissolve("e", in: order)
        XCTAssertEqual(plan(), "=eac")
    }

    func testBoxProbe() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("LUNII")
        defer { try? fm.removeItem(at: root.deletingLastPathComponent()) }
        XCTAssertEqual(BoxProbe.look(at: root), .failed(code: 2))
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertEqual(BoxProbe.look(at: root), .other(names: []))
        try Data().write(to: root.appendingPathComponent(".pi"))
        XCTAssertEqual(BoxProbe.look(at: root), .other(names: [".pi"]))
        XCTAssertTrue(BoxProbe.look(at: root).explanation(volume: "LUNII")!.contains("identité (.md) manque"))
        try Data().write(to: root.appendingPathComponent(".md"))
        XCTAssertEqual(BoxProbe.look(at: root), .lunii)
        XCTAssertNil(BoxProbe.lunii.explanation(volume: "LUNII"))
        try Data().write(to: root.appendingPathComponent(".mdf"))
        XCTAssertEqual(BoxProbe.look(at: root), .flam)
        XCTAssertTrue(BoxProbe.looksLikeBox(URL(fileURLWithPath: "/Volumes/LUNII 1")))
        XCTAssertFalse(BoxProbe.looksLikeBox(URL(fileURLWithPath: "/Volumes/Luniistore")))
    }

    private func fakeFlam() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("FLAM")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("str"), withIntermediateDirectories: true)
        try Data([1]).write(to: root.appendingPathComponent(".mdf"))
        for i in 0..<20 { try Data(repeating: UInt8(i), count: 100_000 + i).write(to: root.appendingPathComponent("str/\(i).mp3")) }
        return root
    }

    func testBoxTest() throws {
        let root = try fakeFlam(), str = root.appendingPathComponent("str")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let good = try BoxTest.run(root, control: TransferControl()) { _, _ in }
        XCTAssertEqual(good.verdict, .good)
        XCTAssertEqual(good.files, 21)
        XCTAssertFalse(good.text.contains(root.path))
        XCTAssertLessThan(try BoxTest.run(root, limit: 300_000, control: TransferControl()) { _, _ in }.files, 6)
        // Le disque disparaît en cours de route.
        var cut = false
        let lost = try BoxTest.run(root, control: TransferControl()) { _, bytes in
            if bytes > 500_000, !cut { cut = true; try? FileManager.default.moveItem(at: root, to: root.appendingPathExtension("parti")) }
        }
        XCTAssertEqual(lost.verdict, .vanished)
        try FileManager.default.moveItem(at: root.appendingPathExtension("parti"), to: root)
        // Un contenu qui change d'une lecture à l'autre.
        var once = false
        let odd = try BoxTest.run(root, control: TransferControl()) { fraction, _ in
            if fraction > 0.9, !once {
                once = true
                for i in 0..<20 { try? Data(repeating: 99, count: 100_000 + i).write(to: str.appendingPathComponent("\(i).mp3")) }
            }
        }
        XCTAssertEqual(odd.verdict, .unstable)
        let control = TransferControl(); control.cancel()
        XCTAssertThrowsError(try BoxTest.run(root, control: control) { _, _ in })
        try FileManager.default.removeItem(at: root.appendingPathComponent(".mdf"))
        guard case .unreadable = try BoxTest.run(root, control: TransferControl(), progress: { _, _ in }).verdict else { return XCTFail() }
    }

    func testSameFile() throws {
        let dir = FileManager.default.temporaryDirectory, a = dir.appendingPathComponent(UUID().uuidString), b = dir.appendingPathComponent(UUID().uuidString)
        defer { for url in [a, b] { try? FileManager.default.removeItem(at: url) } }
        var data = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0) })
        try data.write(to: a); try data.write(to: b)
        XCTAssertTrue(try DeviceReader.same(a, b, control: TransferControl()) { _ in })
        try (data + [0]).write(to: b); XCTAssertFalse(try DeviceReader.same(a, b, control: TransferControl()) { _ in })
        try data.dropLast().write(to: b); XCTAssertFalse(try DeviceReader.same(a, b, control: TransferControl()) { _ in })
        data[150_000] ^= 1
        try data.write(to: b); XCTAssertFalse(try DeviceReader.same(a, b, control: TransferControl()) { _ in })
    }

    func testFollow() {
        func podcast(_ ids: [String]) -> Podcast {
            Podcast(title: "P", coverURL: nil, episodes: ids.map { PodcastEpisode(id: $0, title: $0, url: URL(string: "https://x/" + $0)!, duration: nil, bytes: nil, announcement: nil) },
                    feed: URL(string: "https://x")!)
        }
        var follow = FollowedPodcast(podcast(["a", "b"]))
        XCTAssertEqual(follow.update(podcast(["a", "b"]), packed: []), 0)
        XCTAssertEqual(follow.update(podcast(["a", "b", "c", "d"]), packed: ["d"]), 1)
        XCTAssertEqual(follow.fresh, ["c"])
        XCTAssertEqual(follow.update(podcast(["a", "b", "c", "d", "e"]), packed: ["d"]), 1)
        follow.markPacked(["c"])
        XCTAssertEqual(follow.fresh, ["e"])
        follow.markSeen()
        XCTAssertEqual(follow.update(podcast(["a", "b", "c", "e"]), packed: ["c"]), 0)
    }

    func testUnsafePaths() {
        for bad in ["../a", "/a", "a/../b", "a//b", "a\\b", ""] { XCTAssertFalse(isSafePath(bad), bad) }
        XCTAssertTrue(isSafePath("rf/000/ABCDEF12"))
    }
}

private extension UUID { var version: Int { Int(bytes[6] >> 4) } }
