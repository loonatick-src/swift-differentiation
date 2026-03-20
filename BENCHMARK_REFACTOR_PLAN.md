# Replace FuzzBenchmarks Timing Loop with package-benchmark

## Context
`FuzzBenchmarks` currently uses a hand-rolled `Timing.measure`, custom progress output, custom
`Blackhole`, and CSV emission. We are replacing this with `package-benchmark` while matching
`Benchmarks/BENCHMARK_SPEC.md`.

The spec requires benchmark loops that prevent LICM/ILP artifacts via loop-carried dependencies,
`clobber`, and pass-specific benchmark shapes.

Key constraint: `BenchmarkPlugin` provides `main`, so `Sources/FuzzBenchmarks/main.swift` must be
removed. `--emit` code generation moves to a separate executable target.

---

## Required Spec Alignment

1. Benchmark four modes for each test function: regular `f`, forward-only
`valueWithPullback`, reverse-only pullback application, and forward+reverse combined.
2. Use `benchmark.scaledIterations` only for short-running work and preserve loop-carried
dependencies (`x` mutated each iteration).
3. Use `.kilo` scaling for amortized loops and `.one` for large one-shot workloads.
4. Call `clobber(&x)` (and `clobber(&seed)` where relevant) before measurement in amortized loops.
5. Implement `clobber` in a separate module/target, per spec.

---

## Files to Change

| File | Action |
|---|---|
| `Benchmarks/Package.swift` | Add `package-benchmark`; add `BenchmarkSupport` target (for `clobber`); update `FuzzBenchmarks` deps/plugins; add `FuzzBenchmarkEmit` target |
| `Sources/FuzzBenchmarks/main.swift` | **Delete** |
| `Sources/BenchmarkSupport/Clobber.swift` | **Create** — out-of-module `clobber` implementation + typed wrapper |
| `Sources/FuzzBenchmarks/Benchmarks.swift` | **Create** — `func benchmarks()` registering all pass benchmarks with spec-compliant loop shapes |
| `Sources/FuzzBenchmarks/GeneratedTests.swift` | Refactor `GeneratedTestCase` model to remove fixed `iterations` and describe benchmark loop/update strategy |
| `Sources/FuzzBenchmarks/CodegenBench.swift` | Keep only shared benchmark helpers and baseline definitions; remove CLI/timing/CSV/progress/runtime generation |
| `Sources/FuzzBenchmarkEmit/main.swift` | **Create** — CLI entry point for `--emit` flow |
| `Sources/FuzzBenchmarkEmit/Codegen.swift` | **Create** — code generation and emit-only utilities moved out of benchmark target |
| `Sources/FuzzBenchmarks/GeneratedTestsData.swift` | Regenerate to emit the new `GeneratedTestCase` shape (no fixed `iterations`) |

---

## Step 1 — Package.swift and Target Layout

Add package dependency and target wiring:

```swift
dependencies: [
    .package(path: ".."),
    .package(url: "https://github.com/apple/swift-collections-benchmark", from: "0.0.4"),
    .package(url: "https://github.com/ordo-one/package-benchmark", from: "1.0.0"),
],
targets: [
    .target(name: "BenchmarkSupport"),

    .executableTarget(
        name: "FuzzBenchmarks",
        dependencies: [
            .product(name: "Differentiation", package: "swift-differentiation"),
            .product(name: "Benchmark", package: "package-benchmark"),
            "BenchmarkSupport",
        ],
        plugins: [
            .plugin(name: "BenchmarkPlugin", package: "package-benchmark"),
        ]
    ),

    .executableTarget(
        name: "FuzzBenchmarkEmit",
        dependencies: [
            .product(name: "Differentiation", package: "swift-differentiation"),
        ]
    ),
]
```

---

## Step 2 — Add Spec-Compliant Clobber Module

Create `Sources/BenchmarkSupport/Clobber.swift`:

```swift
@_optimize(none)
public func clobber(_ ptr: UnsafeMutableRawPointer) {}

@inline(__always)
public func clobber<T>(_ x: inout T) {
    withUnsafeMutablePointer(to: &x) { p in
        clobber(UnsafeMutableRawPointer(p))
    }
}
```

