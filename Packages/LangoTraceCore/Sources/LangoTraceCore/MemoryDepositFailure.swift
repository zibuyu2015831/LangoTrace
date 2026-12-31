/// UI-safe failures for explicit local Memory deposits.
public enum MemoryDepositFailure: Error, Equatable, Sendable {
    case unavailable
    case other
}
