import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@Suite("EntryTimeline projection functions")
struct EntryTimelineProjectionTests {
    // MARK: - Fixtures

    private static let fixedToday = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15
    private static let fixedYesterday = Date(timeIntervalSince1970: 1_800_000_000 - 86400)
    private static let fixedTwoDaysAgo = Date(timeIntervalSince1970: 1_800_000_000 - 172_800)
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    private func entry(id: String, createdAt: Date, source: EntrySource = .typedText) -> LearningEntry {
        LearningEntry(
            id: id,
            spaceID: "test",
            title: "T",
            body: "b",
            source: source,
            scene: "s",
            createdAt: createdAt
        )
    }

    // MARK: - groupEntriesByDay

    @Test("groups entries by calendar day with newest day first")
    func groupsEntriesByDayWithTodayFirst() {
        let e1 = entry(id: "e1", createdAt: Self.fixedToday)
        let e2 = entry(id: "e2", createdAt: Self.fixedYesterday)
        let entries = [e1, e2] // already newest-first from repository
        let groups = groupEntriesByDay(entries, calendar: calendar)

        #expect(groups.count == 2)
        #expect(groups[0].entries.map(\.id) == ["e1"])
        #expect(groups[1].entries.map(\.id) == ["e2"])
    }

    @Test("entries from the same day are grouped together")
    func groupsEntriesFromSameDayTogether() {
        let t0 = Self.fixedToday
        let t1 = t0 - 3600 // 1 hour earlier, same day
        let e1 = entry(id: "e1", createdAt: t0)
        let e2 = entry(id: "e2", createdAt: t1)
        let groups = groupEntriesByDay([e1, e2], calendar: calendar)

        #expect(groups.count == 1)
        #expect(groups[0].entries.count == 2)
    }

    @Test("empty input produces no groups")
    func emptyInputProducesNoGroups() {
        let groups = groupEntriesByDay([], calendar: calendar)
        #expect(groups.isEmpty)
    }

    @Test("single entry produces one group")
    func singleEntryProducesOneGroup() {
        let e = entry(id: "e1", createdAt: Self.fixedToday)
        let groups = groupEntriesByDay([e], calendar: calendar)
        #expect(groups.count == 1)
        #expect(groups[0].entries.count == 1)
    }

