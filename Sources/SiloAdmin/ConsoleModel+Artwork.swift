// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

#if canImport(SwiftUI)
import Foundation
import SiloAdminKit

// MARK: - A container's artwork

extension ConsoleModel {
    /// Puts an image as a kind of a container's artwork, and reads the container again.
    func putArtwork(_ image: Data, as kind: String, of key: ContainerKey) async {
        guard let silo = silos.first(where: { $0.id == key.silo }) else { return }
        await artwork(of: key) {
            try await self.console.putArtwork(image, as: kind, of: key.container, in: key.library, on: silo)
        }
    }

    /// Removes a kind of a container's artwork, and reads the container again.
    func removeArtwork(_ kind: String, of key: ContainerKey) async {
        guard let silo = silos.first(where: { $0.id == key.silo }) else { return }
        await artwork(of: key) {
            try await self.console.removeArtwork(kind, of: key.container, in: key.library, on: silo)
        }
    }

    private func artwork(of key: ContainerKey, _ change: () async throws -> Void) async {
        guard !refusedAsMissing(key) else { return }
        do {
            try await change()
        } catch let refused as AdminConsole.SettingsRefused {
            refusal = .settingsRefused(refused.reason)
        } catch is AdminConsole.NoAccess {
            refusal = .noAccess
        } catch {
            refusal = .unreachable
        }
        await open(key)
    }

    /// Where a kind of a container's artwork is served.
    func artworkURL(_ kind: String, of key: ContainerKey) -> URL? {
        silos.first { $0.id == key.silo }.map { console.artworkURL(kind, of: key.container, in: key.library, of: $0) }
    }
}
#endif
