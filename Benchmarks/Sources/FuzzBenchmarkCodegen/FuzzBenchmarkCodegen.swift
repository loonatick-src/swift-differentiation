import Foundation

public enum FuzzBenchmarkCodegenError: Error, CustomStringConvertible {
    case invalidSeedHex
    case invalidDepth(minimum: Int)
    case invalidCount(minimum: Int)

    public var description: String {
        switch self {
        case .invalidSeedHex:
            return "invalid --seed (expected 64 hex chars)"
        case .invalidDepth(let minimum):
            return "invalid --depth (must be >= \(minimum))"
        case .invalidCount(let minimum):
            return "invalid --count (must be >= \(minimum) to satisfy operator coverage requirements)"
        }
    }
}

public struct FuzzBenchmarkGeneratedSource {
    public let seedHex: String
    public let source: String

    public init(seedHex: String, source: String) {
        self.seedHex = seedHex
        self.source = source
    }
}

public enum FuzzBenchmarkCodegen {
    public static let minimumDepth: Int = 2

    public static var minimumCount: Int {
        requiredCoverageCount()
    }

    public static var projectOutputPath: String {
        GeneratedTestsPath.project
    }

    public static func generate(seedHex: String?, count: Int, size: Int, depth: Int) throws -> FuzzBenchmarkGeneratedSource {
        guard depth >= minimumDepth else {
            throw FuzzBenchmarkCodegenError.invalidDepth(minimum: minimumDepth)
        }

        let minCount = requiredCoverageCount()
        guard count >= minCount else {
            throw FuzzBenchmarkCodegenError.invalidCount(minimum: minCount)
        }

        let seed: Seed
        if let seedHex {
            guard let parsed = Seed(hex: seedHex) else {
                throw FuzzBenchmarkCodegenError.invalidSeedHex
            }
            seed = parsed
        } else {
            seed = Seed.random()
        }

        let generator = SwiftSourceGenerator(seed: seed, size: size, depth: depth)
        let source = generator.emitSource(count: count)
        return FuzzBenchmarkGeneratedSource(seedHex: seed.hex, source: source)
    }
}

private func requiredCoverageCount() -> Int {
    return 15
}

// MARK: - Seed
struct Seed {
    let bytes: [UInt8]

    var hex: String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    init?(hex: String) {
        guard hex.count == 64 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        var i = hex.startIndex
        while i < hex.endIndex {
            let next = hex.index(i, offsetBy: 2)
            guard next <= hex.endIndex else { return nil }
            let pair = String(hex[i..<next])
            guard let b = UInt8(pair, radix: 16) else { return nil }
            bytes.append(b)
            i = next
        }
        self.bytes = bytes
    }

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    static func random() -> Seed {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(32)
        for _ in 0 ..< 32 {
            bytes.append(UInt8.random(in: 0 ... 255))
        }
        return Seed(bytes: bytes)
    }
}

// MARK: - RNG
struct Xoroshiro {
    private var s0: UInt64
    private var s1: UInt64

    init(state0: UInt64, state1: UInt64) {
        self.s0 = state0
        self.s1 = state1
    }

    mutating func next() -> UInt64 {
        let result = s0 &+ s1
        let t = s1 ^ s0
        s0 = (s0 << 55) | (s0 >> (64 - 55))
        s0 ^= t ^ (t << 14)
        s1 = (t << 36) | (t >> (64 - 36))
        return result
    }

    mutating func nextDouble(in min: Double, _ max: Double) -> Double {
        let v = Double(next() >> 11) / Double(1 << 53)
        return min + (max - min) * v
    }
}

extension Xoroshiro {
    static func fromSeed(_ seed: Seed) -> Xoroshiro {
        var words: [UInt64] = []
        words.reserveCapacity(4)
        var acc: UInt64 = 0
        var shift: UInt64 = 0
        for (i, b) in seed.bytes.enumerated() {
            acc |= UInt64(b) << shift
            shift += 8
            if (i + 1) % 8 == 0 {
                words.append(acc)
                acc = 0
                shift = 0
            }
        }
        if words.count < 2 { words.append(0x9e3779b97f4a7c15) }
        return Xoroshiro(state0: words[0], state1: words[1])
    }
}

enum StdErr {
    static func write(_ message: String) {
        let data = (message + "\n").data(using: .utf8) ?? Data()
        FileHandle.standardError.write(data)
    }
}

// MARK: - Generated source
enum GeneratedTestsPath {
    static let project: String = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Benchmarks")
            .appendingPathComponent("FuzzBenchmarks")
            .appendingPathComponent("GeneratedTestsData.swift")
            .path
    }()
}

final class SwiftSourceGenerator {
    private var rng: Xoroshiro
    private let seedHex: String
    private let size: Int
    private let maxDepth: Int

