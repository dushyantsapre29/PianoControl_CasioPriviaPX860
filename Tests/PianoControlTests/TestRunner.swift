import Foundation

/// Minimal test runner (XCTest/swift-testing unavailable under Command Line Tools).
/// `swift run PianoControlTests` exits non-zero on any failed check.
enum Check {
    nonisolated(unsafe) static var failures: [String] = []
    nonisolated(unsafe) static var count = 0
    nonisolated(unsafe) static var passed = 0

    static func expect(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
        count += 1
        if condition {
            passed += 1
        } else {
            failures.append("FAIL \(file):\(line): \(message)")
        }
    }

    static func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String, file: String = #file, line: Int = #line) {
        expect(a == b, "\(message) (got \(a), expected \(b))", file: file, line: line)
    }

    static func report() -> Never {
        if failures.isEmpty {
            print("All \(passed) checks passed. ✅")
            exit(0)
        } else {
            print("❌ \(failures.count) of \(count) checks failed:")
            failures.forEach { print("  " + $0) }
            exit(1)
        }
    }
}

@main
struct TestRunner {
    static func main() {
        runCasioPX860ProtocolTests()
        runPresetStoreTests()
        Check.report()
    }
}