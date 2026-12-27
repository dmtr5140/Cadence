//
//  RetryPolicy.swift
//  SwiftyTube
//
//  Created by 686udjie on 03/10/2026.
//

import Foundation

/// Exponential backoff with jitter. First retry waits `baseDelaySeconds`.
public struct RetryPolicy: Sendable {
    public var maxAttempts: Int
    public var baseDelaySeconds: TimeInterval
    public var factor: Double
    public var maxDelaySeconds: TimeInterval
    public var jitterSeconds: TimeInterval

    public init(
        maxAttempts: Int,
        baseDelaySeconds: TimeInterval,
        factor: Double,
        maxDelaySeconds: TimeInterval,
        jitterSeconds: TimeInterval
    ) {
        self.maxAttempts = maxAttempts
        self.baseDelaySeconds = baseDelaySeconds
        self.factor = factor
        self.maxDelaySeconds = maxDelaySeconds
        self.jitterSeconds = jitterSeconds
    }

    @available(iOS 16.0, macOS 13.0, *)
    public init(
        maxAttempts: Int,
        baseDelay: Duration,
        factor: Double,
        maxDelay: Duration,
        jitter: Duration
    ) {
        self.maxAttempts = maxAttempts
        self.baseDelaySeconds = Self.seconds(from: baseDelay)
        self.factor = factor
        self.maxDelaySeconds = Self.seconds(from: maxDelay)
        self.jitterSeconds = Self.seconds(from: jitter)
    }

    public static let innerTube = RetryPolicy(
        maxAttempts: 3,
        baseDelaySeconds: 0.5,
        factor: 2,
        maxDelaySeconds: 30,
        jitterSeconds: 0.2
    )

    public static let singleAttempt = RetryPolicy(
        maxAttempts: 1,
        baseDelaySeconds: 0,
        factor: 1,
        maxDelaySeconds: 0,
        jitterSeconds: 0
    )

    @available(iOS 16.0, macOS 13.0, *)
    public func delay(for attempt: Int) -> Duration {
        let totalMs = Int((delaySeconds(for: attempt) * 1000).rounded())
        return .milliseconds(totalMs)
    }

    public func delaySeconds(for attempt: Int) -> TimeInterval {
        let exponential = baseDelaySeconds * pow(factor, Double(max(attempt, 0)))
        let capped = min(exponential, maxDelaySeconds)
        let maxJitterMs = max(0, Int((jitterSeconds * 1000).rounded()))
        let jitterOffset = maxJitterMs > 0 ? Double(Int.random(in: 0 ... maxJitterMs)) / 1000 : 0
        return capped + jitterOffset
    }

    public func run<T>(
        _ operation: @Sendable () async throws -> T,
        isRetryable: @Sendable (Error) -> Bool,
        onRetry: (@Sendable (Int, Error) -> Void)? = nil
    ) async throws -> T {
        var lastError: Error?
        for attempt in 0 ..< maxAttempts {
            do {
                return try await operation()
            } catch {
                lastError = error
                guard attempt < maxAttempts - 1, isRetryable(error) else { break }
                onRetry?(attempt, error)
                let nanoseconds = UInt64(max(0, delaySeconds(for: attempt)) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
            }
        }
        throw lastError ?? RetryError.exhausted
    }

    @available(iOS 16.0, macOS 13.0, *)
    private static func seconds(from duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1_000_000_000_000_000_000
    }
}

public enum RetryError: Error, Sendable, Equatable {
    /// The policy allowed zero attempts, so nothing ran.
    case exhausted
}
