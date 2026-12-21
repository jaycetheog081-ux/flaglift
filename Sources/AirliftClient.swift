import Foundation

enum AirliftError: LocalizedError {
    case noPairingFile
    case callFailed(operation: String, message: String)

    var errorDescription: String? {
        switch self {
        case .noPairingFile:
            return "No pairing file. Pair this device in the Pairing tab or import a pairing file first."
        case let .callFailed(operation, message):
            return "AirLift \(operation) failed: \(message)"
        }
    }
}

private final class AirliftLogBox {
    let handler: (String) -> Void

    init(_ handler: @escaping (String) -> Void) {
        self.handler = handler
    }
}

private let airliftLogTrampoline: ALLogCallback = { ctx, msg in
    guard let ctx, let msg else { return }
    let box = Unmanaged<AirliftLogBox>.fromOpaque(ctx).takeUnretainedValue()
    box.handler(String(cString: msg))
}

/// Thin Swift wrapper over the AirliftFFI C surface.
/// Every call blocks; invoke from a background queue/thread, never the main thread.
final class AirliftClient {
    static let shared = AirliftClient()
    private init() {}

    // MARK: - Target hosts

    /// Sets the primary RSD host and extra candidate hosts used by the Rust tunnel layer.
    func configureHosts(primary: String?, extra: [String]) {
        let trimmedPrimary = primary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedPrimary.isEmpty {
            _ = al_set_target_host(nil)
        } else {
            trimmedPrimary.withCString { _ = al_set_target_host($0) }
        }

        let cleaned = extra
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if cleaned.isEmpty {
            _ = al_set_target_hosts(nil, 0)
            return
        }

        let owned = cleaned.map { strdup($0) }
        defer { owned.forEach { free($0) } }

        let pointers: [UnsafePointer<CChar>?] = owned.map { UnsafePointer($0) }
        pointers.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress {
                _ = al_set_target_hosts(base, buffer.count)
            }
        }
    }

    // MARK: - Logging context

    private func withLogContext<T>(
        _ log: ((String) -> Void)?,
        _ body: (ALLogCallback, UnsafeMutableRawPointer) -> T
    ) -> T {
        let box = AirliftLogBox { line in
            LogCenter.shared.append(line)
            log?(line)
        }
        let ctx = Unmanaged.passRetained(box).toOpaque()
        defer { Unmanaged<AirliftLogBox>.fromOpaque(ctx).release() }
        return body(airliftLogTrampoline, ctx)
    }

    private func copyError(_ pointer: UnsafeMutablePointer<CChar>?) -> String? {
        guard let pointer else { return nil }
        defer { al_string_free(pointer) }
        let value = String(cString: pointer)
        return value.isEmpty ? nil : value
    }

    // MARK: - AirTraffic operations

    /// Read one absolute iOS file through the AirTraffic escape.
    func readFile(pairingPath: String, iosPath: String, log: ((String) -> Void)? = nil) throws -> Data {
        var outData: UnsafeMutablePointer<UInt8>?
        var outLen: Int = 0
        var outError: UnsafeMutablePointer<CChar>?

        let rc: Int32 = withLogContext(log) { callback, ctx in
            pairingPath.withCString { pairingC in
                iosPath.withCString { pathC in
                    al_exploit_read_file(
                        pairingC,
                        pathC,
                        callback,
                        ctx,
                        &outData,
                        &outLen,
                        &outError
                    )
                }
            }
        }

        let errorText = copyError(outError)

        guard rc == 0 else {
            if let outData { al_bytes_free(outData, outLen) }
            throw AirliftError.callFailed(
                operation: "read \(iosPath)",
                message: errorText ?? "return code \(rc)"
            )
        }

        guard let outData else { return Data() }
        defer { al_bytes_free(outData, outLen) }
        return Data(bytes: outData, count: outLen)
    }

    /// Write every non-hidden regular file in `sourceDir` into `targetDir` on the device.
    /// The destination filename is the local filename.
    func writeDirectory(
        pairingPath: String,
        sourceDir: String,
        targetDir: String,
        log: ((String) -> Void)? = nil
    ) throws {
        var outError: UnsafeMutablePointer<CChar>?

        let rc: Int32 = withLogContext(log) { callback, ctx in
            pairingPath.withCString { pairingC in
                sourceDir.withCString { sourceC in
                    targetDir.withCString { targetC in
                        al_exploit_write_dir(
                            pairingC,
                            sourceC,
                            targetC,
                            callback,
                            ctx,
                            &outError
                        )
                    }
                }
            }
        }

        let errorText = copyError(outError)
        guard rc == 0 else {
            throw AirliftError.callFailed(
                operation: "write \(targetDir)",
                message: errorText ?? "return code \(rc)"
            )
        }
    }

    /// Run AirLift's built-in canary: create a random file in `targetDir`, read it back, remove it.
    /// Returns the Rust JSON result. Throws when the canary was not recovered.
    func runCanary(pairingPath: String, targetDirectory: String, log: ((String) -> Void)? = nil) throws -> String {
        var outJSON: UnsafeMutablePointer<CChar>?
        var outError: UnsafeMutablePointer<CChar>?

        let rc: Int32 = withLogContext(log) { callback, ctx in
            pairingPath.withCString { pairingC in
                targetDirectory.withCString { targetC in
                    al_exploit_run(
                        pairingC,
                        targetC,
                        callback,
                        ctx,
                        &outJSON,
                        &outError
                    )
                }
            }
        }

        let errorText = copyError(outError)
        let jsonText = copyError(outJSON)  // frees with al_string_free

        guard rc == 0 else {
            throw AirliftError.callFailed(
                operation: "canary in \(targetDirectory)",
                message: errorText ?? "return code \(rc)"
            )
        }

        return jsonText ?? "{}"
    }

    /// Ask the device to respring through Diagnostics Relay over the pairing tunnel.
    func respring(pairingPath: String, log: ((String) -> Void)? = nil) throws {
        var outError: UnsafeMutablePointer<CChar>?

        let rc: Int32 = withLogContext(log) { callback, ctx in
            pairingPath.withCString { pairingC in
                al_device_respring(pairingC, callback, ctx, &outError)
            }
        }

        let errorText = copyError(outError)
        guard rc == 0 else {
            throw AirliftError.callFailed(
                operation: "respring",
                message: errorText ?? "return code \(rc)"
            )
        }
    }
}
