// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import SwiftUI
import SiloAdminKit
import SiloClient
import SmdKit

extension ConsoleModel {
    struct Trying: Identifiable {
        let id = UUID()
        var silo: AdminConsole.Silo
        var ruleset: String
        var branch: String
        var version: Int
        var candidates: [AdminConsole.TrialCandidate]
        var chosen: Set<String> = []
    }

    /// A draft's review: its difference and impact before anything is stored, and, when another
    /// version landed first, that version, for the draft to be re-based on it or discarded.
    struct Review: Identifiable {
        let id = UUID()
        var silo: AdminConsole.Silo
        var draft: Draft
        var impact: [SiloClient.OutOfDatePresentation]
        var branches: [SiloClient.Branch]
        var landed: SiloClient.RulesetDocument?
    }

    /// A container in one library of one silo: what the browser and its cache are keyed by.
    struct ContainerKey: Hashable {
        var silo: AdminConsole.Silo.ID
        var library: String
        var container: String
    }

    /// A library, or a container in one, as the Libraries section's browser chooses it.
    enum Browsed: Hashable {
        case library(String)
        case container(ContainerKey)
        /// A container chosen by its draft's row in the browser's drafts: the same container, under a tag
        /// of its own, since a sidebar list whose rows share a tag draws stale rows.
        case draft(ContainerKey)

        /// The container chosen, by its row in the tree or by its draft's.
        var container: ContainerKey? {
            switch self {
            case .container(let key), .draft(let key): key
            case .library: nil
            }
        }
    }

    /// A container draft's review: its difference from its base and the silo's findings before
    /// anything is stored; when another edit landed first, that sidecar and how it differs from the
    /// base, for the draft to be re-based on it or discarded.
    struct ContainerReview: Identifiable {
        let id = UUID()
        var silo: AdminConsole.Silo
        var draft: ContainerDraft
        var check: AdminConsole.ContainerCheck?
        var landed: AdminConsole.OpenedContainer?
        /// Whether a store of it is on its way to the silo, which may wait for a walk of the library.
        var isStoring = false
        /// Why storing it failed, said in the review, since an alert cannot show over a sheet.
        var failure: String?
    }

    /// What the console holds of its providers between reads: the language Wikidata and TMDb answer in,
    /// why TMDb cannot be asked when it cannot, and the sheets open over them.
    struct TMDbState {
        var language = "en-US"
        /// The fields a new container in a walk is not ticked with to begin with.
        var unticked: Set<String> = []
        var problem: String?
        var finding: FindingInWikidata?
        var walking: Walking?
        /// The readings of the walk's stops, by stop, cancelled when its sheet closes.
        var readings: [String: Task<Void, Never>] = [:]
        /// The reading of the series' specials, for a walk rooted below the series.
        var pooling: Task<Void, Never>?
    }

    /// A tree being walked against Wikidata and TMDb, held or drafted: the walk as it stands, the stop open,
    /// each stop's reading as it goes and why one failed, and the store's list and how storing it ended.
    struct Walking: Identifiable {
        /// What a walk rooted at a draft was drafted from, to draft it again when it is started again.
        struct Redraft {
            var item: Wikidata.Item
            var finding: FindingInWikidata
        }

        let id = UUID()
        var silo: AdminConsole.Silo
        var walk: ReviewWalk
        var open: String
        /// A walk this Mac kept, offered to be resumed or started again before anything is read.
        var resuming = false
        /// For a walk rooted at a draft, what it was drafted from.
        var redraft: Redraft?
        /// A difference of the root to tick once the root is read, as a season asked for of a held series.
        var choosing: String?
        var progress: [String: AdminConsole.StepProgress] = [:]
        var failures: [String: String] = [:]
        /// The step the series' specials are on while they are read through the series above the root.
        var pooling: AdminConsole.StepProgress?
        /// The series the library holds that a special may go into as its companion.
        var companions: [SiloClient.ContainerSummary] = []
        /// The new stops confirming the open stop would take out of the walk, said before it does.
        var leaving: [String]?
        /// A confirm under way, which a second press waits out rather than drafting its seasons again.
        var confirming = false
        /// The next stop to be opened once the open one is confirmed, as Confirm and Next asked, while the
        /// containers confirming takes out of the walk are said.
        var nextOnceConfirmed = false
        /// Confirm and everything beneath asked, while the containers confirming takes out of the walk
        /// are said.
        var beneathOnceConfirmed = false
        /// Confirm and everything beneath under way, the walk's stops not to be changed until it is done.
        var confirmingBeneath = false
        /// Everything storing the walk will do, listed before any of it is done.
        var plan: ReviewWalk.Plan?
        /// The step a store under way is on, and how many of its images and steps are sent and made.
        var storing: AdminConsole.StepProgress?
        var stored: AdminConsole.ReviewWalkStored?
        var failure: String?

