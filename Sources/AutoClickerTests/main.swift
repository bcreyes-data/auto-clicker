import Foundation

// Entry point for `make test` / `swift run AutoClickerTests`.
// Exits non-zero on any failure so CI fails the build.
let runner = TestRunner()

runSettingsTests(runner)
runSchedulerTests(runner)
runEngineTests(runner)

exit(runner.finish())
