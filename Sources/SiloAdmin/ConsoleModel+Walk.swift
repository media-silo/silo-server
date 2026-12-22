// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import Foundation
import SiloAdminKit
import SmdKit

// MARK: - Review walks

extension ConsoleModel {
    var walking: Walking? {
        get { tmdbState.walking }
        set {
            // However the walk closes, readings nobody is shown stop asking Wikidata, TMDb and the silo.
            if newValue?.id != tmdbState.walking?.id {
                for reading in tmdbState.readings.values { reading.cancel() }
                tmdbState.readings = [:]
                tmdbState.pooling?.cancel()
                tmdbState.pooling = nil
            }
            // A walk makes its new stops as this Mac's settings say now, whenever it was started.
            var walking = newValue
            walking?.walk.unticked = tmdbState.unticked
            tmdbState.walking = walking
        }
    }

    /// Starts a review walk of a held container's tree, rooted at it: its first stop opened and
    /// read, and, for a walk rooted below a series, the series' specials read beside it. A difference of
    /// the root given is ticked once the root is read.
    func review(_ key: ContainerKey, on silo: AdminConsole.Silo, choosing: String? = nil) async {
        guard !refusedAsMissing(key) else { return }
        // A walk this Mac keeps for the container is offered to be resumed, or started again.
        if let kept = console.reviewWalks.walk(rootedAt: key.container, in: key.library, of: silo.id) {
            walking = Walking(
                silo: silo,
                walk: kept,
                open: choosing == nil ? kept.next ?? kept.root : kept.root,
                resuming: true,
                choosing: choosing
            )
            return
        }
        await startWalk(key, on: silo, choosing: choosing)
    }

    /// Opens a walk rooted at a draft from Wikidata, kept on this Mac from the start: its root opened, and, for
    /// a series, where its specials go suggested beside it.
    func openDraftWalk(_ walk: ReviewWalk, on silo: AdminConsole.Silo, redraft: Walking.Redraft) async {
        let opening = Walking(silo: silo, walk: walk, open: walk.root, redraft: redraft)
        walking = opening
        keepWalk()
        await readCompanions(for: opening.id)
        if walk.series == walk.root, !walk.specials.isEmpty { suggestSpecials(for: opening.id) }
        await openStop(walk.root)
    }

    /// Suggests where a drafted series' specials go, while they sit beside the stops.
    private func suggestSpecials(for id: UUID) {
        guard let current = walking, let database else { return }
        walking?.pooling = AdminConsole.StepProgress("Suggesting where the specials go")
        tmdbState.pooling = Task {
            do {
                let suggested = try await console.suggest(
                    in: current.walk,
                    of: current.silo,
                    from: database,
                    progress: { step in await self.suggesting(step, for: id) }
                )
                if walking?.id == id {
                    walking?.walk.suggestions = suggested.suggestions
                    keepWalk()
                }
            } catch {
                if walking?.id == id, !Task.isCancelled { walking?.failure = describe(error) }
            }
            if walking?.id == id { walking?.pooling = nil }
        }
    }

    private func suggesting(_ step: AdminConsole.StepProgress, for id: UUID) {
        guard walking?.id == id else { return }
        walking?.pooling = step
    }

    /// Ticks the difference of the root the walk was asked to choose, once the root's reading offers it.
    private func choosePending() {
        guard let choosing = walking?.choosing, let walk = walking?.walk,
            walk.differences(of: walk.root).contains(where: { $0.id == choosing })
        else { return }
        walking?.walk.choose(choosing, true, at: walk.root)
        walking?.choosing = nil
        walking?.plan = nil
        keepWalk()
    }

    /// Goes on with the walk this Mac kept, as it was left: a walk whose store was sent asks after it.
    func resumeWalk() async {
        guard let current = walking, current.resuming else { return }
        walking?.resuming = false
        let walk = current.walk
        if let series = walk.series, series != walk.root, walk.specials.isEmpty {
            readSpecials(of: series, for: current.id)
        }
        await readCompanions(for: current.id)
        await openStop(current.open)
        choosePending()
        if walk.sending != nil { await storeWalk() }
    }