        var stop: ReviewWalk.Stop? { walk.stops[open] }

        /// Whether the walk is stored and nothing changed since is left to store. This Mac keeps it no
        /// longer, and closing it is all that is left to do.
        var finished: Bool { stored != nil && stored?.refusal == nil && plan?.steps.isEmpty == true }
    }

    /// An item being found at Wikidata: for a library, to draft from; or, for a series the library holds
    /// by its Wikidata reference, one of its seasons to draft beneath it.
    struct FindingInWikidata: Identifiable {
        let id = UUID()
        var silo: AdminConsole.Silo
        var library: String
        /// The held series, and its Wikidata id, for a season.
        var series: (container: String, title: String, wikidata: String)?
    }

    /// An import from smddb into a library being chosen.
    struct Importing: Identifiable {
        let id = UUID()
        var silo: AdminConsole.Silo
        var library: String
    }

    /// A new container being named: in a library, at its top or beneath a container it holds, whose
    /// sequences it may be placed in.
    struct NewContainer: Identifiable {
        let id = UUID()
        var silo: AdminConsole.Silo
        var library: String
        var parent: String?
        var parentTitle: String?
        var sequences: [String]
    }

    /// A library's container being proposed to smddb: what would be offered, which of the containers
    /// that differ from smddb's record go with it, the one whose difference is shown, and, once
    /// offered, the files written or why smddb refused it.
    struct Proposing: Identifiable {
        let id = UUID()
        var silo: AdminConsole.Silo
        var plan: AdminConsole.ExportPlan
        var chosen: Set<ContainerID>
        var selected: ContainerID
        var written: [URL]?
        var refusal: String?
    }

    /// A branch's promotion: what it would put out of date, and, once refused, what it has not taken in.
    struct Promotion: Identifiable {
        let id = UUID()
        var silo: AdminConsole.Silo
        var ruleset: String
        var branch: String
        var impact: [SiloClient.OutOfDatePresentation]
        var refused: AdminConsole.PromotionRefused?
    }

    enum DraftView: String, CaseIterable, Identifiable {
        case form = "Form"
        case text = "Text"

        var id: String { rawValue }
    }

    enum DetailSection: String, CaseIterable, Identifiable {
        case settings = "Settings"
        case libraries = "Libraries"
        case rulesets = "Rulesets"
        case pending = "Pending Actions"
        case nodes = "Nodes"

        var id: String { rawValue }
    }

    /// The endings an operator has to be told in words: someone else's stage runs out at a
    /// clock time, someone else finished, the silo could not be asked at all, or it refused a
    /// settings change or the passkey the change was asked with.
    enum Refusal {
        case stagedElsewhere(until: Date)
        case noLongerInBootstrap
        case unreachable
        case settingsRefused(String)
        case storeRefused(String)
        case noAccess

        var title: String {
            switch self {
            case .stagedElsewhere: "Setup Staged Elsewhere"
            case .noLongerInBootstrap: "Someone Finished First"
            case .unreachable: "The Silo Could Not Be Reached"
            case .settingsRefused: "The Silo Refused the Change"
            case .storeRefused: "The Silo Refused the Store"
            case .noAccess: "No Access"
            }
        }

        var message: String {
            switch self {
            case .stagedElsewhere(let until):
                "Another console has a setup staged on this silo. Its window runs out at \(until.formatted(date: .omitted, time: .shortened)) — try again after that."
            case .noLongerInBootstrap:
                "This silo's setup was already confirmed. It now shows as what its probe says."
            case .unreachable:
                "No reply; the row keeps its last-known state. Try again when the silo answers."
            case .settingsRefused(let reason):
                "Nothing was changed: \(reason)."
            case .storeRefused(let reason):
                "Nothing was stored, and the draft is kept: \(reason)."
            case .noAccess:
                "The silo no longer accepts the passkey this Mac holds for it, so its settings cannot be changed from here."
            }
        }
    }

    /// How a claim ended; only `refused` keeps the sheet up, so a mistyped group can be fixed.
    enum ClaimOutcome {
        case claimed
        case refused
        case failed
    }
}
#endif
