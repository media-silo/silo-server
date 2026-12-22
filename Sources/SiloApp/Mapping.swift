// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SiloAPI
import SiloKit
import SiloLibrary
import SiloStore
import SmdKit
import SmdSidecar

package struct NoSuchContainer: Error {}
package struct NoSuchLibrary: Error {}

/// A library a job not yet in a final state files into, which cannot be removed until it is.
package struct LibraryHeld: Error {
    package var reason: String
}
package struct NoSuchRuleset: Error {}
package struct BadRuleset: Error {
    package var reason: String
}
package struct BranchConflict: Error {
    package var reason: String
}
package struct Unresolvable: Error {
    package var reason: String
}
package struct BadPlacement: Error {
    package var reason: String
}
package struct PlacementRefused: Error {
    package var result: Components.Schemas.PlacementResult
}
package struct EditRefusedResult: Error {
    package var result: Components.Schemas.ContainerEditResult
}
/// A library whose folder is not there now, or holds nothing where the index holds containers.
package struct LibraryIsUnavailable: Error {}
package struct CreateRefusedResult: Error {
    package var result: Components.Schemas.ContainerCreateResult
}

/// The index's rows and the sidecar's values as the document's types. One direction only: the API
/// is a projection of the model, never a place the model is edited.
enum Mapping {
    static func summary(_ summary: IndexedSummary) -> Components.Schemas.ContainerSummary {
        let row = summary.container
        return Components.Schemas.ContainerSummary(
            id: row.id,
            library: row.library,
            _type: row.type,
            title: row.title,
            displayTitle: row.displayTitle,
            year: row.year,
            typeLabel: row.typeLabel,
            outline: row.outline,
            premiered: row.premiered,
            listed: row.listed,
            parent: row.parent,
            hasChildren: summary.hasChildren,
            missing: summary.missing.map(missing)
        )
    }

    static func missing(_ missing: IndexedMissing) -> Components.Schemas.Missing {
        Components.Schemas.Missing(
            reason: Components.Schemas.Missing.reasonPayload(rawValue: missing.reason) ?? .gone,
            since: missing.since,
            path: missing.path
        )
    }

    static func container(
        _ row: IndexedContainer,
        sidecar: Sidecar,
        children: [IndexedSummary],
        presentations: [IndexedPresentation],
        missing: IndexedMissing? = nil,
        profile: String?
    ) -> Components.Schemas.Container {
        let container = sidecar.container
        let byItem = Dictionary(grouping: presentations, by: \.item)
        func items(_ entries: [Entry]) -> [Components.Schemas.Item] {
            entries.map { entry in
                let id = entry.id?.value
                let listed = (id.flatMap { byItem[$0] } ?? []).filter { profile == nil || $0.profile == profile }
                let described = id.flatMap { sidecar.presentations[$0] } ?? []
                return Components.Schemas.Item(
                    id: id,
                    _type: entry.type?.rawValue ?? (entry.childContainer != nil ? "container" : nil),
                    title: entry.title,
                    outline: entry.outline,
                    optional: entry.optional,
                    container: entry.childContainer?.value,
                    ref: entry.reference.map { ref in
                        ref.container.map { "\($0.value)#\(ref.item.value)" } ?? ref.item.value
                    },
                    externalRefs: entry.externalRefs.map {
                        Components.Schemas.ExternalRef(provider: $0.provider.rawValue, value: $0.value)
                    },
                    presentations: listed.compactMap { indexed in
                        guard let presentation = described.first(where: { $0.file == indexed.file }) else { return nil }
                        return Self.presentation(presentation, id: indexed.id, in: sidecar)
                    }
                )
            }
        }
        return Components.Schemas.Container(
            id: row.id,
            library: row.library,
            _type: row.type,
            title: row.title,
            displayTitle: row.displayTitle,
            year: row.year,
            typeLabel: row.typeLabel,
            outline: row.outline,
            premiered: row.premiered,
            cast: container.cast.map(participant),
            crew: container.crew.map(participant),
            listed: row.listed,
            parent: row.parent,
            missing: missing.map(Self.missing),
            defaultAlternative: container.defaultAlternative,
            alternatives: container.alternatives.map {
                Components.Schemas.Alternative(id: $0.id, sequence: $0.sequence, title: $0.title, outline: $0.outline)
            },
            features: container.features.map { feature in
                Components.Schemas.Feature(
                    id: feature.id,
                    _type: feature.type.rawValue,
                    title: feature.title,
                    participants: feature.participants.map(participant)
                )
            },
            sequences: container.sequences.map { sequence in
                Components.Schemas.Sequence(
                    id: sequence.id,
                    exploded: Components.Schemas.Sequence.explodedPayload(rawValue: sequence.exploded.rawValue)
                        ?? .never,
                    items: items(sequence.items)
                )
            },
            extrasAnchor: container.extrasAnchor,
            extras: items(container.extras),
            children: children.map(summary),
            externalRefs: container.externalRefs.map {
                Components.Schemas.ExternalRef(provider: $0.provider.rawValue, value: $0.value)
            },
            attributions: sidecar.attributions.map(attribution)
        )
    }

