// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import Crypto
import Foundation
import SmdKit
import SmdSidecar

/// A container's own document as smddb would hold it, and its digest: what a library's digests
/// route answers, and what the console digests smddb's record with to compare the two without
/// reading either whole. One formula, here, so the two sides cannot drift. `Attention.md`.
public enum ContainerDigest {
    /// The subjects of the fields a sidecar attributes to a provider whose content may not go to smddb,
    /// which smddb never takes: the container's outline and its alternatives' outlines, as the attributions
    /// name them, in order. An artwork kind's attribution names no field of the document.
    public static func omitted(by sidecar: Sidecar) -> [String] {
        let fields = sidecar.attributions.filter { attribution in
            guard !attribution.provider.mayGoToSmddb else { return false }
            if attribution.subject == .outline { return true }
            return attribution.subject.alternative.map { id in
                sidecar.container.alternatives.contains { $0.id == id }
            } ?? false
        }
        return Set(fields.map(\.subject.rawValue)).sorted()
    }

    /// The lowercase hex SHA-256 of the container as SmdKit's `ContainerFile` writes it, with each
    /// field the subjects name left out.
    public static func digest(of container: Container, omitting subjects: [String]) -> String {
        var container = container
        for subject in subjects.map(Attribution.Subject.init(rawValue:)) {
            if subject == .outline {
                container.outline = nil
            } else if let alternative = subject.alternative,
                let index = container.alternatives.firstIndex(where: { $0.id == alternative })
            {
                container.alternatives[index].outline = nil
            }
        }
        return SHA256.hash(data: ContainerFile.data(for: container)).map { String(format: "%02x", $0) }.joined()
    }

    /// A sidecar's container digested as smddb would hold it, and the subjects of what was left out.
    public static func digest(of sidecar: Sidecar) -> (digest: String, omitted: [String]) {
        let omitted = omitted(by: sidecar)
        return (digest(of: sidecar.container, omitting: omitted), omitted)
    }
}
