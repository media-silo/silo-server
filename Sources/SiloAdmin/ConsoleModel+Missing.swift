// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import SiloAdminKit
import SiloClient

// MARK: - Missing containers

/// A container the library's walk no longer reaches is shown where it was last read, labelled
/// *Missing*, and is not edited: its sidecar is not there to write to. The operator forgets it, or puts
/// its folder back for the next walk to find. `Attention.md`.
extension ConsoleModel {
    /// Why and since when the walk no longer reaches the container, as its latest reading says.
    func missing(_ key: ContainerKey) -> SiloClient.Missing? {
        containers[key]?.container.missing
    }

    /// Refuses, in words, a change to a container the walk no longer reaches: true when it is refused.
    func refusedAsMissing(_ key: ContainerKey) -> Bool {
        guard missing(key) != nil else { return false }
        refusal = .settingsRefused(
            "the library's walk no longer reaches this container, so there is no sidecar to change; "
                + "put its folder back, or forget it"
        )
        return true
    }

    /// Forgets a missing container, with those missing beneath it because it is, then reads again the
    /// container above it, or the library's top, so the tree no longer shows it.
    func forgetMissing(_ key: ContainerKey) async {
        guard let silo = silos.first(where: { $0.id == key.silo }) else { return }
        let parent = containers[key]?.container.container.parent
        do {
            try await console.forgetMissing(key.container, in: key.library, on: silo)
        } catch let refused as AdminConsole.SettingsRefused {
            refusal = .settingsRefused(refused.reason)
            return
        } catch is AdminConsole.NoAccess {
            refusal = .noAccess
            return
        } catch {
            refusal = .unreachable
            return
        }
        let dropped = forgetReadings(beneathAndOf: key)
        if let chosen = browsed[key.silo]?.container, chosen == key || dropped.contains(chosen) {
            browsed[key.silo] = .library(key.library)
        }
        if let parent {
            await open(ContainerKey(silo: key.silo, library: key.library, container: parent))
        } else {
            await loadContainers(for: silo)
        }
    }

    /// The names of the containers forgetting this one would forget, as far as the console has read
    /// them: itself, and those beneath it that are missing.
    func forgotten(with key: ContainerKey) -> [String] {
        guard let opened = containers[key] else { return [] }
        var names = [opened.container.container.displayTitle]
        for child in opened.container.container.children where child.missing != nil {
            let below = ContainerKey(silo: key.silo, library: key.library, container: child.id)
            names += containers[below] == nil ? [child.displayTitle] : forgotten(with: below)
        }
        return names
    }

    /// Drops the readings of the container and of every container read beneath it, and answers whose.
    private func forgetReadings(beneathAndOf key: ContainerKey) -> Set<ContainerKey> {
        func isBeneath(_ candidate: ContainerKey) -> Bool {
            var next: ContainerKey? = candidate
            var seen: Set<ContainerKey> = []
            while let current = next, seen.insert(current).inserted {
                if current == key { return true }
                next = containers[current]?.container.container.parent.map {
                    ContainerKey(silo: key.silo, library: key.library, container: $0)
                }
            }
            return false
        }
        let dropped = Set(
            containers.keys.filter { $0.silo == key.silo && $0.library == key.library && isBeneath($0) }
        )
        for candidate in dropped { dropReading(of: candidate) }
        return dropped
    }
}
#endif
