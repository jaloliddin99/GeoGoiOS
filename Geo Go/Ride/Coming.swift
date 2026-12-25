/// The "I'm coming" button: only there while the driver waits at the pickup.
enum Coming {
    case hidden, ready, sending, sent

    /// What it is once the server has told the order's state and whether it knows that the passenger is coming.
    func after(state: Int, isComing: Bool?) -> Coming {
        guard state == 3 else { return .hidden }
        if isComing == true { return .sent }
        // An answer that does not say it (yet) takes nothing back.
        return self == .hidden ? .ready : self
    }
}