This satisfies the spec requirement that `clobber` live outside the benchmark module.

---

## Step 3 — Refactor Generated Test Model

Current model (`iterations`, `forward`, `reverse`) is insufficient for spec loop requirements.

Refactor `GeneratedTestCase` and emitted data to capture:
1. benchmark scaling class (`.short` -> `.kilo` with amortization, `.large` -> `.one`).
2. regular-pass loop strategy:
`fpi` for `R == T`, `perturb` for `R != T`, or `oneShot`.
3. forward-pass workload (`valueWithPullback` invocation).
4. reverse-pass workload (setup once, then pullback application in measurement).
5. forward+reverse combined workload (gradient-descent style update loop).

The emitted generated file must produce case-specific closures/state builders compatible with these
five benchmark modes, not just two prebuilt closures.

---

## Step 4 — Implement `Sources/FuzzBenchmarks/Benchmarks.swift`

`package-benchmark` discovers module-level `func benchmarks()`.

For each `GeneratedTestCase`, register four benchmarks:
1. `regular`
2. `forward`
3. `reverse`
4. `forward+reverse`

Use names like:
`test\(test.index)/regular`, `.../forward`, `.../reverse`, `.../forward-reverse`.

Loop shape requirements:
1. short workloads (`.kilo`): use `benchmark.scaledIterations`.
2. large workloads (`.one`): one-shot benchmark body.
3. amortized regular loops: `var x = x0`, `clobber(&x)`, loop-carried update via FPI or perturbation.
4. amortized forward+reverse loops: gradient-descent style loop using pullback seed and `move(by:)`.
5. reverse-only benchmark: compute pullback in `setup`, benchmark only pullback application.

Use `benchmark.startMeasurement()` and `benchmark.stopMeasurement()` around amortized loops.
Use `blackHole(...)` for consumed outputs.

---

## Step 5 — Trim `CodegenBench.swift` in Benchmark Target

Remove from `FuzzBenchmarks` target:
1. `CodegenBench.run` CLI entrypoint logic.
2. `Timing`, `Progress`, `ResultRow`, `CSVRenderer`.
3. runtime test regeneration and CSV-path handling.
4. `Blackhole` implementation (replace with `blackHole()` from `Benchmark`).

Keep in `FuzzBenchmarks` target:
1. baseline differentiable functions.
2. baseline test construction helpers.
3. math derivative helpers (`atan2d`, `unsafeBufferSumAD` and vjps).
4. `Seed` and `Xoroshiro` only if needed for runtime baseline input generation.

---

## Step 6 — New `FuzzBenchmarkEmit` Target

Move emit-only responsibilities out of benchmark target:
1. CLI parsing for `--emit`, `--seed`, `--count`, `--size`, `--depth`, `--config`, `--verbose`.
2. source generation types (`SwiftSourceGenerator`, `GeneratedTestsPath`, `DateStamp`, `StdErr`).
3. generation output shape aligned with Step 3 model.

`--out` CSV flow is removed; benchmark execution is through `swift package benchmark`.

---

## Usage After Refactor

```bash
# Run fuzz benchmarks (in Benchmarks/)
swift package benchmark

# Compare against baseline
swift package benchmark --compare

# Emit new GeneratedTestsData.swift
swift run -c release FuzzBenchmarkEmit --emit --seed <64-hex-chars> --count 1000

# Rebuild after emit
swift build -c release --target FuzzBenchmarks
```

---

## Verification

1. `swift package benchmark` succeeds and prints package-benchmark results.
2. Each generated test contributes four benchmark names (`regular`, `forward`, `reverse`, `forward-reverse`).
3. No amortized benchmark body uses immutable captured input directly; each has loop-carried state.
4. Amortized benchmark bodies call `clobber(&x)` (and seed clobber where relevant).
5. Reverse-only benchmark measures pullback application separately from pullback construction.
6. `swift run -c release FuzzBenchmarkEmit --emit --seed <hex>` regenerates `GeneratedTestsData.swift`.
7. `swift build --target FuzzBenchmarks` passes after emit.
8. `swift test` still passes.
9. `swift run Benchmarks run` (CollectionsBenchmark target) still works.
