import COnnxRuntime
import Foundation
import VoiceCore

/// One ONNX model, run on the CPU through ONNX Runtime's C API (1.32.0, MIT, vendored by `make vendor`).
/// What it is for: Silero VAD and Smart Turn are ONNX files, and ONNX Runtime is the one runtime that runs both and
/// builds with the Command Line Tools alone. No Swift package covers it: Microsoft's own Swift package went with its
/// GitHub repo in Nov 2026, sherpa-onnx's Swift API runs Silero but not a bare model like Smart Turn, and FluidAudio's
/// Core ML Silero takes 256 ms chunks only. So this is a thin, typed call over the C API's run, and nothing more.
/// Frozen by ModelTests (Silero's probabilities and Smart Turn's answer against the Python references).
public final class ONNXModel: @unchecked Sendable {
    public enum Input {
        case float([Float], shape: [Int64])
        case int64([Int64], shape: [Int64])
    }

    private static let api: UnsafePointer<OrtApi> = OrtGetApiBase().pointee.GetApi(UInt32(ORT_API_VERSION))!
    private static let env: OpaquePointer = {
        var env: OpaquePointer?
        try! check(api.pointee.CreateEnv(ORT_LOGGING_LEVEL_WARNING, "voice", &env))
        return env!
    }()

    private let session: OpaquePointer
    private let memory: OpaquePointer
    private let inputNames: [String]
    private let outputNames: [String]

    /// `threads`: ONNX Runtime's intra-op threads (Silero's own wrapper runs one); 0 leaves ONNX Runtime's default.
    public init(_ url: URL, threads: Int32 = 1) throws {
        let api = Self.api.pointee
        var options: OpaquePointer?
        try Self.check(api.CreateSessionOptions(&options))
        defer { api.ReleaseSessionOptions(options) }
        if threads > 0 { try Self.check(api.SetIntraOpNumThreads(options, threads)) }
        try Self.check(api.SetInterOpNumThreads(options, 1))
        var s: OpaquePointer?
        try Self.check(url.path.withCString { api.CreateSession(Self.env, $0, options, &s) })
        session = s!
        var m: OpaquePointer?
        try Self.check(api.CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &m))
        memory = m!
        var allocator: UnsafeMutablePointer<OrtAllocator>?
        try Self.check(api.GetAllocatorWithDefaultOptions(&allocator))
        func names(_ count: (OpaquePointer?, UnsafeMutablePointer<Int>?) -> OpaquePointer?,
                   _ name: (OpaquePointer?, Int, UnsafeMutablePointer<OrtAllocator>?,
                            UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> OpaquePointer?) throws -> [String] {
            var n = 0
            try Self.check(count(s, &n))
            return try (0..<n).map { i in
                var p: UnsafeMutablePointer<CChar>?
                try Self.check(name(s, i, allocator, &p))
                defer { _ = api.AllocatorFree(allocator, p) }
                return String(cString: p!)
            }
        }
        inputNames = try names(api.SessionGetInputCount, api.SessionGetInputName)
        outputNames = try names(api.SessionGetOutputCount, api.SessionGetOutputName)
    }

    deinit {
        Self.api.pointee.ReleaseMemoryInfo(memory)
        Self.api.pointee.ReleaseSession(session)
    }

    /// Runs the model on its inputs, in the model's input order; returns every output, flattened, in its output order.
    public func run(_ inputs: [Input]) throws -> [[Float]] {
        precondition(inputs.count == inputNames.count, "the model takes \(inputNames.count) inputs")
        let api = Self.api.pointee
        // Each input's storage stays alive, unmoved, until the run returns.
        var storage: [UnsafeMutableRawBufferPointer] = []
        var values: [OpaquePointer?] = []
        defer {
            for v in values { api.ReleaseValue(v) }
            for b in storage { b.deallocate() }
        }
        for input in inputs {
            var value: OpaquePointer?
            switch input {
            case let .float(x, shape):
                let b = UnsafeMutableRawBufferPointer.allocate(byteCount: max(x.count, 1) * 4, alignment: 16)
                x.withUnsafeBytes { b.copyMemory(from: $0) }
                storage.append(b)
                try Self.check(api.CreateTensorWithDataAsOrtValue(memory, b.baseAddress, x.count * 4, shape, shape.count,
                                                                  ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &value))
            case let .int64(x, shape):
                let b = UnsafeMutableRawBufferPointer.allocate(byteCount: max(x.count, 1) * 8, alignment: 16)
                x.withUnsafeBytes { b.copyMemory(from: $0) }
                storage.append(b)
                try Self.check(api.CreateTensorWithDataAsOrtValue(memory, b.baseAddress, x.count * 8, shape, shape.count,
                                                                  ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64, &value))
            }
            values.append(value)
        }
        var outputs = [OpaquePointer?](repeating: nil, count: outputNames.count)
        defer { for o in outputs { api.ReleaseValue(o) } }
        try withCStrings(inputNames) { inNames in
            try withCStrings(outputNames) { outNames in
                try Self.check(api.Run(session, nil, inNames, values, values.count, outNames, outNames.count, &outputs))
            }
        }
        return try outputs.map { o in
            var info: OpaquePointer?
            try Self.check(api.GetTensorTypeAndShape(o, &info))
            defer { api.ReleaseTensorTypeAndShapeInfo(info) }
            var n = 0
            try Self.check(api.GetTensorShapeElementCount(info, &n))
            var data: UnsafeMutableRawPointer?
            try Self.check(api.GetTensorMutableData(o, &data))
            return Array(UnsafeBufferPointer(start: data!.assumingMemoryBound(to: Float.self), count: n))
        }
    }

    private static func check(_ status: OpaquePointer?) throws {
        guard let status else { return }
        defer { api.pointee.ReleaseStatus(status) }
        throw ModelError("ONNX Runtime: " + String(cString: api.pointee.GetErrorMessage(status)!))
    }
}

private func withCStrings<R>(_ strings: [String], _ body: ([UnsafePointer<CChar>?]) throws -> R) rethrows -> R {
    let copies = strings.map { strdup($0) }
    defer { copies.forEach { free($0) } }
    return try body(copies.map { UnsafePointer($0) })
}
