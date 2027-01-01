import Foundation
import CryptoKit

/// Checks hammel-updates.pages.dev for a newer extractors.js, verifies its signature
/// and that it was signed for this app's bundle id, then hands it to ExtractorEngine
/// (which already does its own self-test before accepting it).
///
/// Nothing here ever touches the currently-working extractors_user.js unless every
/// check below passes. If anything fails, the app keeps running on whatever it had.
final class Updater {
    static let shared = Updater()
    private init() {}

    // MARK: - Configuration (only things that change are here)

    /// Where the manifest + files are hosted. Must end with the folder that holds
    /// manifest.json, extractors.js and extractors.js.sig.
    private let baseURL = URL(string: "https://hammel.pages.dev/latest/")!

    /// Raw 32-byte Ed25519 public key, base64-encoded. This is the PUBLIC half only —
    /// it can never be used to create a valid signature, only to check one.
    /// Matches ed25519_public.pem generated alongside ed25519_private.pem.
    private let publicKeyBase64 = "zrjGwiw0dCFbOTE0+dGKNq4y8AtLQrcmCAnZPxOsLxQ="

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    // MARK: - Manifest shape

    private struct Manifest: Decodable {
        let version: Int
        let bundle_id: String
        let sha256: String
        let file: String
    }

    enum UpdateOutcome {
        case upToDate
        case updated(newVersion: Int)
        case skipped(reason: String)
    }

    // MARK: - Entry point

    /// Call this once in the background (e.g. from the main scene's .task).
    /// Never throws, never blocks the UI; just reports what happened via completion.
    func checkForUpdate(completion: @escaping (UpdateOutcome) -> Void = { _ in }) {
        let manifestURL = baseURL.appendingPathComponent("manifest.json")
        session.dataTask(with: manifestURL) { [weak self] data, response, error in
            guard let self = self else { return }
            if let error = error {
                completion(.skipped(reason: "network error: \(error.localizedDescription)")); return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard let data = data else {
                completion(.skipped(reason: "empty response (status \(status))")); return
            }
            guard status == 200 else {
                let body = String(data: data.prefix(200), encoding: .utf8) ?? ""
                completion(.skipped(reason: "HTTP \(status): \(body)")); return
            }
            guard let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
                let body = String(data: data.prefix(200), encoding: .utf8) ?? ""
                completion(.skipped(reason: "bad JSON: \(body)")); return
            }

            // 1) Only bother if this is actually newer than what's already loaded.
            let currentVersion = ExtractorEngine.shared.info.version
            guard manifest.version > currentVersion else {
                completion(.upToDate); return
            }

            // 2) This file must have been signed specifically for this app.
            guard let myBundleId = Bundle.main.bundleIdentifier, myBundleId == manifest.bundle_id else {
                completion(.skipped(reason: "bundle id mismatch")); return
            }

            self.downloadAndVerify(manifest: manifest, completion: completion)
        }.resume()
    }

    // MARK: - Download + verify

    private func downloadAndVerify(manifest: Manifest, completion: @escaping (UpdateOutcome) -> Void) {
        let fileURL = baseURL.appendingPathComponent(manifest.file)
        let sigURL = baseURL.appendingPathComponent(manifest.file + ".sig")

        session.dataTask(with: fileURL) { [weak self] fileData, _, fileErr in
            guard let self = self, fileErr == nil, let fileData = fileData, !fileData.isEmpty else {
                completion(.skipped(reason: "download failed")); return
            }

            self.session.dataTask(with: sigURL) { sigData, _, sigErr in
                guard sigErr == nil, let sigData = sigData, !sigData.isEmpty else {
                    completion(.skipped(reason: "signature download failed")); return
                }

                // 3) Integrity: bytes must match the hash the manifest promised.
                let actualHash = Data(SHA256.hash(data: fileData)).base64EncodedString()
                guard actualHash == manifest.sha256 else {
                    completion(.skipped(reason: "hash mismatch")); return
                }

                // 4) Authenticity: signature must verify against our embedded public key.
                guard let keyData = Data(base64Encoded: self.publicKeyBase64),
                      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
                    completion(.skipped(reason: "bad embedded public key")); return
                }
                guard publicKey.isValidSignature(sigData, for: fileData) else {
                    completion(.skipped(reason: "invalid signature")); return
                }

                // 5) Everything checks out — hand it to the engine on the main thread.
                // ExtractorEngine.importFile does its own self-test; it will refuse and
                // report failure if the script doesn't work, without touching the old one.
                DispatchQueue.main.async {
                    do {
                        let tmpDir = FileManager.default.temporaryDirectory
                            .appendingPathComponent(UUID().uuidString, isDirectory: true)
                        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                        let tmpURL = tmpDir.appendingPathComponent("extractors.js")
                        try fileData.write(to: tmpURL, options: .atomic)
                        ExtractorEngine.shared.importFile(at: tmpURL) { result in
                            try? FileManager.default.removeItem(at: tmpDir)
                            switch result {
                            case .success(let newVersion):
                                completion(.updated(newVersion: newVersion))
                            case .failure(let err):
                                completion(.skipped(reason: "self-test failed: \(err)"))
                            }
                        }
                    } catch {
                        completion(.skipped(reason: "could not write temp file"))
                    }
                }
            }.resume()
        }.resume()
    }
}
