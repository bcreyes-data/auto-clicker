import Foundation

/// A minimal test harness.
///
/// XCTest and swift-testing both ship only with full Xcode, and this project is deliberately
/// buildable with Command Line Tools alone — so the suite carries its own ~60-line runner
/// rather than making an 8 GB download a prerequisite for `make test`.
final class TestRunner {
    private struct Failure {
        let test: String
        let message: String
        let location: String
    }

    private var failures: [Failure] = []
    private var currentTest = "<none>"
    private var passed = 0

    func test(_ name: String, _ body: () throws -> Void) {
        currentTest = name
        let before = failures.count
        do {
            try body()
        } catch {
            record("threw \(error)", location: "")
        }
        if failures.count == before {
            passed += 1
            print("  ✓ \(name)")
        }
    }

    func expect(
        _ condition: Bool,
        _ message: @autoclosure () -> String = "expected true",
        file: StaticString = #file,
        line: UInt = #line
    ) {
        guard !condition else { return }
        record(message(), location: location(file, line))
    }

    func expectEqual<T: Equatable>(
        _ actual: T,
        _ expected: T,
        _ message: @autoclosure () -> String = "",
        file: StaticString = #file,
        line: UInt = #line
    ) {
        guard actual != expected else { return }
        let note = message().isEmpty ? "" : " — \(message())"
        record("expected \(expected), got \(actual)\(note)", location: location(file, line))
    }

    func expectClose(
        _ actual: Double,
        _ expected: Double,
        accuracy: Double,
        _ message: @autoclosure () -> String = "",
        file: StaticString = #file,
        line: UInt = #line
    ) {
        guard abs(actual - expected) > accuracy || !actual.isFinite else { return }
        let note = message().isEmpty ? "" : " — \(message())"
        record(
            "expected \(expected) ± \(accuracy), got \(actual)\(note)",
            location: location(file, line)
        )
    }

    private func record(_ message: String, location: String) {
        failures.append(Failure(test: currentTest, message: message, location: location))
        print("  ✗ \(currentTest)\n      \(message)\n      \(location)")
    }

    private func location(_ file: StaticString, _ line: UInt) -> String {
        "at \(URL(fileURLWithPath: "\(file)").lastPathComponent):\(line)"
    }

    /// Prints the summary and returns the process exit code.
    func finish() -> Int32 {
        print("")
        if failures.isEmpty {
            print("All \(passed) tests passed.")
            return 0
        }
        print("\(failures.count) failure(s) across \(passed + failures.count) tests:")
        for failure in failures {
            print("  • \(failure.test): \(failure.message) \(failure.location)")
        }
        return 1
    }

    func suite(_ name: String) {
        print("\n\(name)")
    }
}