    /// Discards the walk this Mac kept for the container, or for the item it drafted, and starts a new
    /// one.
    func startWalkAgain() async {
        guard let current = walking else { return }
        try? console.reviewWalks.remove(current.walk.id, of: current.silo.id)
        if let redraft = current.redraft {
            do {
                if let said = try await startDraft(
                    of: redraft.item,
                    for: redraft.finding,
                    again: true
                ) {
                    walking?.failure = said
                }
            } catch {
                walking?.failure = describe(error)
            }
            return
        }
        await startWalk(
            ContainerKey(silo: current.silo.id, library: current.walk.library, container: current.walk.root),
            on: current.silo,
            choosing: current.choosing
        )
    }

    /// Discards the walk: off this Mac, and the sheet closed. Nothing it held was stored.
    func discardWalk() {
        guard let current = walking else { return }
        try? console.reviewWalks.remove(current.walk.id, of: current.silo.id)
        walking = nil
    }

    /// Another of the images TMDb offers for an artwork kind, chosen at the open stop.
    func choose(image path: String, for kind: String) {
        guard let open = walking?.open else { return }
        walking?.walk.choose(image: path, for: kind, at: open)
        walking?.plan = nil
        keepWalk()
    }

    /// Closes a walk the silo has stored, which this Mac keeps no longer.
    func finishWalk() {
        guard let current = walking, current.finished else { return }
        try? console.reviewWalks.remove(current.walk.id, of: current.silo.id)
        walking = nil
    }

    /// Closes a stored walk and keeps it on this Mac, for the stops still pending in it.
    func keepPending() {
        walking?.plan = nil
        keepWalk()
        walking = nil
    }

    /// Keeps the walk on this Mac as it stands, to be resumed after the console closes. One that is
    /// finished is not kept again by a stop of it being looked at.
    func keepWalk() {
        guard var walk = walking?.walk, let silo = walking?.silo, walking?.resuming == false,
            walking?.finished == false
        else { return }
        walk.edited = .now
        walking?.walk.edited = walk.edited
        try? console.reviewWalks.save(walk, for: silo.id)
    }

    private func readCompanions(for id: UUID) async {
        guard let current = walking, current.walk.series != nil else { return }
        let held = try? await console.companionSeries(
            in: current.walk.library,
            besides: current.walk.series,
            of: current.silo
        )
        if walking?.id == id { walking?.companions = held ?? [] }
    }

    private func startWalk(_ key: ContainerKey, on silo: AdminConsole.Silo, choosing: String? = nil) async {
        let root = ReviewWalk.Stop(id: key.container, title: key.container, type: "")
        let starting = Walking(
            silo: silo,
            walk: ReviewWalk(library: key.library, root: root),
            open: key.container,
            choosing: choosing
        )
        walking = starting
        guard database != nil else {
            walking?.failure = smddbProblem ?? "smddb's clone cannot be read."
            return
        }
        do {
            let walk = try await console.startWalk(at: key.container, in: key.library, of: silo)
            guard walking?.id == starting.id else { return }
            walking?.walk = walk
            if let series = walk.series, series != walk.root { readSpecials(of: series, for: starting.id) }
            await readCompanions(for: starting.id)
        } catch {
            if walking?.id == starting.id { walking?.failure = describe(error) }
            return
        }
        await openStop(key.container)
    }

    /// Opens a stop of the walk, reading it against Wikidata and TMDb if it has not been read.
    func openStop(_ stop: String) async {
        guard walking?.walk.stops[stop] != nil else { return }
        walking?.open = stop
        // Looked at, it is not one only confirmed from above.
        walking?.walk.opened(stop)
        await read(stop)
    }

    /// Reads the open stop again, after its reading failed.
    func readStopAgain() async {
        guard let open = walking?.open, tmdbState.readings[open] == nil else { return }
        walking?.walk.stops[open]?.comparison = nil
        await read(open)
    }

    /// Says which of Wikidata's seasons the open stop, a held season carrying no Wikidata id, is, or that it is
    /// unmatched again, and reads it as that season.
    func identifySeason(_ season: String?) async {
        guard let open = walking?.open, tmdbState.readings[open] == nil else { return }
        walking?.walk.identify(open, as: season)
        walking?.plan = nil
        keepWalk()
        await read(open)
    }

    /// Opens the first stop not yet confirmed, in the tree's order.
    func nextStop() async {
        guard let next = walking?.walk.next else { return }
        await openStop(next)
    }

