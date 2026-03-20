@_optimize(none)
public func clobber(_ ptr: UnsafeMutableRawPointer) {}

@inline(__always)
public func clobber<T>(_ x: inout T) {
    withUnsafeMutablePointer(to: &x) { ptr in
        clobber(UnsafeMutableRawPointer(ptr))
    }
}
