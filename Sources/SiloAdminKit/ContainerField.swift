// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SmdKit

/// One of a container's own fields, as the console's form edits it and says whether a draft has
/// changed it from its base.
public enum ContainerField: CaseIterable, Hashable, Sendable {
    case title, type, typeLabel, year, yearInTitle, outline, premiered, listed
    case externalRefs, cast, crew, alternatives, defaultAlternative, features, sequences, extras, extrasAnchor

    /// The field's name as the form shows it.
    public var name: String {
        switch self {
        case .title: "Title"
        case .type: "Type"
        case .typeLabel: "Type label"
        case .year: "Year"
        case .yearInTitle: "Year in title"
        case .outline: "Outline"
        case .premiered: "Premiered"
        case .listed: "Listed"
        case .externalRefs: "External references"
        case .cast: "Cast"
        case .crew: "Crew"
        case .alternatives: "Alternatives"
        case .defaultAlternative: "Default alternative"
        case .features: "Features"
        case .sequences: "Sequences"
        case .extras: "Extras"
        case .extrasAnchor: "Extras anchor"
        }
    }

    /// Whether the two containers hold this field alike.
    public func isSame(in one: Container, as other: Container) -> Bool {
        switch self {
        case .title: one.title == other.title
        case .type: one.type == other.type
        case .typeLabel: one.typeLabel == other.typeLabel
        case .year: one.year == other.year
        case .yearInTitle: one.yearInTitle == other.yearInTitle
        case .outline: one.outline == other.outline
        case .premiered: one.premiered == other.premiered
        case .listed: one.listed == other.listed
        case .externalRefs: one.externalRefs == other.externalRefs
        case .cast: one.cast == other.cast
        case .crew: one.crew == other.crew
        case .alternatives: one.alternatives == other.alternatives
        case .defaultAlternative: one.defaultAlternative == other.defaultAlternative
        case .features: one.features == other.features
        case .sequences: one.sequences == other.sequences
        case .extras: one.extras == other.extras
        case .extrasAnchor: one.extrasAnchor == other.extrasAnchor
        }
    }

    /// A single-valued field's value in a container, as the form says what it was; nil for a field
    /// that is a list, whose change the form marks without restating it.
    public func value(in container: Container) -> String? {
        switch self {
        case .title: container.title.rawValue
        case .type: container.type.title
        case .typeLabel: container.typeLabel ?? "none"
        case .year: container.year.map(String.init) ?? "none"
        case .yearInTitle: container.yearInTitle ? "on" : "off"
        case .outline: container.outline ?? "none"
        case .premiered: container.premiered?.description ?? "none"
        case .listed: container.listed ? "on" : "off"
        case .defaultAlternative: container.defaultAlternative ?? "none"
        case .extrasAnchor: container.extrasAnchor ?? "none"
        case .externalRefs, .cast, .crew, .alternatives, .features, .sequences, .extras: nil
        }
    }

    /// The fields that differ between a base and its edit, in the form's order.
    public static func changes(from base: Container, to edited: Container) -> [ContainerField] {
        allCases.filter { !$0.isSame(in: base, as: edited) }
    }
}

extension ContainerDraft {
    /// The base's container, what the form marks the draft's changes against; nil for a new
    /// container, which has no base, or a base that does not read as one.
    public var baseValue: Container? {
        guard !isNew, !baseText.isEmpty else { return nil }
        return try? ContainerFile.container(from: Data(baseText.utf8))
    }
}