    /// Reads a stop against Wikidata and TMDb, each step shown as it goes with what it has found; a reading already
    /// running is waited for, and a stop read already is not read again.
    private func read(_ stop: String) async {
        guard let current = walking, let database else { return }
        if let running = tmdbState.readings[stop] {
            await running.value
            return
        }
        // A new stop is a draft from Wikidata already, with nothing in the library to read.
        guard current.walk.stops[stop]?.comparison == nil, !current.walk.isNew(stop) else { return }
        let (id, silo, library) = (current.id, current.silo, current.walk.library)
        walking?.failures[stop] = nil
        walking?.progress[stop] = AdminConsole.StepProgress("Opening the container")
        let reading = Task {
            do {
                let comparison = try await console.compare(
                    stop,
                    in: library,
                    of: silo,
                    from: database,
                    wikidata: wikidata,
                    tmdb: tmdb,
                    identified: current.walk.identified,
                    progress: { step, found in await self.reading(step, found, of: stop, for: id) }
                )
                if walking?.id == id {
                    walking?.walk.read(comparison)
                    keepWalk()
                    choosePending()
                }
            } catch let unreadable as AdminConsole.NoReading {
                if walking?.id == id { walking?.failures[stop] = unreadable.reason }
            } catch {
                // A reading stopped by its sheet closing failed at nothing.
                if walking?.id == id, !Task.isCancelled { walking?.failures[stop] = describe(error) }
            }
            guard walking?.id == id else { return }
            walking?.progress[stop] = nil
            tmdbState.readings[stop] = nil
        }
        tmdbState.readings[stop] = reading
        await reading.value
    }

    /// A step of a stop's reading, kept while the walk it was asked for is open.
    private func reading(
        _ step: AdminConsole.StepProgress,
        _ found: ReviewWalk.Comparison,
        of stop: String,
        for id: UUID
    ) {
        guard walking?.id == id else { return }
        walking?.progress[stop] = step
        walking?.walk.read(found)
    }

    /// Reads the specials of the series above a walk's root, to sit beside every stop.
    private func readSpecials(of series: String, for id: UUID) {
        guard let current = walking, let database else { return }
        let (silo, library) = (current.silo, current.walk.library)
        walking?.pooling = AdminConsole.StepProgress("Reading the series' specials")
        tmdbState.pooling = Task {
            do {
                let specials = try await console.specials(
                    of: series,
                    in: library,
                    of: silo,
                    from: database,
                    wikidata: wikidata,
                    progress: { step, found in await self.pooling(step, found, for: id) }
                )
                if walking?.id == id { walking?.walk.pool(specials) }
            } catch {
                if walking?.id == id, !Task.isCancelled { walking?.failure = describe(error) }
            }
            if walking?.id == id { walking?.pooling = nil }
        }
    }

    private func pooling(_ step: AdminConsole.StepProgress, _ found: ReviewWalk.Comparison, for id: UUID) {
        guard walking?.id == id else { return }
        walking?.pooling = step
        walking?.walk.pool(found)
    }

    /// Confirms the open stop: the operator saying it is as it should be, so what is ticked is kept as
    /// its pending change, the containers beneath it join the walk, and the next stop is read while the
    /// operator looks at this one. Any change to it afterwards makes it pending again.
    /// A missing child no longer chosen takes its new stops out of the walk, so the console says which
    /// first, and confirms only once the operator says so.
    @discardableResult
    func confirmStop(leavingSaid: Bool = false) async -> Bool {
        guard var current = walking, !current.confirming, let database else { return false }
        let (id, open) = (current.id, current.open)
        let leaving = current.walk.leaving(confirming: open)
        if !leaving.isEmpty, !leavingSaid {
            current.leaving = leaving.compactMap { current.walk.stops[$0]?.title }
            walking = current
            return false
        }
        current.leaving = nil
        current.confirming = true
        walking = current
        defer { if walking?.id == id { walking?.confirming = false } }
        do {
            let drafts = try await console.drafts(
                confirming: open,
                in: current.walk,
                of: current.silo,
                from: database,
                wikidata: wikidata,
                tmdb: tmdb
            )
            let beneath = try await console.stops(beneath: open, in: current.walk, of: current.silo)
            guard walking?.id == id else { return false }
            walking?.walk.confirm(open, beneath: beneath, drafts: drafts)
            walking?.plan = nil
            keepWalk()
        } catch {
            if walking?.id == id { walking?.failure = describe(error) }
            return false
        }
        if let next = walking?.walk.next, next != open { Task { await read(next) } }
        return true
    }

