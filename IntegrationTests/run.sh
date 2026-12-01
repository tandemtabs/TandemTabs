#!/bin/sh
# Builds FixtureApp.app + fixturectl, then runs the engine integration tests against it.
# Needs Accessibility for the process that runs this script (Terminal / iTerm / VS Code).
# Only FixtureApp windows launched by the tests are touched.
# Usage: IntegrationTests/run.sh [extra swift test args, e.g. --filter focus]
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/Fixtures/FixtureApp/scripts/make-app.sh" >/dev/null
swift test --package-path "$ROOT/IntegrationTests" "$@"
