import Foundation
import Observation

#if canImport(HuggingFace)
import HuggingFace
#endif
#if canImport(MLXAudioCore)
import MLXAudioCore
#endif

/// Hugging Face endpoints used for on-device model downloads.
///
/// `hf-mirror.com` is preferred because it is reachable from mainland China;
/// the official Hub is kept as a fallback so downloads still work when the
/// mirror is down.
nonisolated enum HuggingFaceMirror {
    static let endpoints = ["https://hf-mirror.com", "https://huggingface.co"]
}

enum HuggingFaceMirrorError: LocalizedError {
    case invalidRepository(String)
    case noEndpointAvailable

    var errorDescription: String? {
        switch self {
        case .invalidRepository(let repo):
            return "Invalid Hugging Face repository: \(repo)"
        case .noEndpointAvailable:
            return "No Hugging Face endpoint available"
        }
    }
}

#if canImport(HuggingFace) && canImport(MLXAudioCore)
extension HuggingFaceMirror {

    static func cache() -> HubCache {
        HubCache(location: .fixed(directory: StorageManager.modelCacheDirectory))
    }

    /// Resolves a model from the local cache or downloads it through the
    /// mirror, retrying against the official Hub if the mirror fails.
    ///
    /// The model lands in the same `mlx-audio/<repo>` working copy that the
    /// MLX `fromPretrained` helpers expect, so callers can invoke those helpers
    /// afterwards and they will hit the cache without touching the network.
    static func ensureModelDownloaded(
        repoID: String,
        requiredExtension: String = "safetensors",
        additionalMatchingPatterns: [String] = [],
        progress: (@MainActor @Sendable (Progress) -> Void)? = nil
    ) async throws -> URL {
        guard let repo = Repo.ID(rawValue: repoID) else {
            throw HuggingFaceMirrorError.invalidRepository(repoID)
        }
        let cache = cache()
        var lastError: Error?

        for (index, endpoint) in endpoints.enumerated() {
            guard let host = URL(string: endpoint) else { continue }
            let client = HubClient(host: host, cache: cache)
            do {
                return try await ModelUtils.resolveOrDownloadModel(
                    client: client,
                    cache: cache,
                    repoID: repo,
                    requiredExtension: requiredExtension,
                    additionalMatchingPatterns: additionalMatchingPatterns,
                    progressHandler: progress
                )
            } catch {
                lastError = error
                guard index < endpoints.count - 1 else { break }
                removePartialDownload(repo: repo, cache: cache)
            }
        }

        throw lastError ?? HuggingFaceMirrorError.noEndpointAvailable
    }

    private static func removePartialDownload(repo: Repo.ID, cache: HubCache) {
        let workingCopy = cache.cacheDirectory
            .appendingPathComponent("mlx-audio")
            .appendingPathComponent(repo.description.replacingOccurrences(of: "/", with: "_"))
        try? FileManager.default.removeItem(at: workingCopy)
        try? FileManager.default.removeItem(at: cache.repoDirectory(repo: repo, kind: .model))
    }
}
#endif

// MARK: - Progress Tracking

/// Byte progress + smoothed download speed for a model download.
///
/// `Progress` from the Hugging Face client is sampled roughly every 100 ms;
/// the speed is smoothed so the label does not jitter while the number of
/// bytes grows in uneven chunks.
@MainActor
@Observable
final class ModelDownloadMonitor {
    private(set) var fraction: Double = 0
    private(set) var completedBytes: Int64 = 0
    private(set) var totalBytes: Int64 = 0
    private(set) var bytesPerSecond: Double = 0

    private var lastSampleBytes: Int64 = 0
    private var lastSampleTime: Date?
    private var smoothedSpeed: Double = 0

    func begin() {
        fraction = 0
        completedBytes = 0
        totalBytes = 0
        bytesPerSecond = 0
        lastSampleBytes = 0
        lastSampleTime = nil
        smoothedSpeed = 0
    }

    func update(_ progress: Progress) {
        let done = max(0, progress.completedUnitCount)
        let total = max(0, progress.totalUnitCount)
        completedBytes = done
        totalBytes = total
        if total > 0 {
            fraction = min(1, max(0, Double(done) / Double(total)))
        }

        let now = Date()
        if let lastSampleTime {
            let interval = now.timeIntervalSince(lastSampleTime)
            guard interval >= 0.35 else { return }
            let instantaneous = Double(done - lastSampleBytes) / interval
            if instantaneous >= 0 {
                smoothedSpeed = smoothedSpeed == 0
                    ? instantaneous
                    : smoothedSpeed * 0.65 + instantaneous * 0.35
            }
            self.lastSampleTime = now
            lastSampleBytes = done
            bytesPerSecond = max(0, smoothedSpeed)
        } else {
            lastSampleTime = now
            lastSampleBytes = done
        }
    }

    func finish() {
        fraction = 1
        bytesPerSecond = 0
    }

    func fail() {
        bytesPerSecond = 0
    }
}

nonisolated enum ModelDownloadFormat {
    static func percent(_ fraction: Double) -> String {
        let clamped = min(1, max(0, fraction))
        return "\(Int((clamped * 100).rounded()))%"
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 1 else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }

    /// e.g. `12.4 MB / 55.8 MB · 3.2 MB/s`
    static func detail(completed: Int64, total: Int64, bytesPerSecond: Double) -> String {
        var parts: [String] = []
        if total > 0 {
            parts.append("\(bytes(completed)) / \(bytes(total))")
        } else if completed > 0 {
            parts.append(bytes(completed))
        }
        let speedText = speed(bytesPerSecond)
        if !speedText.isEmpty {
            parts.append(speedText)
        }
        return parts.joined(separator: " · ")
    }
}
