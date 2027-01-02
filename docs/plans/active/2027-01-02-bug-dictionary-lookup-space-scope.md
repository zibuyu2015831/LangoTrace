# Dictionary lookup event language-space boundary

状态：Implemented
自审核状态：Reviewed
类型：bug
创建日期：2027-01-02
最后更新日期：2027-01-02
- Branch: `fix/dictionary-lookup-space-scope`
- Base: `fix/reading-library-space-scope`
- Scope: ensure dictionary lookup event recording and reads honor the active language-space lifecycle.

## Problem

`GRDBDictionaryLookupEventRepository` currently inserts events for missing or soft-deleted language spaces and returns active events after a space is deleted. This leaves analysis-ledger input outside the language-space boundary used by the rest of the data layer.

## Plan review

- TDD first: add failing tests for recording into a missing/deleted space and reading after space deletion.
- Minimal implementation: use the existing same-transaction `Database.hasActiveLanguageSpace` seam. Invalid or inactive write input throws `LanguageSpaceError.notFound`, while inactive reads return an empty list.
- Do not alter event retention or soft-delete semantics.
- Focused verification: `swift test --package-path Packages/LangoTraceData --jobs 2 --no-parallel --filter 'AnalysisLedgerMigrationAndRepositoryTests'`.
- Additional checks: SwiftFormat, SwiftLint on changed files, iOS SDK syntax parse, `scripts/check-docs`.
- No CI or full app build because this is an isolated Data package boundary fix.

## Implementation and verification

Implemented after the tests failed. Updated the handoff and review index with the final code snapshot and focused verification results.

## Remaining risk

This does not change dictionary lookup UI or analysis scheduling. Real-device lifecycle behavior remains covered by the existing app-level manual regression checklist.