    @Test("Day slices preserve source indices across both daylight-saving transitions")
    func keepsSourceRanges() throws {
        var local = calendar
        local.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let start = try #require(local.date(from: DateComponents(year: 2026, month: month, day: day)))
            let end = start.addingTimeInterval(Double(hours * 3600))
            let dates = [end, end - 1, start, start, start - 1]
            let entries = dates.enumerated().map { entry(id: String($0.offset), createdAt: $0.element) }
            let groups = groupEntriesByDay(entries, calendar: local)
            #expect(groups.map { Array($0.entries.indices) } == [[0], [1, 2, 3], [4]])
            #expect(groups.flatMap { $0.entries.map(\.id) } == entries.map(\.id))
            #expect(groups.map(\.date) == [end, start, local.startOfDay(for: start - 1)])
        }
    }

    @Test("Measure grouping of dense and distributed timelines",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_TIMELINE_BENCHMARK"] == "1"))
    func benchmarkGrouping() {
        let clock = ContinuousClock()
        let local = calendar
        for perDay in [2000, 20, 1] {
            let entries = (0 ..< 2000).map { index in
                entry(id: String(index), createdAt: Self.fixedToday - Double(index / perDay) * 86400)
            }
            var samples = [Duration]()
            for _ in 0 ..< 5 {
                let start = clock.now
                let groups = groupEntriesByDay(entries, calendar: local)
                samples.append(start.duration(to: clock.now))
                #expect(groups.count == entries.count / perDay)
                #expect(groups.flatMap { $0.entries.map(\.id) } == entries.map(\.id))
            }
            print("timeline median perDay=\(perDay) duration=\(samples.sorted()[2])")
        }
    }

    // MARK: - timelineCounts

    @Test("total count equals entry count")
    func totalCountEqualsEntryCount() {
        let entries = [
            entry(id: "e1", createdAt: Self.fixedToday),
            entry(id: "e2", createdAt: Self.fixedYesterday),
        ]
        let counts = timelineCounts(
            entries: entries,
            practiceReadiness: [:],
            today: Self.fixedToday,
            calendar: calendar
        )
        #expect(counts.total == 2)
    }

    @Test("today count only includes entries from today")
    func todayCountOnlyIncludesToday() {
        let entries = [
            entry(id: "today1", createdAt: Self.fixedToday),
            entry(id: "today2", createdAt: Self.fixedToday - 3600),
            entry(id: "yesterday", createdAt: Self.fixedYesterday),
        ]
        let counts = timelineCounts(
            entries: entries,
            practiceReadiness: [:],
            today: Self.fixedToday,
            calendar: calendar
        )
        #expect(counts.today == 2)
    }

    @Test("photo count only includes photoWriting entries")
    func photoCountOnlyIncludesPhotoWriting() {
        let entries = [
            entry(id: "e1", createdAt: Self.fixedToday, source: .photoWriting),
            entry(id: "e2", createdAt: Self.fixedToday, source: .typedText),
        ]
        let counts = timelineCounts(
            entries: entries,
            practiceReadiness: [:],
            today: Self.fixedToday,
            calendar: calendar
        )
        #expect(counts.photo == 1)
    }

    @Test("needsPractice count from practiceReadiness false values")
    func needsPracticeCountFromReadinessDict() {
        let e1 = entry(id: "e1", createdAt: Self.fixedToday)
        let e2 = entry(id: "e2", createdAt: Self.fixedToday)
        let e3 = entry(id: "e3", createdAt: Self.fixedToday)
        // e1: no key (no material) → not counted
        // e2: false (material, no recording) → counted
        // e3: true (material + completed recording) → not counted
        let practiceReadiness: [String: Bool] = ["e2": false, "e3": true]
        let counts = timelineCounts(
            entries: [e1, e2, e3],
            practiceReadiness: practiceReadiness,
            today: Self.fixedToday,
            calendar: calendar
        )
        #expect(counts.needsPractice == 1)
    }

    @Test("Counts and filtered rows agree, ignoring stale deposited and practice IDs")
    func matchingFilterCounts() {
        let entries = [
            entry(id: "e1", createdAt: Self.fixedToday, source: .photoWriting),
            entry(id: "e2", createdAt: Self.fixedToday),
            entry(id: "e3", createdAt: Self.fixedYesterday),
        ]
        let readiness = ["e1": false, "e2": true, "gone": false]
        let deposited: Set = ["e1", "e3", "gone"]
        let counts = timelineCounts(
            entries: entries, practiceReadiness: readiness, depositedEntryIDs: deposited,
            today: Self.fixedToday, calendar: calendar
        )
        #expect(counts.settled == 2)
        let expected: [EntryTimelineFilter: [String]] = [
            .all: ["e1", "e2", "e3"], .photo: ["e1"], .needsPractice: ["e1"], .settled: ["e1", "e3"],
        ]
        for filter in EntryTimelineFilter.allCases {
            let rows = filter.filtered(entries, practiceReadiness: readiness, depositedEntryIDs: deposited)
            #expect(rows.map(\.id) == expected[filter])
            #expect(counts.count(for: filter) == rows.count)
        }
    }

    @Test("Today is half-open even on the 25-hour fall-back day")
    func todayOnLongDay() throws {
        var local = calendar
        local.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let start = try #require(local.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let end = start.addingTimeInterval(25 * 3600)
        let dates = [end, end - 1, start, start - 1]
        let entries = dates.enumerated().map { entry(id: String($0.offset), createdAt: $0.element) }
        let counts = timelineCounts(entries: entries, practiceReadiness: [:], today: start, calendar: local)
        #expect(counts.today == 2)
    }
}