    /// Confirms the open stop and opens the next, as Confirm and then Next would. When confirming waits
    /// for the operator to say containers may leave the walk, the next is opened once they have.
    func confirmAndNext(leavingSaid: Bool = false) async {
        walking?.nextOnceConfirmed = true
        let confirmed = await confirmStop(leavingSaid: leavingSaid)
        // Still asked while the leaving are being said; otherwise done with, confirmed or not.
        guard confirmed || walking?.leaving == nil else { return }
        walking?.nextOnceConfirmed = false
        if confirmed { await nextStop() }
    }

    /// Confirms the open stop, unless it is confirmed already, then reads and confirms each stop beneath
    /// it with the ticks it holds, the reading shown at the open stop as it goes. A stop beneath that
    /// cannot be read is left pending, with why. As Confirm does, the console says first which new stops
    /// confirming the open one takes out of the walk.
    func confirmWithEverythingBeneath(leavingSaid: Bool = false) async {
        guard var current = walking, !current.confirming, let database else { return }
        let (id, open) = (current.id, current.open)
        let leaving = current.walk.stops[open]?.taken == nil ? current.walk.leaving(confirming: open) : []
        if !leaving.isEmpty, !leavingSaid {
            current.beneathOnceConfirmed = true
            current.leaving = leaving.compactMap { current.walk.stops[$0]?.title }
            walking = current
            return
        }
        current.leaving = nil
        current.beneathOnceConfirmed = false
        current.confirming = true
        current.confirmingBeneath = true
        current.progress[open] = AdminConsole.StepProgress("Confirming everything beneath")
        walking = current
        defer {
            if var finished = walking, finished.id == id {
                finished.confirming = false
                finished.confirmingBeneath = false
                finished.progress[open] = nil
                walking = finished
            }
        }
        do {
            let confirmed = try await console.confirm(
                open,
                withEverythingBeneath: current.walk,
                of: current.silo,
                from: database,
                wikidata: wikidata,
                tmdb: tmdb,
                progress: { stop, step in await self.confirmingBeneath(step, at: stop, from: open, for: id) }
            )
            guard walking?.id == id else { return }
            walking?.walk = confirmed.walk
            for (stop, error) in confirmed.unread {
                walking?.failures[stop] = (error as? AdminConsole.NoReading)?.reason ?? describe(error)
            }
            walking?.plan = nil
            keepWalk()
        } catch {
            if walking?.id == id, !Task.isCancelled { walking?.failure = describe(error) }
        }
    }

    /// A step of Confirm and everything beneath, shown at the stop it was asked at.
    private func confirmingBeneath(
        _ step: AdminConsole.StepProgress,
        at stop: String,
        from open: String,
        for id: UUID
    ) {
        guard walking?.id == id else { return }
        let title = walking?.walk.stops[stop]?.title ?? stop
        walking?.progress[open] = AdminConsole.StepProgress(
            "Confirming everything beneath: \(title), \(step.step.prefix(1).lowercased() + step.step.dropFirst())",
            done: step.done,
            of: step.total
        )
    }

    /// The open stop pending again, its choices kept, as though nothing were confirmed there.
    func unconfirmStop() {
        guard let open = walking?.open else { return }
        walking?.walk.unconfirm(open)
        walking?.plan = nil
        keepWalk()
    }

    /// Puts a special where the operator says, or back among the unassigned; a new companion series it
    /// names is kept with the walk.
    func place(_ special: String, _ placement: SpecialPlacement?, companion: Container? = nil) {
        walking?.walk.place(special, placement, companion: companion)
        walking?.plan = nil
        keepWalk()
    }

    /// A new companion series of the operator's own beside the walked one, holding nothing yet, opened as
    /// a stop of its own.
    func addCompanion(_ title: Title, listed: Bool) async {
        guard walking != nil, let id = try? await provisionalID() else { return }
        var series = Container(id: id, type: .series, title: title, listed: listed)
        series.sequences = [Sequence(id: "episodes", items: [])]
        guard walking?.walk.addCompanion(series) == true else { return }
        walking?.plan = nil
        keepWalk()
        await openStop(id.value)
    }

    /// A companion series out of the walk, with the stops beneath it; the root is opened if it was open.
    func dropCompanion(_ id: String) {
        guard let root = walking?.walk.root else { return }
        walking?.walk.dropCompanion(id)
        if let open = walking?.open, walking?.walk.stops[open] == nil { walking?.open = root }
        walking?.plan = nil
        keepWalk()
    }