    /// One presentation of an item as the API reads it, under the id the index gave its file.
    private static func presentation(
        _ presentation: Presentation,
        id: String,
        in sidecar: Sidecar
    ) -> Components.Schemas.Presentation {
        Components.Schemas.Presentation(
            id: id,
            alternative: presentation.alternative,
            profile: presentation.profile,
            displayName: sidecar.displayName(of: presentation),
            file: presentation.file,
            source: presentation.source.map(Self.source),
            transform: presentation.transform.map(Self.transform),
            tracks: presentation.tracks.map {
                Components.Schemas.TrackMapping(
                    feature: $0.feature,
                    audio: $0.audio,
                    subtitle: $0.subtitle
                )
            },
            chapters: presentation.chapters.map {
                Components.Schemas.Chapter(index: $0.index, title: $0.title)
            }
        )
    }

    /// Where a presentation came from, as its sidecar records it.
    static func source(_ source: PresentationSource) -> Components.Schemas.PresentationSource {
        Components.Schemas.PresentationSource(
            binding: source.binding,
            segments: source.segments.map { segment in
                .init(
                    scheme: segment.key?.scheme,
                    value: segment.key?.value,
                    from: segment.chapters?.from,
                    to: segment.chapters?.to
                )
            }
        )
    }

    /// How a presentation was made, as its sidecar records it.
    static func transform(_ transform: Transform) -> Components.Schemas.Transform {
        Components.Schemas.Transform(
            ruleset: transform.ruleset,
            version: transform.version,
            layers: transform.layers.map { layer in
                switch layer.subject {
                case .binding(let id): .init(binding: id, version: layer.version, digest: layer.digest)
                case .container(let id): .init(container: id.value, version: layer.version, digest: layer.digest)
                }
            }
        )
    }

    static func branch(_ branch: RulesetStore.Branch) -> Components.Schemas.Branch {
        Components.Schemas.Branch(
            name: branch.name,
            base: branch.base,
            head: branch.head,
            upToDateWith: branch.upToDateWith,
            closed: branch.closed
        )
    }

    /// An out-of-date presentation as the report renders it: where it is, what made it and what the
    /// rules would now make, and its binding's sources with their copies, never their secrets.
    static func outOfDate(_ reported: CheckService.Reported) throws -> Components.Schemas.OutOfDatePresentation {
        let presentation = reported.presentation
        let madeBy: Components.Schemas.CheckedStack = try transcode(reported.recipe.recipe.stack)
        let checkedAgainst: Components.Schemas.CheckedStack = try transcode(reported.check.checkedAgainst)
        let changes: [Components.Schemas.OutOfDatePresentation.changesPayloadPayload] = try transcode(
            reported.check.changes
        )
        var sources: [Components.Schemas.OutOfDatePresentation.sourcesPayloadPayload] = []
        for source in reported.sources {
            let copies: [Components.Schemas.SourceCopy] = try transcode(source.copies)
            sources.append(
                Components.Schemas.OutOfDatePresentation.sourcesPayloadPayload(id: source.id, copies: copies)
            )
        }
        let outcome: Components.Schemas.OutOfDatePresentation.outcomePayload =
            reported.check.outcome == .unresolvable ? .unresolvable : .outOfDate
        return Components.Schemas.OutOfDatePresentation(
            presentation: presentation?.id,
            container: presentation?.container,
            item: presentation?.item,
            file: presentation?.file,
            profile: presentation?.profile,
            recipe: reported.recipe.id,
            outcome: outcome,
            madeBy: madeBy,
            checkedAgainst: checkedAgainst,
            changes: changes,
            reason: reported.check.reason,
            sources: sources
        )
    }

