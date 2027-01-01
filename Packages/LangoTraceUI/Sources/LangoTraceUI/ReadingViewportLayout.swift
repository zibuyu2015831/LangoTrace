import Foundation
import LangoTraceCore

struct ReadingSourceVersion: Hashable {
    let documentID: String
    let spaceID: String
    let revision: Int
    let structure: Int

    func matches(_ anchor: ReadingPosition.Anchor) -> Bool {
        anchor.contentRevision == revision && anchor.structureVersion == structure
    }
}

extension ReadingSourceVersion {
    init(_ document: ReadingLibraryDocumentContent) {
        self.init(
            documentID: document.id, spaceID: document.spaceID,
            revision: document.contentRevision, structure: document.structureVersion
        )
    }
}

/// Frames are measured in scroll content coordinates. Header and padding do not count as text.
struct ReadingViewportLayout {
    private let frames: [CGRect]
    private let lengths: [Int]
    private let top: CGFloat
    private let bottom: CGFloat

    init?(frames: [CGRect], lengths: [Int]) {
        guard let first = frames.first, let last = frames.last, frames.count == lengths.count,
              frames.allSatisfy({ $0.height > 0 && $0.minY.isFinite && $0.maxY.isFinite }),
              zip(frames, frames.dropFirst()).allSatisfy({ $0.maxY <= $1.minY }),
              lengths.allSatisfy({ $0 >= 0 })
        else { return nil }
        self.frames = frames
        self.lengths = lengths
        top = first.minY
        bottom = last.maxY
    }

    func fits(in rect: CGRect) -> Bool {
        rect.minY <= top && rect.maxY >= bottom - 0.5
    }

    func restore(_ position: ReadingPosition, source: ReadingSourceVersion) -> CGFloat {
        guard let anchor = position.anchor, source.matches(anchor),
              frames.indices.contains(anchor.blockIndex),
              (0 ... lengths[anchor.blockIndex]).contains(anchor.characterOffset)
        else {
            return top + (bottom - top) * CGFloat(position.percent) / 100
        }
        let frame = frames[anchor.blockIndex]
        let fraction = CGFloat(anchor.characterOffset) / CGFloat(max(1, lengths[anchor.blockIndex]))
        return frame.minY + frame.height * fraction
    }

    func position(in rect: CGRect, source: ReadingSourceVersion, now: Date = Date()) -> ReadingPosition? {
        guard rect.height > 0, rect.minY.isFinite, rect.maxY.isFinite, rect.maxY > top, rect.minY < bottom else {
            return nil
        }
        let visibleTop = max(top, rect.minY)
        var low = 0
        var high = frames.count - 1
        while low < high {
            let middle = (low + high) / 2
            if frames[middle].maxY <= visibleTop {
                low = middle + 1
            } else {
                high = middle
            }
        }
        let frame = frames[low]
        let fraction = max(0, (visibleTop - frame.minY) / frame.height)
        let last = frames[frames.count - 1]
        let finished = rect.maxY >= bottom - 0.5
            && (last.height > rect.height || rect.minY <= last.minY + 0.5)
        let anchor = ReadingPosition.Anchor(
            blockIndex: low, characterOffset: Int((fraction * CGFloat(lengths[low])).rounded()),
            structureVersion: source.structure, contentRevision: source.revision
        )
        return ReadingPosition(
            percent: finished ? 100 : min(99, Int(100 * (visibleTop - top) / (bottom - top))),
            anchor: anchor, completedAt: finished ? now : nil
        )
    }
}
