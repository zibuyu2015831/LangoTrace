import Foundation
import LangoTraceCore
import LangoTraceData
import SwiftUI

// MARK: - Filter

enum EntryTimelineFilter: CaseIterable, Equatable, Hashable {
    case all
    case photo
    case needsPractice
    case settled

    var titleKey: String {
        switch self {
        case .all: "pad.filter.all"
        case .photo: "entrySource.photoWriting"
        case .needsPractice: "pad.filter.needsPractice"
        case .settled: "filter.settled"
        }
    }

    func filtered(
        _ entries: [LearningEntry], practiceReadiness: [String: Bool], depositedEntryIDs: Set<String>
    ) -> [LearningEntry] {
        guard self != .all else { return entries }
        return entries.filter { entry in
            includes(
                entry: entry,
                hasMaterialWithoutRecording: practiceReadiness[entry.id] == false,
                hasPhotoAttachment: false,
                hasDepositedMemory: depositedEntryIDs.contains(entry.id)
            )
        }
    }

    /// hasMaterialWithoutRecording: caller computes `practiceReadiness[entry.id] == false`
    /// (present in dict = has material, value false = no completed recording yet).
    /// hasPhotoAttachment: caller provides per-entry attachment presence.
    /// hasDepositedMemory: caller computes `depositedEntryIDs.contains(entry.id)` (E7) — an entry
    /// is "settled" once at least one of its memory candidates has been deposited.
    func includes(
        entry: LearningEntry,
        hasMaterialWithoutRecording: Bool,
        hasPhotoAttachment: Bool,
        hasDepositedMemory: Bool = false
    ) -> Bool {
        switch self {
        case .all: true
        case .photo: entry.source == .photoWriting || hasPhotoAttachment
        case .needsPractice: hasMaterialWithoutRecording
        case .settled: hasDepositedMemory
        }
    }
}

// MARK: - Day grouping

struct EntryDayGroup: Identifiable {
    let date: Date
    let entries: ArraySlice<LearningEntry>

    var id: TimeInterval {
        date.timeIntervalSince1970
    }
}

/// Groups `entries` (already sorted newest-first) into day buckets while preserving order.
/// Returns groups newest-day-first, each group's entries in the original order.
func groupEntriesByDay(_ entries: [LearningEntry], calendar: Calendar = .current) -> [EntryDayGroup] {
    var groups: [EntryDayGroup] = []
    var start = entries.startIndex
    while start < entries.endIndex {
        // Descending order bounds the upper edge. Only compute local midnight once per day.
        let dayStart = calendar.startOfDay(for: entries[start].createdAt)
        var end = start + 1
        while end < entries.endIndex, entries[end].createdAt >= dayStart {
            end += 1
        }
        groups.append(EntryDayGroup(date: dayStart, entries: entries[start ..< end]))
        start = end
    }
    return groups
}

// MARK: - Counts

struct EntryTimelineCounts {
    let total: Int
    let today: Int
    let photo: Int
    let needsPractice: Int
    let settled: Int

    func count(for filter: EntryTimelineFilter) -> Int {
        switch filter {
        case .all: total
        case .photo: photo
        case .needsPractice: needsPractice
        case .settled: settled
        }
    }
}

/// `practiceReadiness`: entryID → hasCompletedRecording (true = done, false = material but no recording).
/// `today`: reference date for "today" window — pass `Date()` in production, a fixed date in tests.
func timelineCounts(
    entries: [LearningEntry],
    practiceReadiness: [String: Bool],
    depositedEntryIDs: Set<String> = [],
    today: Date,
    calendar: Calendar = .current
) -> EntryTimelineCounts {
    let interval = calendar.dateInterval(of: .day, for: today)
    var todayCount = 0
    var photoCount = 0
    var needsPracticeCount = 0
    var settledCount = 0

    for entry in entries {
        if let interval, entry.createdAt >= interval.start, entry.createdAt < interval.end {
            todayCount += 1
        }
        if entry.source == .photoWriting {
            photoCount += 1
        }
        if practiceReadiness[entry.id] == false {
            needsPracticeCount += 1
        }
        if depositedEntryIDs.contains(entry.id) {
            settledCount += 1
        }
    }

    return EntryTimelineCounts(
        total: entries.count,
        today: todayCount,
        photo: photoCount,
        needsPractice: needsPracticeCount,
        settled: settledCount
    )
}

// MARK: - Material status

enum EntryMaterialStatus: Equatable {
    case noMaterial
    case stale(sentenceCount: Int)
    case fresh(sentenceCount: Int)
}

func materialStatus(entry: LearningEntry, rendering: LearningRendering?) -> EntryMaterialStatus {
    guard let rendering else { return .noMaterial }
    let currentHash = LearningMaterialTextHash.sha256(for: entry.body)
    if rendering.sourceEntryBodyHash != currentHash {
        return .stale(sentenceCount: rendering.sentences.count)
    }
    return .fresh(sentenceCount: rendering.sentences.count)
}

// MARK: - Material status pill view

struct EntryMaterialStatusPill: View {
    let entry: LearningEntry
    let rendering: LearningRendering?

    private var status: EntryMaterialStatus {
        materialStatus(entry: entry, rendering: rendering)
    }

    var body: some View {
        switch status {
        case .noMaterial:
            pill(key: "entry.material.status.none", image: "sparkles")
        case .stale:
            pill(key: "entry.material.status.stale", image: "clock.arrow.circlepath")
        case let .fresh(count):
            InlineStatusLabel(
                text: freshLabel(count: count),
                systemImage: "text.book.closed"
            )
        }
    }

    private func pill(key: String, image: String) -> some View {
        InlineStatusLabel(localizedTextKey: key, systemImage: image)
    }

    private func freshLabel(count: Int) -> String {
        String(format: localizedString("entry.material.status.fresh"), count)
    }
}
