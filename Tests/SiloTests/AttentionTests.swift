// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SiloLibrary
import SmdKit
import SmdSidecar
import Testing

@testable import SiloApp
@testable import SiloStore

/// A library's attention grouped and paged, and a container's digest as smddb would hold it.
/// `Attention.md`.
@Suite struct AttentionTests {
    private static let since = Date(timeIntervalSince1970: 1_800_000_000)

    private static func missing(_ id: String, _ reason: MissingReason, _ path: String) -> IndexedMissing {
        IndexedMissing(library: "tv", id: id, reason: reason.rawValue, since: since, path: path)
    }

    /// A season's folder moved out with its three episodes: the season `gone`, its episodes
    /// `unreached`, and one group, the season's, from the top down. A film missing on its own is a
    /// group of its own.
    @Test func aSeasonMissingWithItsEpisodesIsOneGroup() throws {
        let missing = [
            Self.missing("e3", .unreached, "Show/Season 1/E3/container.smd"),
            Self.missing("e1", .unreached, "Show/Season 1/E1/container.smd"),
            Self.missing("film", .gone, "Alien (1979)/container.smd"),
            Self.missing("season", .gone, "Show/Season 1/container.smd"),
            Self.missing("e2", .unreached, "Show/Season 1/E2/container.smd"),
        ]
        let parents = ["season": "show", "e1": "season", "e2": "season", "e3": "season"]
        let entries = Attention.entries(missing: missing, findings: [], parents: parents)

        #expect(entries.map(\.container) == ["film", "season", "e1", "e2", "e3"])
        #expect(entries.map(\.group) == ["film", "season", "season", "season", "season"])
        #expect(entries.allSatisfy { $0.kind == "missing" })
        #expect(entries.first { $0.container == "season" }?.missing?.reason == "gone")
    }

