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

public struct AudioRequest: Equatable, Hashable {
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

/// v0.3 re-prompt cooldown: after an approval expires or the user denies, the same
/// (recipient, sessionId) pair may not open a new approval window for a while, so a
/// polling agent cannot make the consent window reappear every 30 s.
public struct ApprovalCooldown: Equatable {
    public let recipient: String
    public let sessionId: String
    public let until: Date
    /// "approval_expired" or "user_denied" — why the cooldown started.
    public let previousReason: String

    public func remainingSeconds(now: Date = Date()) -> Int {
        return max(0, Int(ceil(until.timeIntervalSince(now))))
    }

    public func isActive(now: Date) -> Bool {
        return now < until
    }
}

public enum AudioAccessResult {
    case granted(approvalId: String)
    case pending(PendingApproval)
    case denied(reason: String)
    case pendingBusy(existing: PendingApproval)
    /// v0.3: same (recipient, sessionId) is in the re-prompt cooldown; no window was opened.
    case cooldown(ApprovalCooldown)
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
    /// Exact requests the user denied: keep denying that exact request (no re-prompt).
    private var deniedRequests: Set<AudioRequest> = []
    /// Active re-prompt cooldowns keyed by "recipient\0sessionId".
    private var cooldowns: [String: ApprovalCooldown] = [:]
    private var approvalCounter = 0
    private let ttl: TimeInterval
    public let cooldownSeconds: TimeInterval

    /// Called (on the main queue) whenever a new approval must be shown to the user.
    public var onApprovalNeeded: ((PendingApproval) -> Void)?

    public init(ttl: TimeInterval = Double(ALApprovalTTLSeconds),
                cooldown: TimeInterval = Double(ALApprovalCooldownSeconds)) {
        self.ttl = ttl
        self.cooldownSeconds = cooldown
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
            deniedRequests = []
            cooldowns = [:]
            lock.unlock()
        }
    }

    public func currentPending(now: Date = Date()) -> PendingApproval? {
        lock.lock()
        defer { lock.unlock() }
        guard let p = pending, now <= p.expiresAt else { return nil }
        return p
    }

    private func cooldownKey(recipient: String, sessionId: String) -> String {
        return recipient + "\u{0}" + sessionId
    }

    /// Must be called with `lock` held.
    private func startCooldownLocked(recipient: String, sessionId: String, previousReason: String, now: Date) {
        guard cooldownSeconds > 0 else { return }
        let cd = ApprovalCooldown(recipient: recipient, sessionId: sessionId,
                                  until: now.addingTimeInterval(cooldownSeconds),
                                  previousReason: previousReason)
        cooldowns[cooldownKey(recipient: recipient, sessionId: sessionId)] = cd
    }

    /// Must be called with `lock` held. Returns the active cooldown, pruning an elapsed one.
    private func activeCooldownLocked(recipient: String, sessionId: String, now: Date) -> ApprovalCooldown? {
        let key = cooldownKey(recipient: recipient, sessionId: sessionId)
        guard let cd = cooldowns[key] else { return nil }
        if cd.isActive(now: now) { return cd }
        cooldowns.removeValue(forKey: key)
        return nil
    }

    /// The active cooldown for a (recipient, sessionId) pair, if any (capabilities reporting).
    public func currentCooldown(recipient: String, sessionId: String, now: Date = Date()) -> ApprovalCooldown? {
        lock.lock()
        defer { lock.unlock() }
        return activeCooldownLocked(recipient: recipient, sessionId: sessionId, now: now)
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
        // 0) The user explicitly denied this exact request: keep denying it (this wins
        //    over the cooldown so the reason stays user_denied for the exact request).
        if deniedRequests.contains(request) {
            lock.unlock()
            return .denied(reason: "user_denied")
        }
        // 1) An approved, unconsumed grant.
        if let g = grant {
            if now > g.expiresAt {
                grant = nil
                startCooldownLocked(recipient: g.request.recipient, sessionId: g.request.sessionId,
                                    previousReason: "approval_expired", now: now)
                lock.unlock()
                return .denied(reason: "approval_expired")
            } else if g.request == request {
                grant = nil // single use
                cooldowns.removeValue(forKey: cooldownKey(recipient: request.recipient, sessionId: request.sessionId))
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
                startCooldownLocked(recipient: p.request.recipient, sessionId: p.request.sessionId,
                                    previousReason: "approval_expired", now: now)
                if p.request == request {
                    lock.unlock()
                    return .denied(reason: "approval_expired")
                }
                // A different request from the same (recipient, session) falls into
                // the cooldown check below; other pairs may open a fresh window.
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
        // 3) Re-prompt cooldown for this (recipient, sessionId): no new window.
        if let cd = activeCooldownLocked(recipient: request.recipient, sessionId: request.sessionId, now: now) {
            lock.unlock()
            return .cooldown(cd)
        }
        // 4) Open a new approval window.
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
            cooldowns.removeValue(forKey: cooldownKey(recipient: p.request.recipient, sessionId: p.request.sessionId))
            return .allowed(approvalId: p.id)
        }
        if now > p.expiresAt {
            startCooldownLocked(recipient: p.request.recipient, sessionId: p.request.sessionId,
                                previousReason: "approval_expired", now: now)
            return .expired(approvalId: p.id)
        }
        deniedRequests.insert(p.request)
        startCooldownLocked(recipient: p.request.recipient, sessionId: p.request.sessionId,
                            previousReason: "user_denied", now: now)
        return .denied(approvalId: p.id, reason: "user_denied")
    }

    /// Drops any pending window, grant, denial memory and cooldown
    /// (policy change, stop/clear, session/pass change via epoch).
    public func cancelAll() {
        lock.lock()
        pending = nil
        grant = nil
        deniedRequests = []
        cooldowns = [:]
        lock.unlock()
    }
}
