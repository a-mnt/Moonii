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

    /// Son de synthèse, pour mesurer sans fichier.
    private struct Tone: PCMSource {
        let rate: Double, length: TimeInterval, channels: Int
        let wave: (Double) -> Float
        func read(from start: TimeInterval, _ each: ([UnsafePointer<Float>], Int) throws -> Bool) throws {
            var at = Int((start * rate).rounded())
            let end = Int(length * rate)
            while at < end {
                let part = (at..<min(end, at + 5000)).map { wave(Double($0) / rate) }
                let more = try part.withUnsafeBufferPointer { b in try each([UnsafePointer<Float>](repeating: b.baseAddress!, count: channels), part.count) }
                if !more { return }
                at += part.count
            }
        }
    }
    private func tone(_ level: Double, seconds: Double = 12, channels: Int = 1, rate: Double = 44100) -> Tone {
        Tone(rate: rate, length: seconds, channels: channels) { Float(sin(2 * .pi * 997 * $0) * pow(10, level / 20)) }
    }

    func testLoudness() throws {
        // Repère de la norme : un sinus de 997 Hz à 0 dB sur un canal vaut -3,01 LUFS.
        for (level, rate) in [(-30.0, 44100.0), (-25, 48000), (-20, 22050)] {
            XCTAssertEqual(try Loudness.correction(tone(level, channels: 2, rate: rate), control: TransferControl()), min(15, Loudness.target - (level - 3.01)), accuracy: 0.1)
        }
        // Écart inaudible, silence, plafond.
        XCTAssertEqual(try Loudness.correction(tone(-14.4), control: TransferControl()), 0)
        XCTAssertEqual(try Loudness.correction(tone(-160), control: TransferControl()), 0)
        XCTAssertEqual(try Loudness.correction(tone(-60), control: TransferControl()), 15)
        // Un long silence au milieu ne fausse pas la mesure.
        let holes = Tone(rate: 44100, length: 20, channels: 1) { $0 > 5 && $0 < 15 ? 0 : Float(sin(2 * .pi * 997 * $0) * 0.1) }
        XCTAssertEqual(try Loudness.correction(holes, control: TransferControl()), Loudness.target + 23.01, accuracy: 0.3)
    }

    func testSoundConversion() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
        defer { try? FileManager.default.removeItem(at: file) }
        // Faible, avec des pointes : le volume monte, sans dépasser le plafond.
        let spiky = Tone(rate: 48000, length: 20, channels: 2) { t in
            Float(sin(2 * .pi * 300 * t) * (t.truncatingRemainder(dividingBy: 1) < 0.002 ? 0.9 : 0.05))
        }
        let gain = try Loudness.correction(spiky, control: TransferControl())
        XCTAssertGreaterThan(gain, 5)
        try Loudness.convert(spiky, gain: gain, to: file, kbps: 96, control: TransferControl()) { _ in }
        XCTAssertTrue(MP3File.isDeviceReady(Array(try Data(contentsOf: file))))
        let made = try MP3Source(file, control: TransferControl())
        XCTAssertEqual(made.length, 20, accuracy: 0.1)
        var peak: Float = 0
        try made.read(from: 0) { planes, count in for i in 0..<count { peak = max(peak, abs(planes[0][i])) }; return true }
        XCTAssertLessThan(peak, 0.99)
        XCTAssertEqual(try Loudness.correction(made, control: TransferControl()), 0)

        // Coupe : la note change toutes les secondes, on retrouve celles du milieu.
        let steps = Tone(rate: 44100, length: 30, channels: 1) { Float(sin(2 * .pi * (200 + 50 * $0.rounded(.down)) * $0) * 0.3) }
        let clip = SoundClip(from: 5, to: 25, head: 2, tail: 3)
        try Loudness.convert(steps, clip: clip, gain: 0, to: file, kbps: 128, control: TransferControl()) { _ in }
        let cut = try MP3Source(file, control: TransferControl())
        XCTAssertEqual(cut.length, 15, accuracy: 0.1)
        for (at, expected) in [(0.5, 550.0), (7.5, 900), (14.2, 1250)] {
            var samples: [Float] = []
            try cut.read(from: at) { planes, count in samples += (0..<count).map { planes[0][$0] }; return samples.count < 8820 }
            let turns = zip(samples.prefix(8820), samples.prefix(8820).dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
            XCTAssertEqual(Double(turns) * 5, expected, accuracy: 12)
        }
        XCTAssertThrowsError(try Loudness.convert(steps, clip: SoundClip(head: 20, tail: 9.5), gain: 0, to: file, kbps: 96, control: TransferControl()) { _ in })
        XCTAssertNil(SoundClip(from: 5, to: 6, head: 0.5).range(in: 100))
    }

    func testUsbHealth() {
        // Branchement normal : le disque s'ouvre en quelques secondes, puis la boîte est éjectée.
        var normal = UsbHealth()
        for t in 0..<4 { normal.observe([1], mounted: false, at: Double(t)) }
        XCTAssertEqual(normal.verdict, .fine)
        for t in 4..<20 { normal.observe([1], mounted: true, at: Double(t)) }
        for t in 20..<200 { normal.observe(t < 100 ? [1] : [], mounted: false, at: Double(t)) }
        XCTAssertEqual(normal.verdict, .fine)
        // Reconnexions en rafale, comme sur la Lunii d'Alex.
        var broken = UsbHealth()
        broken.observe([1], mounted: false, at: 0); broken.observe([2], mounted: false, at: 2)
        XCTAssertEqual(broken.verdict, .unstable)
        for t in 3..<50 { broken.observe([], mounted: false, at: Double(t)) }
        XCTAssertEqual(broken.verdict, .unstable)
        broken.observe([], mounted: false, at: 70)
        XCTAssertEqual(broken.verdict, .fine)
        // Disparue toute seule avant d'avoir été ouverte.
        var gone = UsbHealth()
        for t in 0..<12 { gone.observe([1], mounted: false, at: Double(t)) }
        for t in 12..<18 { gone.observe([], mounted: false, at: Double(t)) }
        XCTAssertEqual(gone.verdict, .unstable)
        // Présente, sans disque.
        var silent = UsbHealth()
        for t in 0..<25 { silent.observe([7], mounted: false, at: Double(t)) }
        XCTAssertEqual(silent.verdict, .silent)
        silent.observe([7], mounted: true, at: 30)
        XCTAssertEqual(silent.verdict, .fine)
        XCTAssertEqual(UsbBox(vendor: 1155, product: 41793), .lunii)
        XCTAssertNil(UsbBox(vendor: 1155, product: 1))
    }

    func testChaptersOfOtherFiles() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for bytes in [[], [1, 2, 3], [UInt8](repeating: 0, count: 100), Array("\0\0\0\u{8}moov".utf8), Array("\0\0\u{1}\0moov".utf8)] {
            try Data(bytes).write(to: file)
            XCTAssertEqual(AudioChapters.read(file), [])
        }
    }

    func testPackSource() {
        let all = ["a", "b", "c", "d", "e"].map { PodcastEpisode(id: $0, title: $0, url: URL(string: "https://x/" + $0)!, duration: nil, bytes: nil) }
        var source = PackSource(feed: URL(string: "https://x")!, ids: ["b", "c"])
        // Seulement ce qui est paru après, pas l'ancien épisode laissé de côté.
        XCTAssertEqual(source.fresh(in: all).map(\.id), ["d", "e"])
        source.add(["d", "e", "d"])
        XCTAssertEqual(source.ids, ["b", "c", "d", "e"])
        XCTAssertEqual(source.fresh(in: all), [])
        XCTAssertEqual(PackSource(feed: source.feed, ids: ["z"]).fresh(in: all), [])
    }

    func testTitleColors() throws {
        XCTAssertEqual(TitleColors.plain.contrast, 21, accuracy: 0.01)
        XCTAssertEqual(TitleColors(json: TitleColors(text: 0xFFB700, back: 0x00000A).json), TitleColors(text: 0xFFB700, back: 0x00000A))
        for _ in 0..<200 {
            let list = TitleColors.series(30)
            XCTAssertEqual(list.count, 30)
            XCTAssertTrue(list.allSatisfy { $0.contrast >= 7 })
            XCTAssertTrue(zip(list, list.dropFirst()).allSatisfy { $0.back != $1.back })
        }
        XCTAssertTrue(TitleColors.series(0).isEmpty)
    }

    func testColorPalette() throws {
        // Un dégradé entre deux teintes, comme le bord des lettres.
        func mix(_ a: [Int], _ b: [Int]) -> RGBImage {
            var pixels: [UInt8] = []
            for i in 0..<320 * 240 {
                for c in 0..<3 { pixels.append(UInt8(a[c] + (b[c] - a[c]) * (i % 320) / 319)) }
            }
            return RGBImage(width: 320, height: 240, pixels: pixels)
        }
        let title = mix([0x66, 0x11, 0x11], [0xFF, 0xEE, 0xDD]), gray = DeviceImage.bmpRLE4(title), color = DeviceImage.bmpRLE4(title, color: true)
        XCTAssertTrue(DeviceImage.isReadyBMP(color))
        XCTAssertEqual(color.count, gray.count)
        // Seule la palette change.
        XCTAssertEqual(color.prefix(54), gray.prefix(54))
        XCTAssertEqual(color.dropFirst(118), gray.dropFirst(118))
        XCTAssertNotEqual(color, gray)
        let last = Array(color)[114..<118]
        XCTAssertTrue(last.elementsEqual([last[114], last[115], last[116], 0]) && last[116] > last[114])
        // Blanc sur noir, ou illustration aux couleurs variées : rien ne change.
        XCTAssertEqual(DeviceImage.bmpRLE4(mix([0, 0, 0], [255, 255, 255]), color: true), DeviceImage.bmpRLE4(mix([0, 0, 0], [255, 255, 255])))
        let photo = RGBImage(width: 320, height: 240, pixels: (0..<320 * 240).flatMap { i -> [UInt8] in i % 2 == 0 ? [200, 0, 0] : [0, 100, 0] })
        XCTAssertEqual(DeviceImage.bmpRLE4(photo, color: true), DeviceImage.bmpRLE4(photo))
    }

    /// Images de test : le texte et le style, pour vérifier ce qui a été dessiné.
    private struct Plain: PackMedia {
        func image(_ data: Data, _ size: ImageSize) throws -> RGBImage { RGBImage(width: 1, height: 1, pixels: [0, 0, 0]) }
        func audio(from source: URL, to target: URL, control: TransferControl, progress: (Double) -> Void) throws {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: source, to: target)
        }
        func coverScreen(cover: Data?, title: String, style: TitleStyle) throws -> Data { try cover ?? titleScreen(title, style: style) }
        func titleScreen(_ text: String, style: TitleStyle) throws -> Data { Data("\(text)|\(style.font)|\(style.colors.text)|\(style.colors.back)".utf8) }
        func numberScreen(cover: Data?, title: String, label: String, style: TitleStyle) throws -> Data { try titleScreen(label, style: style) }
        func thumbnail(cover: Data?, title: String, style: TitleStyle) throws -> Data { try cover ?? titleScreen(title, style: style) }
        func announce(_ text: String, voice: String, to target: URL) throws -> Bool { false }
    }

    func testTitleStyleRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sound = folder.appendingPathComponent("son.mp3")
        try MP3Encoder.ding(to: sound, frequency: 440)
        let red = TitleColors(text: 0xFFEEDD, back: 0x661111), blue = TitleColors(text: 0xDDEEFF, back: 0x112266), base = TitleColors(text: 0xFFB700, back: 0x174F4C)
        let style = PackStyle(font: "Futura-Bold", colors: base, own: ["1": red, "bloc0": blue])
        // La première histoire a une annonce à elle : son image reste à redessiner.
        let episodes = ["Un", "Deux", "Trois"].enumerated().map { PackEpisode(title: $1, audio: sound, duration: 1, announcement: $0 == 0 ? Announcement(audio: sound) : nil) }
        func build(_ style: PackStyle?, _ name: String) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try PackBuilder(title: "Essai", episodes: episodes, blocks: [PackBlock(title: "A", count: 2), PackBlock(title: "B", count: 1)], cover: nil, menu: .title,
                            voice: nil, extras: PackExtras(style: style))
                .build(to: url, media: Plain(), work: folder.appendingPathComponent("w" + name), control: TransferControl(), stage: { _ in }, progress: { _, _ in })
            return url
        }
        let pack = try build(style, "a.zip"), zip = try ZipReader(pack)
        let images = try zip.names.filter { $0.hasSuffix(".png") && $0.hasPrefix("assets/") }.map { String(decoding: try zip.read($0), as: UTF8.self) }.sorted()
        XCTAssertEqual(images, ["A|Futura-Bold|\(blue.text)|\(blue.back)", "B|Futura-Bold|\(base.text)|\(base.back)", "Deux|Futura-Bold|\(red.text)|\(red.back)",
                                "Essai|Futura-Bold|\(base.text)|\(base.back)", "Trois|Futura-Bold|\(base.text)|\(base.back)", "Un|Futura-Bold|\(base.text)|\(base.back)"])
        let back = try PackContents.open(pack, into: folder.appendingPathComponent("lu"), media: Plain())
        XCTAssertEqual(back.extras.style, PackStyle(font: "Futura-Bold", colors: base))
        XCTAssertEqual(back.sections.map(\.colors), [blue, nil])
        XCTAssertEqual(back.sections.flatMap { $0.stories.map(\.colors) }, [nil, red, nil])
        XCTAssertNil(back.cover)
        let first = try XCTUnwrap(back.sections.first?.stories.first?.look)
        XCTAssertNil(first.image)
        XCTAssertNotNil(first.audio)
        // Sans style, le fichier n'en parle pas.
        let bare = try ZipReader(build(nil, "b.zip"))
        XCTAssertFalse(String(decoding: try bare.read("story.json"), as: UTF8.self).contains("mooniiStyle"))
    }
}

private extension UUID { var version: Int { Int(bytes[6] >> 4) } 

}
