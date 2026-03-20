# Benchmark Spec
- Given a Swift function `f: @differentiable(reverse) (T) -> R`, we would like to benchmark
its regular execution and differentiable executions (i.e. forward, reverse, and forward+reverse) using
package-benchmark.

## Benchmarking Scalar Functions
- `f` can have arity up to 3, i.e. possible signatures include `@differentiable(reverse) (T, T) -> R` and `@differentiable(reverse) (T, T, T) -> R`.
- There can be any number of non-differentiable formal parameters in the function signature as well, e.g. `Int` parameters.
- If `f` has a very short execution time, then an amortizing loop using `Benchmark.scaledIterations` needs to be used. Care needs to be taken so that the optimizer is unable to perform loop-invariant code motion (LICM).
- One way to do this is using fixed point iteration (FPI) when `R == T` with an optional perturbation in case execution time is influenced by convergence of FPI.


```swift
Benchmark(
    "<name>",
    configuration: .init(scalingFactor: .kilo, ...),
    setup: { benchmark in
        let x0 = createInitialValue()  // placeholder function for demonstration purpose, insert your own code here
        return x0
    }
) { benchmark, x0 in
    var x = x0
    // The compiler is not allowed to treat `x`
    // as a constant expression after this.
    clobber(&x)  
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
        x = f(x)
        perturb(&x)  // optional super cheap function (max 2 FLOPs)
    }
    benchmark.stopMeasurement()
    blackHole(x) // use x, otherwise unused variable warnings => dead-code elimination
}
```

- If `R` != `T`, then a more general updating/perturbation function is required that uses both the result of `f(x)` and `x` to mutate `x`, otherwise there will be no loop-carried dependencies and there will be no data hazards, thereby not measuring the latency of `f` (due to instruction level parallelism (ILP) in the hardware).
```swift
Benchmark(
    "<name>",
    configuration: .init(scalingFactor: .kilo, ...),
    setup: { benchmark in
        let x0 = createInitialValue()
    }
) { benchmark, x0 in
    // x must be declared as `var`. The compiler is not allowed to treat `x`
    // as a constant expression after this.
    var x = x0
    clobber(&x)  
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
        let y = f(x)
        x = perturb(x, y) // perturb(x, y, z, ...) when `f` has higher arity.
    }
    benchmark.stopMeasurement()
    blackHole(x) // use x, otherwise unused variable warnings => dead-code elimination
}
```
- Depending on `f`, the perturbation function might have to perturb `x` by large amounts. E.g. if the perturbation is small when `f = log`, then the fixed point iteration will result in a domain error (x < 0 after a few iterations) 

- If `f` is a large function (e.g. has a loop with a large number of iterations), then the amortizing loop is not required and the benchmark definition is simple.
```swift
Benchmark("<name>",
    configuration: .init(scalingFactor: .one, ...),
    setup: { benchmark in
        let xs: [Float] = createInitialArray()
        return xs
    }
) { benchmark, x0 in
    blackHole(f(xs))
}
```

- For the reverse pass, the amortizing loop using `benchmark.scaledIterations` shall also serve as a gradient descent loop minus the convergence check. This loop naturally has the above loop-carried dependencies required for preventing LICM and ILP effects.

```swift
Benchmark(
    "<name>",
    configuration: .init(scalingFactor: .kilo, ...),
    setup: { benchmark in
        let x0 = createInitialValue()
        return x0
    }
) { benchmark, x0 in
    // x must be declared as `var`. The compiler is not allowed to treat `x`
    // as a constant expression after this.
    var x = x0
    clobber(&x)  
    clobber(&seed)  // aka learning rate aka step size, might be defined in global scope
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
        let (value, pullback) = valueWithPullback(at: x, of: f)
        blackHole(value)   // simulate super fast convergence check
        let dx = pullback(seed)
        x.move(by: dx)
    }
    benchmark.stopMeasurement()
    blackHole(x) // use x, otherwise unused variable warnings => dead-code elimination
}
```

This extends to multi-arity functions as well

```swift
Benchmark(
    "<name>",
    configuration: .init(scalingFactor: .kilo, ...),
    setup: { benchmark in
        let x0 = createInitialValue()
        return x0
    }
) { benchmark, x0 in
    // x must be declared as `var`. The compiler is not allowed to treat `x`
    // as a constant expression after this.
    var x = x0
    clobber(&x)  
    clobber(&seed)  // aka learning rate aka step size
    benchmark.startMeasurement()
    for _ in benchmark.scaledIterations {
        let (value, pullback) = valueWithPullback(at: x, y, z, of: f)
        blackHole(value)
        let (dx, dy, dz) = pullback(seed)
        x.move(by: dx)
        y.move(by: dy)
        z.move(by: dz)
    }
    benchmark.stopMeasurement()
    blackHole(x) // use x, otherwise unused variable warnings => dead-code elimination
    blackHole(y) // use y, otherwise unused variable warnings => dead-code elimination
    blackHole(z) // use z, otherwise unused variable warnings => dead-code elimination
}
```

Naturally, if `f` is a large function, then the amortizing loop is not required.
```swift
Benchmark(
    "<name>",
    configuration: .init(scalingFactor: .one, ...),
    setup: { benchmark in
        let x0 = createInitialValue()
        return x0
    }
) { benchmark, x0 in
    // x must be declared as `var`. The compiler is not allowed to treat `x`
    // as a constant expression after this.
    var seed = createSeed()  // not in setup to avoid CoW when seed is an Array<T>.TangentVector
    var x = x0
    clobber(&x)  
    clobber(&seed)  // aka learning rate aka step size
    benchmark.startMeasurement()
    let (value, pullback) = valueWithPullback(at: x, of: f)
    blackHole(value)
    let dx = pullback(seed)
    x.move(by: dx)
    benchmark.stopMeasurement()
    blackHole(x) // use x, otherwise unused variable warnings => dead-code elimination
}
```

We also need benchmarks for the forward (calling `valueWithPullback`) and reverse (calling the pullback returned by `valueWithPullback`) passes individually.

```swift
/// forward pass
Benchmark(
    "<name>",
    configuration: .init(scalingFactor: .one, ...),
    setup: { benchmark in
        let x0 = createInitialValue()
        return x0
    }
) { benchmark, x in
    blackHole(valueWithPullback(at: x, of: f))
}

/// reverse pass
Benchmark(
    "<name>",
    configuration: .init(scalingFactor: .one, ...),
    setup: { benchmark in
        let x0 = createInitialValue()
        let seed = createSeed()
        let (value, pullback) = valueWithPullback(at: x0, of: f)
        return (seed, pullback)
    }
) { benchmark, pullback, seed in
    blackHole(pullback(seed))
}
```

## Note on Clobber
- `clobber` should be implemented in its own module in the following manner.

```swift
@_optimize(none)
func clobber(_: UnsafeMutableRawPointer) {}
```

It needs to be in its own module because otherwise `@_optimize(none)` does not truly work. 
