// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloKit
import SmdKit
import SmdSidecar
import Testing

@testable import SiloAdminKit

/// Whose an outline is, as the operator edits, claims and gives up the words of it. `Authorship.md`.
struct OutlineAuthorshipTests {
    private static let own = Attribution(subject: .outline, provider: .operator, value: "operator", read: .today)
    private static let tmdb = Attribution(subject: .outline, provider: .tmdb, value: "348", read: .today)
    private static let uk = Attribution.Subject.outline(ofAlternative: "uk")

    private static func film(_ outline: String?, uk: String? = nil) -> Container {
        var film = Container(id: ContainerID("00000000000000f1")!, type: .movie, title: Title("Alien")!)
        film.outline = outline
        if let uk { film.alternatives = [Alternative(id: "uk", sequence: "main", outline: uk)] }
        return film
    }

    private static func text(_ container: Container) -> String {
        String(decoding: ContainerFile.data(for: container), as: UTF8.self)
    }

    private static func draft(of container: Container, _ attributions: [Attribution] = []) -> ContainerDraft {
        var draft = ContainerDraft(
            library: "films",
            container: container.id.value,
            title: "Alien",
            base: "b",
            baseText: text(container),
            text: text(container)
        )
        draft.attributions = attributions
        draft.baseAttributions = attributions
        return draft
    }

    @Test func anOutlineTheOperatorWritesIsTheirs() throws {
        var written = Self.draft(of: Self.film(nil))
        written.edit(Self.text(Self.film("I")))
        written.edit(Self.text(Self.film("In space.", uk: "Longer.")))
        #expect(Set(written.attributions) == [Self.own, .ownWords(Self.uk)], "an alternative's as the container's is")
        written.edit(Self.text(Self.film(nil)))
        #expect(written.attributions.isEmpty, "removed, it takes its attribution with it")
        #expect(!written.isChanged)

        var reworded = Self.draft(of: Self.film("smddb's words"))
        var other = Self.film("smddb's words")
        other.year = 1979
        reworded.edit(Self.text(other))
        #expect(reworded.attributions.isEmpty, "an outline not touched is not guessed at")
        reworded.edit(Self.text(Self.film("My words")))
        #expect(reworded.attributions == [Self.own])
        let kept = try JSONDecoder().decode(ContainerDraft.self, from: JSONEncoder().encode(reworded))
        #expect(kept == reworded, "kept with the draft")
        reworded.edit(Self.text(Self.film("smddb's words")))
        #expect(reworded.attributions.isEmpty, "put back as it was, it is nobody's again")

        var tmdbs = Self.draft(of: Self.film("TMDb's words"), [Self.tmdb])
        tmdbs.edit(Self.text(Self.film("TMDb's words, reworded")))
        #expect(tmdbs.attributions == [Self.tmdb], "a rewording is still derived from it")
    }

    @Test func anEditIsReadOnceItsTextReadsAgainstWhatLastDid() {
        var draft = Self.draft(of: Self.film("smddb's words"))
        draft.edit("<container")
        draft.edit("<contai")
        #expect(draft.value == nil && draft.outlines.isEmpty)
        draft.edit(Self.text(Self.film("smddb's words")))
        #expect(draft.attributions.isEmpty && !draft.isChanged, "the outline is as it was")
        draft.edit("<container")
        draft.edit(Self.text(Self.film("My words")))
        #expect(draft.attributions == [Self.own])
    }

    @Test func anOutlineIsClaimedAndGivenUp() {
        var draft = Self.draft(of: Self.film("Some words"), [Self.tmdb])
        draft.claim(.outline)
        #expect(draft.attributions == [Self.own], "TMDb's no longer")
        draft.edit(Self.text(Self.film("Some word")))
        draft.edit(Self.text(Self.film("Some words")))
        #expect(draft.attributions == [Self.own], "typing over it and back does not give it up")
        #expect(draft.outlines.map(\.attribution) == [Self.own])
        draft.removeAttribution(of: .outline)
        #expect(draft.attributions.isEmpty)
        #expect(draft.outlines.map(\.subject) == [.outline] && draft.outlines[0].attribution == nil)
        #expect(draft.value?.outline == "Some words", "the text left as it is")
    }

    @Test func anAlternativeGivenAnotherIdKeepsItsOutlinesAttribution() {
        var renamed = Self.film(nil, uk: "TMDb's words")
        renamed.alternatives[0].id = "british"
        for provider in [Provider.tmdb, .operator] {
            let attribution = Attribution(subject: Self.uk, provider: provider, value: "348", read: .today)
            var draft = Self.draft(of: Self.film(nil, uk: "TMDb's words"), [attribution])
            draft.edit(Self.text(renamed))
            #expect(draft.attributions.map(\.subject) == [.outline(ofAlternative: "british")])
            #expect(draft.attributions.map(\.provider) == [provider])
        }
        var nobodys = Self.draft(of: Self.film(nil, uk: "smddb's words"))
        renamed.alternatives[0].outline = "smddb's words"
        nobodys.edit(Self.text(renamed))
        #expect(nobodys.attributions.isEmpty, "and is not taken for the operator's")
    }

    @Test func takingARecordKeepsTheOperatorsWords() {
        var draft = Self.draft(of: Self.film("My words"), [Self.own])
        var record = Self.film("smddb's words")
        record.year = 1979
        draft.take(record)
        #expect(draft.value?.outline == "My words" && draft.value?.year == 1979)
        #expect(draft.attributions == [Self.own])
    }

    /// A new container's form, in a walk, marks what the operator writes as a draft's does, and its
    /// creation carries the attribution.
    @Test func anOutlineWrittenInAWalksNewContainerIsTheirs() throws {
        let film = Self.film(nil)
        var tree = DraftTree(
            library: "films",
            item: nil,
            creating: ContainerDraft.Creating(),
            containers: [film],
            top: film.id
        )
        tree.edit(Self.film("My words"))
        #expect(tree.attributions[film.id.value] == [Self.own])
        let made = try #require(tree.making(from: [:]).attributions.first)
        #expect(made.provider == "operator" && made.subject == "outline" && made.container == film.id.value)
        tree.edit(film)
        #expect(tree.attributions[film.id.value] == [])
    }
}
