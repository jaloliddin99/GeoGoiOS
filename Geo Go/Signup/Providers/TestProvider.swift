#if DEBUG
/// Answers at once with what the test server made up.
struct TestProvider: SignupProvider {
    let method: SignupMethod
    let testMode: TestMode

    func signIn(_ invitation: SignupChallenge.Invitation) async throws -> SignupProof {
        guard let proof = testMode.proof(for: invitation) else {
            throw SignupFailure(problem: .unavailable, code: "NO_TEST_PROOF")
        }
        return proof
    }
}
#endif
