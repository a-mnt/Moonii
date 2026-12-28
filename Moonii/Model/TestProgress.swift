import Foundation

/// Avancement du test, écrit par le fil de la boîte et lu par l'interface.
final class TestProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var value = (fraction: 0.0, bytes: 0)
    func set(_ fraction: Double, _ bytes: Int) { lock.lock(); value = (max(value.fraction, fraction), bytes); lock.unlock() }
    func get() -> (fraction: Double, bytes: Int) { lock.lock(); defer { lock.unlock() }; return value }
}