    /// Shapes the open new stop's draft as a draft from Wikidata is shaped.
    func shapeNewStop(_ change: (inout DraftTree) -> Void) {
        guard let open = walking?.open else { return }
        walking?.walk.shape(open, change)
        walking?.plan = nil
        keepWalk()
    }

    /// Moves one of the open new stop's entries before another, or last, the specials placed after it
    /// kept after it.
    func moveNewStopEntry(_ item: ItemID, before target: ItemID?) {
        guard let open = walking?.open else { return }
        walking?.walk.move(item, at: open, before: target)
        walking?.plan = nil
        keepWalk()
    }

    /// Moves one of the open held stop's entries, by its key, before another, or last; with none, undoes
    /// every move made there.
    func arrangeHeldStop(_ key: String?, before target: String?) {
        guard let open = walking?.open else { return }
        if let key {
            walking?.walk.arrange(key, at: open, before: target)
        } else {
            walking?.walk.unarrange(open)
        }
        walking?.plan = nil
        keepWalk()
    }

    /// A special dropped among the open stop's children, placed in its primary sequence before the child
    /// whose key is given, or last.
    func placeAmongChildren(_ special: String, before target: String?) {
        guard let open = walking?.open else { return }
        walking?.walk.place(special, at: open, before: target)
        walking?.plan = nil
        keepWalk()
    }

    /// A new container of a kind beneath the open stop, holding nothing yet.
    func addContainer(_ type: ContainerType, title: Title) async {
        guard let open = walking?.open, let id = try? await provisionalID() else { return }
        walking?.walk.addContainer(id, type: type, title: title, beneath: open)
        walking?.plan = nil
        keepWalk()
    }

    /// Groups the open held stop's missing episodes, or changes the groups made of them.
    func groupEpisodes(_ change: (inout ReviewWalk, String) -> Void) {
        guard let open = walking?.open, var walk = walking?.walk else { return }
        change(&walk, open)
        walking?.walk = walk
        walking?.plan = nil
        keepWalk()
    }

    /// Drafts the walk's alternatives, or edits those drafted.
    func draftAlternatives(_ change: (inout ReviewWalk) -> Void) {
        guard var walk = walking?.walk else { return }
        change(&walk)
        walking?.walk = walk
        walking?.plan = nil
        keepWalk()
    }

    /// Lists everything storing the walk will do, before any of it is done.
    func listStore() {
        do {
            walking?.plan = try walking?.walk.plan()
        } catch {
            walking?.failure = describe(error)
        }
    }

    /// Stores the walk as its list says, stopping at the first refusal; what was not stored stays in the
    /// walk, to be stored again. A store the silo could not be asked after stays kept with the walk under
    /// its key, to be asked after again. The root is read again in the browser.
    func storeWalk() async {
        guard let current = walking else { return }
        walking?.storing = AdminConsole.StepProgress("Storing the walk")
        defer { if walking?.id == current.id { walking?.storing = nil } }
        do {
            let stored = try await console.store(current.walk, of: current.silo, tmdb: tmdb) { step in
                await self.storing(step, for: current.id)
            }
            guard walking?.id == current.id else { return }
            walking?.walk = stored.walk
            walking?.stored = stored
            walking?.plan = try? stored.walk.plan()
            if walking?.finished == true {
                // Stored whole, the walk ends, and this Mac keeps it no longer. One changed after a store
                // resumed here was sent still has that to store.
                try? console.reviewWalks.remove(stored.walk.id, of: current.silo.id)
            } else {
                keepWalk()
            }
            if let stale = stored.stale {
                walking?.open = stale
                await read(stale)
            }
            // A root drafted from Wikidata is in the library's list once it is made, and not before.
            let root = current.walk.root
            if current.walk.drafting {
                await loadContainers(for: current.silo)
                guard stored.walk.stored.contains("create:\(root)") else { return }
            }
            await open(ContainerKey(silo: current.silo.id, library: current.walk.library, container: root))
            await openAgain(in: current.walk.library, of: current.silo)
        } catch {
            let kept = console.reviewWalks.walks(of: current.silo.id).first { $0.id == current.walk.id }
            if walking?.id == current.id, let sending = kept?.sending { walking?.walk.sending = sending }
            walking?.failure = describe(error)
        }
    }

    private func storing(_ step: AdminConsole.StepProgress, for id: UUID) {
        guard walking?.id == id else { return }
        walking?.storing = step
    }
}
#endif