    init(seed: Seed, size: Int, depth: Int) {
        self.seedHex = seed.hex
        var words: [UInt64] = []
        words.reserveCapacity(4)
        var acc: UInt64 = 0
        var shift: UInt64 = 0
        for (i, b) in seed.bytes.enumerated() {
            acc |= UInt64(b) << shift
            shift += 8
            if (i + 1) % 8 == 0 {
                words.append(acc)
                acc = 0
                shift = 0
            }
        }
        if words.count < 2 { words.append(0x9e3779b97f4a7c15) }
        self.rng = Xoroshiro(state0: words[0], state1: words[1])
        self.size = max(1, size)
        self.maxDepth = max(1, depth)
    }

    func emitSource(count: Int) -> String {
        var lines: [String] = []
        lines.append("import Differentiation")
        lines.append("import Foundation")
        lines.append("")
        lines.append("@differentiable(reverse)")
        lines.append("private func atan2d(_ y: Float, _ x: Float) -> Float {")
        lines.append("    return atan2(y, x)")
        lines.append("}")
        lines.append("")
        lines.append("@derivative(of: atan2d)")
        lines.append("private func vjpAtan2d(_ y: Float, _ x: Float) -> (value: Float, pullback: (Float) -> (Float, Float)) {")
        lines.append("    let value = atan2(y, x)")
        lines.append("    let denom = (x * x) + (y * y)")
        lines.append("    return (value, { v in")
        lines.append("        let scale = v / denom")
        lines.append("        return (scale * x, scale * -y)")
        lines.append("    })")
        lines.append("}")
        lines.append("")
        lines.append("@differentiable(reverse)")
        lines.append("private func unsafeBufferSumAD(_ values: [Float]) -> Float {")
        lines.append("    values.withUnsafeBufferPointer { buffer in")
        lines.append("        var sum: Float = 0")
        lines.append("        for i in 0 ..< buffer.count {")
        lines.append("            sum += buffer[i]")
        lines.append("        }")
        lines.append("        return sum")
        lines.append("    }")
        lines.append("}")
        lines.append("")
        lines.append("@derivative(of: unsafeBufferSumAD)")
        lines.append("private func vjpUnsafeBufferSumAD(_ values: [Float]) -> (value: Float, pullback: (Float) -> [Float].TangentVector) {")
        lines.append("    let value = unsafeBufferSumAD(values)")
        lines.append("    return (value, { v in")
        lines.append("        Array<Float>.DifferentiableView(repeating: v, count: values.count)")
        lines.append("    })")
        lines.append("}")
        lines.append("")
        lines.append("let generatedTestsIsAvailable: Bool = true")
        lines.append("let generatedTestsSeed: String? = \"\(seedHex)\"")
        lines.append("let generatedTestsDepth: Int? = \(maxDepth)")
        lines.append("let generatedTestsSize: Int? = \(size)")
        lines.append("let generatedTestsCount: Int? = \(count)")
        lines.append("")

        var testEntries: [String] = []
        testEntries.reserveCapacity(count)

        let coverageCount = requiredCoverageCount()
        let nextIndex = emitCoverageTests(startIndex: 0, lines: &lines, entries: &testEntries)
        if nextIndex != coverageCount {
            StdErr.write("warning: expected coverage count \(coverageCount), got \(nextIndex)")
        }
        if nextIndex < count {
            for index in nextIndex ..< count {
                emitRandomTest(index: index, lines: &lines, entries: &testEntries)
            }
        }

        lines.append("let generatedTests: [GeneratedTestCase] = [")
        lines.append(contentsOf: testEntries.map { "    \($0)," })
        lines.append("]")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private func emitRandomTest(index: Int, lines: inout [String], entries: inout [String]) {
        let kinds: [Int]
        if maxDepth < 2 {
            kinds = [0, 1, 3, 4]
        }
        else {
            kinds = [0, 1, 2, 3, 4, 5]
        }
        let kind = kinds[Int(rng.next() % UInt64(kinds.count))]
        switch kind {
        case 0:
            emitScalarTest(index: index, lines: &lines, entries: &entries)
        case 1:
            emitArrayTest(index: index, lines: &lines, entries: &entries)
        case 2:
            emitPairArrayTest(index: index, lines: &lines, entries: &entries)
        case 3:
            emitOptionalTest(index: index, lines: &lines, entries: &entries)
        case 4:
            emitArrayUpdateTest(index: index, lines: &lines, entries: &entries)
        default:
            emitDictUpdateTest(index: index, lines: &lines, entries: &entries)
        }
    }

    private func emitCoverageTests(startIndex: Int, lines: inout [String], entries: inout [String]) -> Int {
        var index = startIndex

        emitScalarCoverageTest(index: index, lines: &lines, entries: &entries) { varName in
            .op("+", .abs(.variable(varName)), .constant("Float(1.0)"))
        }
        index += 1

        emitScalarCoverageTest(index: index, lines: &lines, entries: &entries) { varName in
            .min(.op("-", .variable(varName), .constant("Float(1.0)")), .variable(varName))
        }
        index += 1

        emitScalarCoverageTest(index: index, lines: &lines, entries: &entries) { varName in
            .max(.op("*", .variable(varName), .constant("Float(1.5)")), .variable(varName))
        }
        index += 1

        emitScalarCoverageTest(index: index, lines: &lines, entries: &entries) { varName in
            .atan2(.op("/", .variable(varName), .constant("Float(1.3)")), .variable(varName))
        }
        index += 1

        emitScalarCoverageTest(index: index, lines: &lines, entries: &entries) { varName in
            .cond(.variable(varName), .abs(.variable(varName)), .variable(varName))
        }
        index += 1

        emitRunWithoutDerivativeCoverageTest(index: index, lines: &lines, entries: &entries)
        index += 1

        emitArrayMapReduceCoverageTest(index: index, lines: &lines, entries: &entries) { element in
            .variable(element)
        }
        index += 1

        emitArraySeqMinMaxCoverageTest(index: index, useMax: false, lines: &lines, entries: &entries) { element in
            .variable(element)
        }
        index += 1

        emitArraySeqMinMaxCoverageTest(index: index, useMax: true, lines: &lines, entries: &entries) { element in
            .variable(element)
        }
        index += 1

        emitArrayForCoverageTest(index: index, lines: &lines, entries: &entries) { element in
            .op("+", .variable(element), .constant("Float(1.0)"))
        }
        index += 1

        emitArrayUnsafeBufferCoverageTest(index: index, lines: &lines, entries: &entries) { element in
            .op("+", .variable(element), .constant("Float(1.0)"))
        }
        index += 1

        emitPairArrayMapReduceCoverageTest(index: index, lines: &lines, entries: &entries) { va, vb in
            .op("+", .variable(va), .variable(vb))
        }
        index += 1

        emitOptionalCoverageTest(index: index, lines: &lines, entries: &entries) { element in
            .abs(.variable(element))
        }
        index += 1

        emitArrayUpdateCoverageTest(index: index, lines: &lines, entries: &entries) { element in
            .max(.variable(element), .constant("Float(0.5)"))
        }
        index += 1

        emitDictUpdateCoverageTest(index: index, lines: &lines, entries: &entries) { element in
            .atan2(.variable(element), .constant("Float(0.25)"))
        }
        index += 1

        return index
    }

    private func emitScalarCoverageTest(index: Int, lines: inout [String], entries: inout [String], nodeFactory: (String) -> ScalarNode) {
        let input = emitFloatScalar(name: "x\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let node = nodeFactory(input)
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(x: Float) -> Float {")
        for line in emitted.lines {
            lines.append("    \(line)")
        }
        lines.append("    return \(emitted.result)")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"\(describe(node))\", iterations: 200, input: .scalarFloat(\(input)), forward: { sink(\(fn)(x: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitRunWithoutDerivativeCoverageTest(index: Int, lines: inout [String], entries: inout [String]) {
        let input = emitFloatScalar(name: "x\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(x: Float) -> Float {")
        lines.append("    let y = withoutDerivative(at: x)")
        lines.append("    return y + x")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"runWithoutDerivative + var + var\", iterations: 200, input: .scalarFloat(\(input)), forward: { sink(\(fn)(x: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitArrayMapReduceCoverageTest(index: Int, lines: inout [String], entries: inout [String], nodeFactory: (String) -> ScalarNode) {
        let input = emitFloatArray(name: "input\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let element = "v\(index)"
        let node = nodeFactory(element)
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(values: [Float]) -> Float {")
        lines.append("    return values.differentiableMap { \(element) in")
        for line in emitted.lines {
            lines.append("        \(line)")
        }
        lines.append("        return \(emitted.result)")
        lines.append("    }.differentiableReduce(Float.zero, +)")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"array + map + reduce + \(describe(node))\", iterations: 200, input: .singleFloat(\(input)), forward: { sink(\(fn)(values: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitArraySeqMinMaxCoverageTest(index: Int, useMax: Bool, lines: inout [String], entries: inout [String], nodeFactory: (String) -> ScalarNode) {
        let input = emitFloatArray(name: "input\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let element = "v\(index)"
        let node = nodeFactory(element)
        let emitted = emitScalarNode(node)
        let op = useMax ? "max" : "min"
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(values: [Float]) -> Float {")
        lines.append("    let mapped = values.differentiableMap { \(element) in")
        for line in emitted.lines {
            lines.append("        \(line)")
        }
        lines.append("        return \(emitted.result)")
        lines.append("    }")
        lines.append("    return mapped.\(op)()!")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"array + map + seq\(useMax ? "Max" : "Min") + \(describe(node))\", iterations: 200, input: .singleFloat(\(input)), forward: { sink(\(fn)(values: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitArrayForCoverageTest(index: Int, lines: inout [String], entries: inout [String], nodeFactory: (String) -> ScalarNode) {
        let input = emitFloatArray(name: "input\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let element = "v\(index)"
        let node = nodeFactory(element)
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(values: [Float]) -> Float {")
        lines.append("    var sum: Float = 0")
        lines.append("    for i in 0 ..< withoutDerivative(at: values.count) {")
        lines.append("        let \(element) = values[i]")
        for line in emitted.lines {
            lines.append("        \(line)")
        }
        lines.append("        sum += \(emitted.result)")
        lines.append("    }")
        lines.append("    return sum")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"array + for + \(describe(node))\", iterations: 200, input: .singleFloat(\(input)), forward: { sink(\(fn)(values: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitArrayUnsafeBufferCoverageTest(index: Int, lines: inout [String], entries: inout [String], nodeFactory: (String) -> ScalarNode) {
        let input = emitFloatArray(name: "input\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let element = "s\(index)"
        let node = nodeFactory(element)
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(values: [Float]) -> Float {")
        lines.append("    let \(element) = unsafeBufferSumAD(values)")
        for line in emitted.lines {
            lines.append("    \(line)")
        }
        lines.append("    return \(emitted.result)")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"array + unsafeBufferSum + \(describe(node))\", iterations: 200, input: .singleFloat(\(input)), forward: { sink(\(fn)(values: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitPairArrayMapReduceCoverageTest(index: Int, lines: inout [String], entries: inout [String], nodeFactory: (String, String) -> ScalarNode) {
        let a = emitFloatArray(name: "input\(index)A", lines: &lines)
        let b = emitFloatArray(name: "input\(index)B", lines: &lines)
        let fn = "testFunc\(index)"
        let va = "a\(index)"
        let vb = "b\(index)"
        let node = nodeFactory(va, vb)
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(a: [Float], b: [Float]) -> Float {")
        lines.append("    return differentiableZip(a, b).differentiableMap { \(va), \(vb) in")
        for line in emitted.lines {
            lines.append("        \(line)")
        }
        lines.append("        return \(emitted.result)")
        lines.append("    }.differentiableReduce(Float.zero, +)")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"zip + map + \(describe(node))\", iterations: 200, input: .pairFloat(\(a), \(b)), forward: { sink(\(fn)(a: \(a), b: \(b))) }, reverse: { sink(pullback(at: \(a), \(b), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitOptionalCoverageTest(index: Int, lines: inout [String], entries: inout [String], nodeFactory: (String) -> ScalarNode) {
        let input = emitFloatScalar(name: "x\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let element = "v\(index)"
        let node = nodeFactory(element)
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(x: Float) -> Float {")
        lines.append("    let opt: Float? = x")
        lines.append("    return opt.differentiableMap { \(element) in")
        for line in emitted.lines {
            lines.append("        \(line)")
        }
        lines.append("        return \(emitted.result)")
        lines.append("    }!")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"optional + map + \(describe(node))\", iterations: 200, input: .scalarFloat(\(input)), forward: { sink(\(fn)(x: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitArrayUpdateCoverageTest(index: Int, lines: inout [String], entries: inout [String], nodeFactory: (String) -> ScalarNode) {
        let input = emitFloatArray(name: "input\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let current = "c\(index)"
        let node = nodeFactory(current)
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(values: [Float]) -> Float {")
        lines.append("    var out = values")
        lines.append("    let idx = withoutDerivative(at: values.count / 2)")
        lines.append("    let \(current) = out[idx]")
        for line in emitted.lines {
            lines.append("    \(line)")
        }
        lines.append("    out.update(at: idx, with: \(emitted.result))")
        lines.append("    return out.differentiableReduce(Float.zero, +)")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"array + update + \(describe(node))\", iterations: 200, input: .singleFloat(\(input)), forward: { sink(\(fn)(values: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitDictUpdateCoverageTest(index: Int, lines: inout [String], entries: inout [String], nodeFactory: (String) -> ScalarNode) {
        let input = emitFloatDictionary(name: "dict\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let current = "d\(index)"
        let node = nodeFactory(current)
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(dict: [Int: Float]) -> Float {")
        lines.append("    var out = dict")
        lines.append("    let key = withoutDerivative(at: 0)")
        lines.append("    let \(current) = out[key]!")
        for line in emitted.lines {
            lines.append("    \(line)")
        }
        lines.append("    out.update(at: key, with: \(emitted.result))")
        lines.append("    return out[key]!")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"dict + update + \(describe(node))\", iterations: 200, input: .dictIntFloat(\(input)), forward: { sink(\(fn)(dict: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitScalarTest(index: Int, lines: inout [String], entries: inout [String]) {
        let input = emitFloatScalar(name: "x\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let node = ensureVariable(randomScalarNode(vars: [input], ops: randomOpsTarget()), vars: [input])
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(x: Float) -> Float {")
        for line in emitted.lines {
            lines.append("    \(line)")
        }
        lines.append("    return \(emitted.result)")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"\(describe(node))\", iterations: 200, input: .scalarFloat(\(input)), forward: { sink(\(fn)(x: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitArrayTest(index: Int, lines: inout [String], entries: inout [String]) {
        let input = emitFloatArray(name: "input\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let element = "v\(index)"
        let expr = randomArrayExprSingle(valuesName: "values", elementName: element, maxOps: randomOpsTarget())
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(values: [Float]) -> Float {")
        for line in expr.bodyLines {
            lines.append("    \(line)")
        }
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"array + \(expr.snippet)\", iterations: 200, input: .singleFloat(\(input)), forward: { sink(\(fn)(values: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitPairArrayTest(index: Int, lines: inout [String], entries: inout [String]) {
        let a = emitFloatArray(name: "input\(index)A", lines: &lines)
        let b = emitFloatArray(name: "input\(index)B", lines: &lines)
        let fn = "testFunc\(index)"
        let va = "a\(index)"
        let vb = "b\(index)"
        let expr = randomArrayExprPair(aName: "a", bName: "b", va: va, vb: vb, maxOps: randomOpsTarget(minimum: 2))
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(a: [Float], b: [Float]) -> Float {")
        for line in expr.bodyLines {
            lines.append("    \(line)")
        }
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"zip + map + \(expr.snippet)\", iterations: 200, input: .pairFloat(\(a), \(b)), forward: { sink(\(fn)(a: \(a), b: \(b))) }, reverse: { sink(pullback(at: \(a), \(b), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitOptionalTest(index: Int, lines: inout [String], entries: inout [String]) {
        let input = emitFloatScalar(name: "x\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let node = ensureVariable(randomScalarNode(vars: ["v\(index)"], ops: randomOpsTarget()), vars: ["v\(index)"])
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(x: Float) -> Float {")
        lines.append("    let opt: Float? = x")
        lines.append("    return opt.differentiableMap { v\(index) in")
        for line in emitted.lines {
            lines.append("        \(line)")
        }
        lines.append("        return \(emitted.result)")
        lines.append("    }!")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"optional + map + \(describe(node))\", iterations: 200, input: .scalarFloat(\(input)), forward: { sink(\(fn)(x: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitArrayUpdateTest(index: Int, lines: inout [String], entries: inout [String]) {
        let input = emitFloatArray(name: "input\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let current = "c\(index)"
        let node = ensureVariable(randomScalarNode(vars: [current], ops: randomOpsTarget()), vars: [current])
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(values: [Float]) -> Float {")
        lines.append("    var out = values")
        lines.append("    let idx = withoutDerivative(at: values.count / 2)")
        lines.append("    let \(current) = out[idx]")
        for line in emitted.lines {
            lines.append("    \(line)")
        }
        lines.append("    out.update(at: idx, with: \(emitted.result))")
        lines.append("    return out.differentiableReduce(Float.zero, +)")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"array + update + \(describe(node))\", iterations: 200, input: .singleFloat(\(input)), forward: { sink(\(fn)(values: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private func emitDictUpdateTest(index: Int, lines: inout [String], entries: inout [String]) {
        let input = emitFloatDictionary(name: "dict\(index)", lines: &lines)
        let fn = "testFunc\(index)"
        let current = "d\(index)"
        let node = ensureVariable(randomScalarNode(vars: [current], ops: randomOpsTarget()), vars: [current])
        let emitted = emitScalarNode(node)
        lines.append("@differentiable(reverse)")
        lines.append("private func \(fn)(dict: [Int: Float]) -> Float {")
        lines.append("    var out = dict")
        lines.append("    let key = withoutDerivative(at: 0)")
        lines.append("    let \(current) = out[key]!")
        for line in emitted.lines {
            lines.append("    \(line)")
        }
        lines.append("    out.update(at: key, with: \(emitted.result))")
        lines.append("    return out[key]!")
        lines.append("}")
        entries.append("GeneratedTestCase(index: \(index), snippet: \"dict + update + \(describe(node))\", iterations: 200, input: .dictIntFloat(\(input)), forward: { sink(\(fn)(dict: \(input))) }, reverse: { sink(pullback(at: \(input), of: \(fn))(1)) })")
        lines.append("")
    }

    private indirect enum ScalarNode {
        case variable(String)
        case constant(String)
        case abs(ScalarNode)
        case min(ScalarNode, ScalarNode)
        case max(ScalarNode, ScalarNode)
        case op(String, ScalarNode, ScalarNode)
        case atan2(ScalarNode, ScalarNode)
        case cond(ScalarNode, ScalarNode, ScalarNode)
    }

    private struct EmittedScalar {
        let lines: [String]
        let result: String
    }

    private func randomScalarNode(vars: [String], ops: Int) -> ScalarNode {
        if ops <= 0 {
            let pickVar = Int(rng.next() % 2) == 0 && !vars.isEmpty
            if pickVar {
                let expr = vars[Int(rng.next() % UInt64(vars.count))]
                return .variable(expr)
            }
            let value = String(format: "%.4f", rng.nextDouble(in: -2.0, 2.0))
            return .constant("Float(\(value))")
        }
        let choice = Int(rng.next() % 6)
        let remaining = ops - 1
        switch choice {
        case 0:
            let split = splitOps(remaining, parts: 2)
            let a = randomScalarNode(vars: vars, ops: split[0])
            let b = randomScalarNode(vars: vars, ops: split[1])
            let op = ["+", "-", "*", "/"][Int(rng.next() % 4)]
            return .op(op, a, b)
        case 1:
            let a = randomScalarNode(vars: vars, ops: remaining)
            return .abs(a)
        case 2:
            let split = splitOps(remaining, parts: 2)
            let a = randomScalarNode(vars: vars, ops: split[0])
            let b = randomScalarNode(vars: vars, ops: split[1])
            return .min(a, b)
        case 3:
            let split = splitOps(remaining, parts: 2)
            let a = randomScalarNode(vars: vars, ops: split[0])
            let b = randomScalarNode(vars: vars, ops: split[1])
            return .max(a, b)
        case 4:
            let split = splitOps(remaining, parts: 2)
            let y = randomScalarNode(vars: vars, ops: split[0])
            let x = randomScalarNode(vars: vars, ops: split[1])
            return .atan2(y, x)
        default:
            let split = splitOps(remaining, parts: 3)
            let cond = randomScalarNode(vars: vars, ops: split[0])
            let t = randomScalarNode(vars: vars, ops: split[1])
            let f = randomScalarNode(vars: vars, ops: split[2])
            return .cond(cond, t, f)
        }
    }

    private func describe(_ node: ScalarNode) -> String {
        switch node {
        case .variable:
            return "var"
        case .constant:
            return "const"
        case .abs(let n):
            return "abs + \(describe(n))"
        case .min(let a, let b):
            return "min + \(describe(a)) + \(describe(b))"
        case .max(let a, let b):
            return "max + \(describe(a)) + \(describe(b))"
        case .op(let op, let a, let b):
            return "\(describe(a)) \(op) \(describe(b))"
        case .atan2(let y, let x):
            return "atan2 + \(describe(y)) + \(describe(x))"
        case .cond(let c, let t, let f):
            return "if + \(describe(c)) + \(describe(t)) + \(describe(f))"
        }
    }

    private func containsVariable(_ node: ScalarNode) -> Bool {
        switch node {
        case .variable:
            return true
        case .constant:
            return false
        case .abs(let n):
            return containsVariable(n)
        case .min(let a, let b), .max(let a, let b), .op(_, let a, let b), .atan2(let a, let b):
            return containsVariable(a) || containsVariable(b)
        case .cond(let c, let t, let f):
            return containsVariable(c) || containsVariable(t) || containsVariable(f)
        }
    }

    private func ensureVariable(_ node: ScalarNode, vars: [String]) -> ScalarNode {
        guard !vars.isEmpty else { return node }
        guard !containsVariable(node) else { return node }
        return replaceConstant(node, with: vars[0]) ?? .variable(vars[0])
    }

    private func replaceConstant(_ node: ScalarNode, with variable: String) -> ScalarNode? {
        switch node {
        case .variable:
            return nil
        case .constant:
            return .variable(variable)
        case .abs(let n):
            guard let replaced = replaceConstant(n, with: variable) else { return nil }
            return .abs(replaced)
        case .min(let a, let b):
            if let replaced = replaceConstant(a, with: variable) { return .min(replaced, b) }
            if let replaced = replaceConstant(b, with: variable) { return .min(a, replaced) }
            return nil
        case .max(let a, let b):
            if let replaced = replaceConstant(a, with: variable) { return .max(replaced, b) }
            if let replaced = replaceConstant(b, with: variable) { return .max(a, replaced) }
            return nil
        case .op(let op, let a, let b):
            if let replaced = replaceConstant(a, with: variable) { return .op(op, replaced, b) }
            if let replaced = replaceConstant(b, with: variable) { return .op(op, a, replaced) }
            return nil
        case .atan2(let y, let x):
            if let replaced = replaceConstant(y, with: variable) { return .atan2(replaced, x) }
            if let replaced = replaceConstant(x, with: variable) { return .atan2(y, replaced) }
            return nil
        case .cond(let c, let t, let f):
            if let replaced = replaceConstant(c, with: variable) { return .cond(replaced, t, f) }
            if let replaced = replaceConstant(t, with: variable) { return .cond(c, replaced, f) }
            if let replaced = replaceConstant(f, with: variable) { return .cond(c, t, replaced) }
            return nil
        }
    }

    private func emitScalarNode(_ node: ScalarNode, tempIndex: inout Int) -> EmittedScalar {
        switch node {
        case .variable(let v):
            return EmittedScalar(lines: [], result: v)
        case .constant(let c):
            return EmittedScalar(lines: [], result: c)
        case .abs(let n):
            let emitted = emitScalarNode(n, tempIndex: &tempIndex)
            let name = "t\(tempIndex)"
            tempIndex += 1
            return EmittedScalar(lines: emitted.lines + ["let \(name) = abs(\(emitted.result))"], result: name)
        case .min(let a, let b):
            let ea = emitScalarNode(a, tempIndex: &tempIndex)
            let eb = emitScalarNode(b, tempIndex: &tempIndex)
            let name = "t\(tempIndex)"
            tempIndex += 1
            return EmittedScalar(lines: ea.lines + eb.lines + ["let \(name) = min(\(ea.result), \(eb.result))"], result: name)
        case .max(let a, let b):
            let ea = emitScalarNode(a, tempIndex: &tempIndex)
            let eb = emitScalarNode(b, tempIndex: &tempIndex)
            let name = "t\(tempIndex)"
            tempIndex += 1
            return EmittedScalar(lines: ea.lines + eb.lines + ["let \(name) = max(\(ea.result), \(eb.result))"], result: name)
        case .op(let op, let a, let b):
            let ea = emitScalarNode(a, tempIndex: &tempIndex)
            let eb = emitScalarNode(b, tempIndex: &tempIndex)
            let name = "t\(tempIndex)"
            tempIndex += 1
            return EmittedScalar(lines: ea.lines + eb.lines + ["let \(name) = (\(ea.result) \(op) \(eb.result))"], result: name)
        case .atan2(let y, let x):
            let ey = emitScalarNode(y, tempIndex: &tempIndex)
            let ex = emitScalarNode(x, tempIndex: &tempIndex)
            let name = "t\(tempIndex)"
            tempIndex += 1
            return EmittedScalar(lines: ey.lines + ex.lines + ["let \(name) = atan2d(\(ey.result), \(ex.result))"], result: name)
        case .cond(let c, let t, let f):
            let ec = emitScalarNode(c, tempIndex: &tempIndex)
            let et = emitScalarNode(t, tempIndex: &tempIndex)
            let ef = emitScalarNode(f, tempIndex: &tempIndex)
            let name = "t\(tempIndex)"
            tempIndex += 1
            let line = "let \(name) = (\(ec.result) > 0 ? \(et.result) : \(ef.result))"
            return EmittedScalar(lines: ec.lines + et.lines + ef.lines + [line], result: name)
        }
    }

    private func emitScalarNode(_ node: ScalarNode) -> EmittedScalar {
        var index = 0
        return emitScalarNode(node, tempIndex: &index)
    }

    private struct ArrayExpr {
        let snippet: String
        let bodyLines: [String]
    }

    private func indent(_ lines: [String], spaces: Int) -> [String] {
        let prefix = String(repeating: " ", count: spaces)
        return lines.map { "\(prefix)\($0)" }
    }

    private func randomArrayExprSingle(valuesName: String, elementName: String, maxOps: Int) -> ArrayExpr {
        let totalOps = max(1, maxOps)
        let choice: Int
        let useMapReduce: Bool
        let useSeqMinMax: Bool
        let useUnsafeBuffer: Bool
        if totalOps <= 1 {
            choice = Int(rng.next() % 2)
            useMapReduce = false
            useSeqMinMax = false
            useUnsafeBuffer = choice == 1
        } else {
            choice = Int(rng.next() % 4)
            useMapReduce = choice == 0
            useSeqMinMax = choice == 1
            useUnsafeBuffer = choice == 2
        }
        let arrayOps = useMapReduce ? 2 : (useSeqMinMax ? 2 : 1)
        let remaining = max(0, totalOps - arrayOps)
        let scalarOps = remaining == 0 ? 0 : Int(rng.next() % UInt64(remaining + 1))
        if useMapReduce {
            let scalarNode = ensureVariable(randomScalarNode(vars: [elementName], ops: scalarOps), vars: [elementName])
            let emitted = emitScalarNode(scalarNode)
            return ArrayExpr(
                snippet: "map + reduce + \(describe(scalarNode))",
                bodyLines: ["return \(valuesName).differentiableMap { \(elementName) in"]
                    + indent(emitted.lines, spaces: 4)
                    + ["    return \(emitted.result)", "}.differentiableReduce(Float.zero, +)"]
            )
        }
        if useSeqMinMax {
            let useMax = Int(rng.next() % 2) == 0
            let op = useMax ? "max" : "min"
            let scalarNode = ensureVariable(randomScalarNode(vars: [elementName], ops: scalarOps), vars: [elementName])
            let emitted = emitScalarNode(scalarNode)
            return ArrayExpr(
                snippet: "map + seq\(useMax ? "Max" : "Min") + \(describe(scalarNode))",
                bodyLines: ["return \(valuesName).differentiableMap { \(elementName) in"]
                    + indent(emitted.lines, spaces: 4)
                    + ["    return \(emitted.result)", "}.\(op)()!"]
            )
        }
        if useUnsafeBuffer {
            let sumName = "s\(elementName)"
            let sumNode = ensureVariable(randomScalarNode(vars: [sumName], ops: scalarOps), vars: [sumName])
            let sumEmitted = emitScalarNode(sumNode)
            return ArrayExpr(
                snippet: "unsafeBufferSum + \(describe(sumNode))",
                bodyLines: ["let \(sumName) = unsafeBufferSumAD(\(valuesName))"]
                    + indent(sumEmitted.lines, spaces: 0)
                    + ["return \(sumEmitted.result)"]
            )
        }
        let scalarNode = ensureVariable(randomScalarNode(vars: [elementName], ops: scalarOps), vars: [elementName])
        let emitted = emitScalarNode(scalarNode)
        return ArrayExpr(
            snippet: "for + \(describe(scalarNode))",
            bodyLines: ["var sum: Float = 0",
                        "for i in 0 ..< withoutDerivative(at: \(valuesName).count) {",
                        "    let \(elementName) = \(valuesName)[i]"]
                + indent(emitted.lines, spaces: 4)
                + ["    sum += \(emitted.result)", "}", "return sum"]
        )
    }

    private func randomArrayExprPair(aName: String, bName: String, va: String, vb: String, maxOps: Int) -> ArrayExpr {
        let totalOps = maxOps
        let useMapReduce: Bool
        if totalOps <= 2 {
            useMapReduce = false
        }
        else {
            useMapReduce = Int(rng.next() % 2) == 0
        }
        let arrayOps = useMapReduce ? 3 : 2
        let remaining = max(0, totalOps - arrayOps)
        let scalarOps = remaining == 0 ? 0 : Int(rng.next() % UInt64(remaining + 1))
        let scalarNode = ensureVariable(randomScalarNode(vars: [va, vb], ops: scalarOps), vars: [va, vb])
        let emitted = emitScalarNode(scalarNode)
        if useMapReduce {
            return ArrayExpr(
                snippet: "zip + map + \(describe(scalarNode))",
                bodyLines: ["return differentiableZip(\(aName), \(bName)).differentiableMap { \(va), \(vb) in"]
                    + indent(emitted.lines, spaces: 4)
                    + ["    return \(emitted.result)", "}.differentiableReduce(Float.zero, +)"]
            )
        }
        return ArrayExpr(
            snippet: "zip + for + \(describe(scalarNode))",
            bodyLines: ["let n = withoutDerivative(at: min(\(aName).count, \(bName).count))",
                        "var sum: Float = 0",
                        "for i in 0 ..< n {",
                        "    let \(va) = \(aName)[i]",
                        "    let \(vb) = \(bName)[i]"]
                + indent(emitted.lines, spaces: 4)
                + ["    sum += \(emitted.result)", "}", "return sum"]
        )
    }

    private func emitFloatArray(name: String, lines: inout [String]) -> String {
        let count = size
        var values: [String] = []
        values.reserveCapacity(count)
        for _ in 0 ..< count {
            let v = Float(rng.nextDouble(in: -10.0, 10.0))
            values.append(String(format: "%.6f", v))
        }
        lines.append("private let \(name): [Float] = [\(values.joined(separator: ", "))]")
        return name
    }

    private func emitFloatDictionary(name: String, lines: inout [String]) -> String {
        let count = size
        var entries: [String] = []
        entries.reserveCapacity(count)
        for i in 0 ..< count {
            let v = Float(rng.nextDouble(in: -10.0, 10.0))
            entries.append("\(i): \(String(format: "%.6f", v))")
        }
        lines.append("private let \(name): [Int: Float] = [\(entries.joined(separator: ", "))]")
        return name
    }

    private func emitDoubleArray(name: String, lines: inout [String]) -> String {
        let count = size
        var values: [String] = []
        values.reserveCapacity(count)
        for _ in 0 ..< count {
            let v = rng.nextDouble(in: -10.0, 10.0)
            values.append(String(format: "%.6f", v))
        }
        lines.append("private let \(name): [Double] = [\(values.joined(separator: ", "))]")
        return name
    }

    private func emitFloatScalar(name: String, lines: inout [String]) -> String {
        let value = Float(rng.nextDouble(in: -10.0, 10.0))
        lines.append("private let \(name): Float = \(String(format: "%.6f", value))")
        return name
    }


    private func randomOpsTarget() -> Int {
        return randomOpsTarget(minimum: 1)
    }

    private func randomOpsTarget(minimum: Int) -> Int {
        let minOps = max(1, minimum)
        if maxDepth <= minOps { return maxDepth }
        return minOps + Int(rng.next() % UInt64(maxDepth - minOps + 1))
    }

    private func splitOps(_ total: Int, parts: Int) -> [Int] {
        guard parts > 1 else { return [max(0, total)] }
        if total == 0 { return Array(repeating: 0, count: parts) }
        var cuts: [Int] = []
        cuts.reserveCapacity(parts - 1)
        for _ in 0 ..< (parts - 1) {
            cuts.append(Int(rng.next() % UInt64(total + 1)))
        }
        cuts.sort()
        var result: [Int] = []
        result.reserveCapacity(parts)
        var last = 0
        for cut in cuts {
            result.append(cut - last)
            last = cut
        }
        result.append(total - last)
        return result
    }
}
