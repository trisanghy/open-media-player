# ARM64 Rust hybrid search — 0.10.2.121

Baseline app 0.10.2.120, runner SHA facdc943649f95a98946f817eaa4e9f78a404089. Previous FULL UI report: 63 cached/55 pending, no fresh PASS; search max 88.952 ms, clear max 71.938 ms, all-tab layout and native sheets dominate. This experiment does not claim to fix those window/UI stalls.

Rust owns the printable-ASCII matching kernel (literal, initials, adjacent-transposition and single-edit fuzzy matching). Swift retains normalization, full Unicode matching, sorting, state, AppKit/SwiftUI, VLC, Metal and all features. No new third-party crates or background services. Direct static C ABI, no network or user-media fixture.

On native ARM64, an existing Rust compiler builds the kernel; a separate optimized Swift/Rust binary compares 5,000+ synthetic pairs and measures seven alternating A/B rounds before enabling the module. Missing compiler, compile/link failure or parity failure keeps original Swift. Intel stays Swift in this experiment. OMP_RUST_SEARCH_BUILD=0 disables at build, OMP_SEARCH_ENGINE=swift at process launch. The benchmark IPC records engine and build A/B report. Synthetic search timing does not measure UI FPS or certify a speedup. Compare fresh baseline and pending UI actions against prior measurements. No threshold changes.

References: Apple SwiftUI performance https://developer.apple.com/documentation/xcode/understanding-and-improving-swiftui-performance ; Rust C ABI https://doc.rust-lang.org/stable/nomicon/ffi.html . Next priority remains AppKit sheet/fullscreen and SwiftUI invalidation, not a speculative decoder replacement.