    /// A ruleset as the silo reads it: each rule under the name a recipe calls it by, its id or its
    /// position, and each condition as the document writes it.
    static func reading(_ ruleset: Ruleset) throws -> Components.Schemas.RulesetReading {
        let rules = try ruleset.rules.enumerated().map { position, rule in
            Components.Schemas.RuleReading(
                name: rule.id ?? "#\(position + 1)",
                scope: Components.Schemas.StreamKind(rawValue: rule.scope.rawValue)!,
                conditions: rule.conditions.map { condition in
                    let (test, value) = condition.test.attribute
                    return .init(fact: condition.fact.rawValue, test: .init(rawValue: test)!, value: value)
                },
                action: try transcode(rule.action)
            )
        }
        return Components.Schemas.RulesetReading(
            name: ruleset.name,
            rules: rules,
            outputs: try transcode(ruleset.outputs)
        )
    }

    static func editResult(_ outcome: ContainerEditOutcome) -> Components.Schemas.ContainerEditResult {
        Components.Schemas.ContainerEditResult(
            applied: outcome.applied,
            sidecar: String(decoding: outcome.sidecar, as: UTF8.self),
            digest: outcome.digest,
            findings: outcome.findings.map(finding),
            moves: outcome.moves.map(move)
        )
    }

    static func move(_ move: FolderMove) -> Components.Schemas.FolderMove {
        Components.Schemas.FolderMove(from: move.from, to: move.to)
    }

    static func createResult(
        _ outcome: ContainerCreateOutcome,
        in library: LibraryConfig
    ) -> Components.Schemas.ContainerCreateResult {
        Components.Schemas.ContainerCreateResult(
            applied: outcome.applied,
            writes: outcome.writes.map {
                Components.Schemas.SidecarWriteSummary(
                    path: LibraryWalker.relativePath(of: $0.url, in: library.root),
                    creates: $0.creates
                )
            },
            findings: outcome.findings.map(finding)
        )
    }

    static func finding(_ finding: SiloLibrary.Finding) -> Components.Schemas.Finding {
        Components.Schemas.Finding(
            severity: finding.severity == .error ? .error : .warning,
            kind: finding.kind.flatMap { Components.Schemas.Finding.kindPayload(rawValue: $0.rawValue) },
            path: finding.path,
            container: finding.container,
            text: finding.text
        )
    }

    /// One Codable value as another, through JSON: how SiloKit's facts and recipes cross into the
    /// document's types without a second hand-written mapping to keep in step.
    static func transcode<From: Encodable, To: Decodable>(_ value: From, to type: To.Type = To.self) throws -> To {
        try JSONDecoder().decode(To.self, from: try JSONEncoder().encode(value))
    }
}

extension Mapping {
    /// An attribution as the API serves it, with the day its content was read.
    static func attribution(_ attribution: Attribution) -> Components.Schemas.Attribution {
        Components.Schemas.Attribution(
            subject: attribution.subject.rawValue,
            provider: attribution.provider.rawValue,
            value: attribution.value,
            read: attribution.read.description
        )
    }

    /// A credit as the API serves it, with the references it carries.
    static func participant(_ participant: Participant) -> Components.Schemas.Participant {
        Components.Schemas.Participant(
            name: participant.name,
            roles: participant.roles,
            externalRefs: participant.externalRefs.map {
                Components.Schemas.ExternalRef(provider: $0.provider.rawValue, value: $0.value)
            }
        )
    }
}
