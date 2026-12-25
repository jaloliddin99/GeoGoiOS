import Foundation

var failed = 0
var passed = 0

func check<T: Equatable>(_ what: String, _ got: T, _ expected: T) {
    if got == expected { passed += 1 } else { failed += 1; print("FAILED \(what): got \(got), expected \(expected)") }
}

/// The problem with which `action` is refused; nil when it is not.
@MainActor
func refused(_ action: () async throws -> Void) async -> SignupProblem? {
    do { try await action() } catch { return (error as? SignupFailure)?.problem }
    return nil
}

/// The name of the error of `action`; "cancelled" when the passenger said no.
func errorName(_ action: () async throws -> Void) async -> String? {
    do { try await action() } catch { return error is SignupCancelled ? "cancelled" : (error as? SignupFailure)?.code }
    return nil
}

contractTests()
await accountTests()
await providerTests()
await testModeTests()

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
