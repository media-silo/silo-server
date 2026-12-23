// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import SiloKit
import SmdKit
import SmdSidecar

/// Whose a container's outlines are, as the operator edits them: the attributions of its fields, and what
/// each outline said before the operator's own words took its place. `Authorship.md`.
struct OutlineAuthorship: Hashable, Sendable {
    var attributions: [Attribution]
    /// By subject, what an outline attributed to nobody said before the operator changed it, empty where
    /// there was none, so that one put back as it was is nobody's again. An outline the operator said is
    /// theirs has none, since nothing they type afterwards makes it less so.
    var replaced: [String: String]

    init(attributions: [Attribution], replaced: [String: String]? = nil) {
        self.attributions = attributions
        self.replaced = replaced ?? [:]
    }

    /// The operator's edit of the container, from `before` to `after`. An outline attributed to nobody that
    /// they wrote or changed is theirs; a provider's that they reworded stays the provider's; and one
    /// removed takes its attribution with it. An alternative given another id keeps its outline's.
    mutating func edit(from before: Container, to after: Container) {
        var old = Self.outlines(of: before)
        for (was, now) in Self.renamed(from: before, to: after) {
            old[now] = old.removeValue(forKey: was)
            replaced[now.rawValue] = replaced.removeValue(forKey: was.rawValue)
            for index in attributions.indices where attributions[index].subject == was {
                attributions[index].subject = now
            }
        }
        let new = Self.outlines(of: after)
        for subject in Set(old.keys).union(new.keys).sorted(by: { $0.rawValue < $1.rawValue })
        where old[subject] != new[subject] {
            let attributed = attributions.contains { $0.subject == subject }
            guard !attributed || replaced[subject.rawValue] != nil else { continue }
            let original = replaced[subject.rawValue] ?? old[subject] ?? ""
            replaced[subject.rawValue] = original
            attributions.removeAll { $0.subject == subject }
            if let text = new[subject], text != original { attributions.append(.ownWords(subject)) }
        }
        attributions = ContainerDraft.pruned(attributions, for: after)
    }

    /// The operator saying an outline is their own words, whoever's it was.
    mutating func claim(_ subject: Attribution.Subject) {
        disclaim(subject)
        attributions.append(.ownWords(subject))
    }

    /// The outline made nobody's, its text left as it is.
    mutating func disclaim(_ subject: Attribution.Subject) {
        attributions.removeAll { $0.subject == subject }
        replaced[subject.rawValue] = nil
    }

    /// The container's outlines, its own and its alternatives', by the subject that attributes each.
    static func outlines(of container: Container) -> [Attribution.Subject: String] {
        var outlines: [Attribution.Subject: String] = [:]
        outlines[.outline] = container.outline
        for alternative in container.alternatives {
            outlines[.outline(ofAlternative: alternative.id)] = alternative.outline
        }
        return outlines
    }

    /// The alternatives whose ids alone changed: the one in its place, with the outline it had.
    private static func renamed(
        from before: Container,
        to after: Container
    ) -> [(was: Attribution.Subject, now: Attribution.Subject)] {
        guard before.alternatives.count == after.alternatives.count else { return [] }
        let kept = Set(before.alternatives.map(\.id)).intersection(after.alternatives.map(\.id))
        return zip(before.alternatives, after.alternatives).compactMap { was, now in
            guard !kept.contains(was.id), !kept.contains(now.id), was.outline != nil, was.outline == now.outline
            else { return nil }
            return (.outline(ofAlternative: was.id), .outline(ofAlternative: now.id))
        }
    }
}

extension Attribution {
    /// The operator's own words, written or said to be theirs today.
    public static func ownWords(_ subject: Subject) -> Attribution {
        Attribution(subject: subject, provider: .operator, value: Provider.operator.rawValue, read: .today)
    }
}
