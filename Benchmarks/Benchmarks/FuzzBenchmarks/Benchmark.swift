import Benchmark
import BenchmarkSupport

private enum PassMode: String {
    case regular
    case forward
    case reverse
    case forwardReverse = "forward-reverse"
}

private func scalingFactor(for test: GeneratedTestCase) -> BenchmarkScalingFactor {
    switch test.input {
    case .scalarFloat:
        return .kilo
    case .singleFloat, .pairFloat, .singleDouble, .dictIntFloat:
        return .one
    }
}

private func runLoop(_ benchmark: Benchmark, scalingFactor: BenchmarkScalingFactor, body: () -> Void) {
    if scalingFactor == .kilo {
        var token: UInt64 = 0
        clobber(&token)
        benchmark.startMeasurement()
        for _ in benchmark.scaledIterations {
            body()
            token &+= 1
        }
        benchmark.stopMeasurement()
        blackHole(token)
        return
    }

    body()
}

private func register(_ test: GeneratedTestCase, mode: PassMode) {
    let scalingFactor = scalingFactor(for: test)
    let tags = ["snippet": test.snippet]

    Benchmark(
        "test\(test.index)/\(mode.rawValue)",
        configuration: .init(tags: tags, scalingFactor: scalingFactor)
    ) { benchmark in
        runLoop(benchmark, scalingFactor: scalingFactor) {
            switch mode {
            case .regular:
                test.forward()
            case .forward:
                test.forward()
            case .reverse:
                test.reverse()
            case .forwardReverse:
                test.forward()
                test.reverse()
            }
        }
    }
}

func benchmarks() {
    let seed = Seed(hex: generatedTestsSeed ?? "") ?? Seed.random()
    let size = generatedTestsSize ?? 4096
    let tests = baselineTests(seed: seed, size: size) + generatedTests

    for test in tests {
        register(test, mode: .regular)
        register(test, mode: .forward)
        register(test, mode: .reverse)
        register(test, mode: .forwardReverse)
    }
}
