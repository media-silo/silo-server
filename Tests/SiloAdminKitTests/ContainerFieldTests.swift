// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloAdminKit
import SmdKit
import Testing

/// What the console's form says a container draft has changed from its base, field by field.
struct ContainerFieldTests {
    static let episode: Container = {
        var episode = Container(
            id: ContainerID("0000000000000048")!,
            type: .episode,
            title: Title("Messenger")!
        )
        episode.premiered = CalendarDate("2025-05-06")
        episode.crew = [Participant(name: "Dan Gilroy", roles: ["Writer"])]
        return episode
    }()

    static func draft(of container: Container) -> ContainerDraft {
        let document = String(decoding: ContainerFile.data(for: container), as: UTF8.self)
        return ContainerDraft(
            library: "tv",
            container: container.id.value,
            title: container.displayTitle,
            base: "digest",
            baseText: document,
            text: document
        )
    }

    /// An edit names every field it changes, in the form's order, and none it leaves; a field holding
    /// one value says what it was, and a list says nothing to restate.
    @Test func aDraftNamesTheFieldsItChangesFromItsBase() throws {
        var draft = Self.draft(of: Self.episode)
        let base = try #require(draft.baseValue)
        #expect(base == Self.episode)
        #expect(ContainerField.changes(from: base, to: try #require(draft.value)).isEmpty)

        var edited = Self.episode
        edited.crew.insert(
            Participant(
                name: "Janus Metz",
                roles: ["Director"],
                externalRefs: [ExternalRef(provider: .imdb, value: "nm2178458")]
            ),
            at: 0
        )
        edited.premiered = CalendarDate("2025-05-07")
        draft.set(edited)
        #expect(ContainerField.changes(from: base, to: try #require(draft.value)) == [.premiered, .crew])
        #expect(ContainerField.premiered.value(in: base) == "2025-05-06")
        #expect(ContainerField.year.value(in: base) == "none")
        #expect(ContainerField.crew.value(in: base) == nil, "a list is marked, not restated")
    }

    /// A new container has no base to mark changes against.
    @Test func aNewContainerHasNoBase() {
        let draft = ContainerDraft.new(Self.episode, in: "tv", at: ContainerDraft.Creating())
        #expect(draft.baseValue == nil)
    }

    static let gilroy = Participant(name: "Dan Gilroy", roles: ["Writer"])
    static let metz = Participant(name: "Janus Metz", roles: ["Director"])
    static let caron = Participant(name: "Benjamin Caron", roles: ["Director"])

    static func rows(_ base: [Participant], _ edited: [Participant]) -> [ListChange<Participant>] {
        ListChange.rows(
            from: base,
            to: edited,
            sameItem: { $0.name == $1.name },
            resembles: { ListChange<Participant>.resembling($0.name, $1.name) }
        )
    }

    /// A person added is added, one removed is removed in the place they stood, restored there; and
    /// a list unchanged is every entry kept.
    @Test func aListsEntriesAreAddedRemovedOrKept() {
        #expect(Self.rows([Self.gilroy], [Self.gilroy]) == [.kept(index: 0)])
        #expect(Self.rows([Self.gilroy], [Self.metz, Self.gilroy]) == [.added(index: 0), .kept(index: 1)])
        #expect(
            Self.rows([Self.metz, Self.caron, Self.gilroy], [Self.metz, Self.gilroy])
                == [.kept(index: 0), .removed(Self.caron, position: 1), .kept(index: 1)]
        )
        #expect(Self.rows([Self.metz], []) == [.removed(Self.metz, position: 0)])
        #expect(ListChange.unmarked([Self.metz, Self.gilroy]) == [.kept(index: 0), .kept(index: 1)])
        #expect(Self.rows([Self.metz], []).map(\.index) == [nil], "a removed entry is none of the draft's")
    }

    /// An entry changed is one entry, paired with what it was: by name when its name stays, and by its
    /// place when its name is being retyped.
    @Test func anEntryChangedIsPairedWithWhatItWas() {
        var credited = Self.metz
        credited.externalRefs = [ExternalRef(provider: .imdb, value: "nm2178458")]
        #expect(
            Self.rows([Self.metz, Self.gilroy], [Self.gilroy, credited])
                == [.kept(index: 0), .changed(index: 1, was: Self.metz)],
            "moved and changed, paired by name"
        )
        let retyped = Participant(name: "Janus Met", roles: ["Director"])
        #expect(
            Self.rows([Self.metz, Self.gilroy], [retyped, Self.gilroy])
                == [.changed(index: 0, was: Self.metz), .kept(index: 1)],
            "paired by its place"
        )
        #expect(
            Self.rows([Self.caron, Self.gilroy], [Self.metz, Self.gilroy])
                == [.added(index: 0), .removed(Self.caron, position: 1), .kept(index: 1)],
            "another person in one's place is not a change to them, and is shown, and restored, in that gap"
        )
        #expect(ListChange<Participant>.resembling("Janus Metz", "Janus Metz Pedersen"))
        #expect(ListChange<Participant>.resembling("Janus Mets", "Janus Metz"))
        #expect(!ListChange<Participant>.resembling("Benjamin Caron", "Janus Metz"))
    }
}
