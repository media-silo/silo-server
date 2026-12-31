// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 the media-silo project authors

import SmdKit
import SmdSidecar

/// The kinds of track a player offers by name.
public enum NamedTrackKind: String, Hashable, Sendable, Codable, CaseIterable {
    case audio, subtitle

    public var stream: StreamKind {
        switch self {
        case .audio: .audio
        case .subtitle: .subtitle
        }
    }

    var input: InputSpec.Stream.Kind {
        switch self {
        case .audio: .audio
        case .subtitle: .subtitle
        }
    }
}

/// A binding's name for one audio or subtitle stream of the joined media.
public struct TrackName: Hashable, Sendable, Codable {
    public var kind: NamedTrackKind
    /// From one, among the joined media's streams of the kind, as the feature map counts.
    public var index: Int
    public var name: String

    public init(kind: NamedTrackKind, index: Int, name: String) {
        self.kind = kind
        self.index = index
        self.name = name
    }
}

/// What one audio or subtitle stream of an encode's output is titled. With no title it is to have
/// none, whatever its source called it.
public struct TrackTitle: Hashable, Sendable, Codable {
    public var kind: NamedTrackKind
    /// From one, among the output's streams of the kind.
    public var index: Int
    public var title: String?

    public init(kind: NamedTrackKind, index: Int, title: String? = nil) {
        self.kind = kind
        self.index = index
        self.title = title
    }
}

extension JoinedMedia {
    /// Refuses names that cannot be the tracks': one for a stream there is not, a second for one, or an
    /// empty one.
    public func check(_ names: [TrackName]) throws(BindingError) {
        struct Stream: Hashable {
            var kind: NamedTrackKind
            var index: Int
        }
        var named: Set<Stream> = []
        for name in names {
            let count = spec.streams.filter { $0.kind == name.kind.input }.count
            guard name.index >= 1, name.index <= count else {
                throw .noTrackToName(name.kind, name.index, of: count)
            }
            guard named.insert(Stream(kind: name.kind, index: name.index)).inserted else {
                throw .trackNamedTwice(name.kind, name.index)
            }
            guard !name.name.allSatisfy(\.isWhitespace) else { throw .emptyTrackName(name.kind, name.index) }
        }
    }
}

extension Recipe {
    /// A title for each audio and subtitle stream of the output, in its order, each the first there is of:
    /// the binding's name for its source stream; the title of the feature mapped to it; and, when it is
    /// copied, the source's own. A stream that is encoded does not keep the source's, which may describe
    /// channels it no longer has. A name for a stream the recipe drops is left out.
    public func titles(
        named names: [TrackName],
        mappings: [TrackMapping],
        features: [Feature],
        of spec: InputSpec
    ) -> [TrackTitle] {
        NamedTrackKind.allCases.flatMap { kind in
            layout.streams(of: kind.stream).map { stream in
                let name = names.first { $0.kind == kind && $0.index == stream.sourceIndex }?.name
                let mapped = mappings.filter { mapping in
                    (kind == .audio ? mapping.audio : mapping.subtitle) == stream.sourceIndex
                }
                let feature = mapped.lazy.compactMap { mapping in
                    features.first { $0.id == mapping.feature }?.title
                }.first
                let title = name ?? feature ?? (copies(stream) ? spec.title(at: stream.sourceAbsoluteIndex) : nil)
                return TrackTitle(kind: kind, index: stream.outputIndex, title: title)
            }
        }
    }

    private func copies(_ stream: LayoutStream) -> Bool {
        decisions.first { $0.kind == stream.kind && $0.sourceIndex == stream.sourceIndex }?.action == .copy
    }
}

extension InputSpec {
    fileprivate func title(at index: Int) -> String? { streams.first { $0.index == index }?.title }
}