    /// A finding groups under the highest container above it with a finding of the same kind, though
    /// one between has none of that kind; one of another kind is a group of its own, and one about no
    /// container is in none.
    @Test func findingsGroupByKindUnderTheHighestContainerWithOne() throws {
        let findings = [
            Finding(.warning, kind: .layoutName, path: "Show/S1/E1/container.smd", container: "e1", "e1"),
            Finding(.warning, kind: .layoutName, path: "Show/container.smd", container: "show", "show"),
            Finding(.error, kind: .invalid, path: "Show/S1/container.smd", container: "season", "season"),
            Finding(.warning, kind: .unreferenced, path: "Stray/container.smd", "stray"),
        ]
        let parents = ["season": "show", "e1": "season"]
        let entries = Attention.entries(missing: [], findings: findings, parents: parents)

        #expect(entries.map(\.text) == ["stray", "show", "e1", "season"])
        let byText = Dictionary(uniqueKeysWithValues: entries.map { ($0.text ?? "", $0.group) })
        #expect(byText["e1"] == "show", "the season between, with a finding of another kind, does not part them")
        #expect(byText["season"] == "season")
        #expect(byText["stray"] == .some(nil))
        #expect(
            Attention.findingCounts(findings).map { "\($0.kind) \($0.severity) \($0.count)" } == [
                "unreferenced warning 1", "layoutName warning 2", "invalid error 1",
            ]
        )
    }

    /// 250 findings of kind `layoutName`, asked for a hundred at a time: three pages of 100, 100 and
    /// 50, the last with no cursor, and every finding once.
    @Test func entriesArePagedByACursor() throws {
        let findings = (0..<250).map { number in
            let path = String(format: "Film %03d/container.smd", number)
            return Finding(.warning, kind: .layoutName, path: path, container: "film\(number)", "\(number)")
        }
        let entries = Attention.entries(missing: [], findings: findings, parents: [:])
        #expect(Attention.findingCounts(findings).first?.count == 250)

        var seen: [String] = []
        var after: Attention.Key?
        var sizes: [Int] = []
        var cursor: String?
        repeat {
            let page = try Paging.page(entries, by: \.key, after: after, limit: Paging.limit(100))
            sizes.append(page.items.count)
            seen += page.items.compactMap(\.text)
            cursor = page.next
            after = try Paging.key(cursor, as: Attention.Key.self)
        } while cursor != nil
        #expect(sizes == [100, 100, 50])
        #expect(seen == (0..<250).map(String.init))

        #expect(Paging.limit(nil) == 100)
        #expect(Paging.limit(9000) == 500)
        #expect(throws: BadCursor.self) { try Paging.key("not a cursor", as: Attention.Key.self) }
    }

    private static let film: Container = {
        var film = Container(
            id: ContainerID("0000000000000020")!,
            type: .movie,
            title: Title("Alien")!,
            year: 1979,
            yearInTitle: true,
            externalRefs: [ExternalRef(provider: .wikidata, value: "Q103569")]
        )
        film.outline = "In deep space, the crew of the Nostromo answers a distress call."
        film.alternatives = [Alternative(id: "theatrical", sequence: "main", title: "Theatrical")]
        film.sequences = [
            Sequence(id: "main", items: [.leaf(Entry.Leaf(id: ItemID("feature")!, type: .movie, title: "Alien"))])
        ]
        return film
    }()

    private static func digest(of container: Container) -> String {
        IndexedContainer.digest(of: ContainerFile.data(for: container))
    }

    /// A container whose fields are smddb's record's digests as the record does, whatever the library
    /// adds beside it.
    @Test func aContainerAsSmddbHoldsItDigestsAsTheRecord() throws {
        let sidecar = Sidecar(
            container: Self.film,
            presentations: ["feature": [Presentation(alternative: "theatrical", file: "Alien.mkv")]],
            attributions: [
                Attribution(subject: .artwork("poster"), provider: .tmdb, value: "348", read: .today),
                Attribution(subject: .outline, provider: .wikidata, value: "Q103569", read: .today),
            ],
            declined: [ExternalRef(provider: .imdb, value: "tt0078748")]
        )
        let digest = ContainerDigest.digest(of: sidecar)
        #expect(digest.digest == Self.digest(of: Self.film))
        #expect(digest.omitted.isEmpty, "artwork is no field, and Wikidata's content is CC0")
        #expect(digest.digest.count == 64 && digest.digest == digest.digest.lowercased())
    }

    /// An outline the sidecar attributes to TMDb is left out and named; the digest is smddb's record's
    /// with its outline left out, whatever outline the record holds.
    @Test func anOutlineReadFromTMDbIsOmitted() throws {
        var alternative = Self.film
        alternative.alternatives[0].outline = "The cut first shown."
        let sidecar = Sidecar(
            container: alternative,
            attributions: [
                Attribution(subject: .outline, provider: .tmdb, value: "348", read: .today),
                Attribution(
                    subject: .outline(ofAlternative: "theatrical"),
                    provider: .tmdb,
                    value: "348",
                    read: .today
                ),
            ]
        )
        // smddb's record holds outlines of its own; a client digests it with the omitted fields left out.
        var record = Self.film
        record.outline = nil
        record.alternatives[0].outline = nil

        let digest = ContainerDigest.digest(of: sidecar)
        #expect(digest.omitted == ["alternative/theatrical/outline", "outline"])
        #expect(digest.digest == Self.digest(of: record))
    }

    /// An outline in the operator's own words may go to smddb, so it is digested as one of nobody's is.
    @Test func anOutlineOfTheOperatorsOwnIsNotOmitted() {
        let own = Attribution(subject: .outline, provider: .operator, value: "operator", read: .today)
        var film = Self.film
        film.outline = "The operator's words."
        let digest = ContainerDigest.digest(of: Sidecar(container: film, attributions: [own]))
        #expect(digest.omitted.isEmpty)
        #expect(digest.digest == Self.digest(of: film))
    }

    /// A container's year corrected changes its digest; a presentation placed does not.
    @Test func aCorrectionChangesTheDigestAndAPlacementDoesNot() throws {
        let before = ContainerDigest.digest(of: Sidecar(container: Self.film)).digest
        var corrected = Self.film
        corrected.year = 1980
        #expect(ContainerDigest.digest(of: Sidecar(container: corrected)).digest != before)
        let placed = Sidecar(
            container: Self.film,
            presentations: ["feature": [Presentation(alternative: "theatrical", file: "Alien.mkv")]]
        )
        #expect(ContainerDigest.digest(of: placed).digest == before)
    }
}
