// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Foundation
import SmdKit

/// What a provider's terms say about the content read from it: how long it may be kept, and whether
/// it is free for smddb to take.
extension Provider {
    /// The operator, as whose an outline is attributed when the words are their own. `Authorship.md`.
    public static let `operator` = Provider(rawValue: "operator")

    /// The months a provider's terms let content read from it be kept, or nil where they set no limit.
    /// TMDb's forbid keeping anything read from it for longer than six months.
    public var keepsContentForMonths: Int? {
        self == .tmdb ? 6 : nil
    }

    /// Whether a field attributed to the provider may go to smddb: Wikidata releases its content as CC0,
    /// and the operator's words are theirs to give.
    public var mayGoToSmddb: Bool {
        self == .wikidata || self == .operator
    }

    /// Whether a field attributed to the provider stays the library's when smddb's record is taken: the
    /// operator's words, and what smddb never holds.
    public var staysWhenARecordIsTaken: Bool {
        self == .operator || !mayGoToSmddb
    }
}

extension CalendarDate {
    /// Today, in the calendar and time zone the silo runs in.
    public static var today: CalendarDate {
        let components = Calendar(identifier: .gregorian).dateComponents(in: .current, from: Date())
        return CalendarDate(year: components.year ?? 1970, month: components.month ?? 1, day: components.day ?? 1)!
    }

    /// The same day `months` later, or that month's last day when it is shorter.
    public func adding(months: Int) -> CalendarDate {
        let index = year * 12 + (month - 1) + months
        let (later, month) = (index / 12, index % 12 + 1)
        for day in stride(from: day, through: 1, by: -1) {
            if let date = CalendarDate(year: later, month: month, day: day) { return date }
        }
        return CalendarDate(year: later, month: month, day: 28)!
    }
}
