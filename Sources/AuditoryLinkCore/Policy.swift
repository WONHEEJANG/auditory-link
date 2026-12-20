import Foundation

public enum SharingPolicyMode: String, Codable {
    /// Raw audio is blocked entirely; measurement values, spectrogram and aliases are still shared.
    case measureOnly = "measure_only"
    /// Raw audio requires a fresh one-time user approval for every transfer (30 s TTL, default deny).
    case approvalRequired = "approval_required"
}

public enum ConsentDecision: String {
    case allow
    case deny
}

public struct AudioRequest: Equatable {
    public let recipient: String
    public let sessionId: String
    public let rangeId: String
    public let durationMs: Int

    public init(recipient: String, sessionId: String, rangeId: String, durationMs: Int) {
        self.recipient = recipient
        self.sessionId = sessionId
        self.rangeId = rangeId
        self.durationMs = durationMs
    }
}

public struct PendingApproval: Equatable {
    public let id: String
    public let request: AudioRequest
    public let requestedAt: Date
    public let expiresAt: Date

    public func remainingSeconds(now: Date = Date()) -> Int {
        return max(0, Int(ceil(expiresAt.timeIntervalSince(now))))
    }
}

public enum AudioAccessResult {
    case granted(approvalId: String)
    case pending(PendingApproval)
    case denied(reason: String)
    case pendingBusy(existing: PendingApproval)
}

public enum ConsentResolveResult {
    case allowed(approvalId: String)
    case denied(approvalId: String, reason: String)
    case expired(approvalId: String)
    case unknown
}

/// Raw-audio sharing policy. Only ONE approval window can be pending at a time (QA-06);
/// an approval grants exactly one transfer of one (recipient, session, range, duration) request (SEC-03).
public final class PolicyManager {
    private let lock = NSLock()
    private var _mode: SharingPolicyMode = .approvalRequired
    private var pending: PendingApproval? = nil
    private var grant: PendingApproval? = nil
    private var deniedRequest: AudioRequest? = nil
    private var approvalCounter = 0
    private let ttl: TimeInterval

    /// Called (on the main queue) whenever a new approval must be shown to the user.
    public var onApprovalNeeded: ((PendingApproval) -> Void)?

    public init(ttl: TimeInterval = Double(ALApprovalTTLSeconds)) {
        self.ttl = ttl
    }

    public var mode: SharingPolicyMode {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _mode
        }
        set {
            lock.lock()
            _mode = newValue
            pending = nil
            grant = nil
            deniedRequest = nil
            lock.unlock()
        }
    }

    public func currentPending(now: Date = Date()) -> PendingApproval? {
        lock.lock()
        defer { lock.unlock() }
        guard let p = pending, now <= p.expiresAt else { return nil }
        return p
    }

    /// Entry point for every raw-audio request.
    public func requestAccess(_ request: AudioRequest, now: Date = Date()) -> AudioAccessResult {
        var notify: PendingApproval? = nil
        let result: AudioAccessResult
        lock.lock()
        if _mode == .measureOnly {
            lock.unlock()
            return .denied(reason: "measure_only_policy")
        }
        // 0) The user explicitly denied this exact request: keep denying until a new range/request arrives.
        if let denied = deniedRequest {
            if denied == request {
                lock.unlock()
                return .denied(reason: "user_denied")
            } else {
                deniedRequest = nil
            }
        }
        // 1) An approved, unconsumed grant.
        if let g = grant {
            if now > g.expiresAt {
                grant = nil
                lock.unlock()
                return .denied(reason: "approval_expired")
            } else if g.request == request {
                grant = nil // single use
                lock.unlock()
                return .granted(approvalId: g.id)
            } else {
                // A grant only covers the request the user actually saw.
                grant = nil
            }
        }
        // 2) An existing pending window.
        if let p = pending {
            if now > p.expiresAt {
                pending = nil
                if p.request == request {
                    lock.unlock()
                    return .denied(reason: "approval_expired")
                }
            } else if p.request == request {
                result = .pending(p)
                lock.unlock()
                return result
            } else {
                result = .pendingBusy(existing: p)
                lock.unlock()
                return result
            }
        }
        // 3) Open a new approval window.
        approvalCounter += 1
        let newPending = PendingApproval(id: "ap\(approvalCounter)", request: request, requestedAt: now, expiresAt: now.addingTimeInterval(ttl))
        pending = newPending
        notify = newPending
        result = .pending(newPending)
        lock.unlock()

        if let notify = notify, let cb = onApprovalNeeded {
            DispatchQueue.main.async { cb(notify) }
        }
        return result
    }

    /// Resolves the pending approval window (called only from the app UI or the test-only consent endpoint).
    public func resolve(approvalId: String, decision: ConsentDecision, now: Date = Date()) -> ConsentResolveResult {
        lock.lock()
        defer { lock.unlock() }
        guard let p = pending, p.id == approvalId else { return .unknown }
        pending = nil
        if decision == .allow && now <= p.expiresAt {
            grant = PendingApproval(id: p.id, request: p.request, requestedAt: p.requestedAt, expiresAt: p.expiresAt)
            return .allowed(approvalId: p.id)
        }
        if now > p.expiresAt {
            return .expired(approvalId: p.id)
        }
        deniedRequest = p.request
        return .denied(approvalId: p.id, reason: "user_denied")
    }

    /// Drops any pending window or grant (policy change, stop/clear, pass change).
    public func cancelAll() {
        lock.lock()
        pending = nil
        grant = nil
        deniedRequest = nil
        lock.unlock()
    }
}
