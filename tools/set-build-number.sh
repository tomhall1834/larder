#!/bin/zsh
# Sets the build number (CURRENT_PROJECT_VERSION) in project.yml and regenerates the project.
#
#   tools/set-build-number.sh          # build = number of commits on HEAD
#   tools/set-build-number.sh 42       # build = 42
#
# MARKETING_VERSION is the version people see (1.0, 1.1, 2.0); change it by hand in project.yml.
# The build is a whole number that only ever goes up, across all versions, so every TestFlight
# upload is unique. Using the commit count makes it go up by itself and ties each build to a
# commit. The Watch app and complications pick up the same numbers. See docs/testflight.md.
set -euo pipefail
cd "$(dirname "$0")/.."
build="${1:-$(git rev-list --count HEAD)}"
if [[ ! "$build" =~ '^[0-9]+$' ]]; then
  echo "Build number must be a whole number, got: $build" >&2
  exit 1
fi
current=$(grep -m1 -E '^ +CURRENT_PROJECT_VERSION:' project.yml | sed -E 's/.*"([0-9]+)".*/\1/')
if (( build <= current )); then
  echo "Build $build isn't higher than the current $current; builds must only go up." >&2
  exit 1
fi
sed -i '' -E "s/^( +CURRENT_PROJECT_VERSION: )\"[0-9]+\"/\1\"${build}\"/" project.yml
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" xcodegen generate --quiet
version=$(grep -m1 -E '^ +MARKETING_VERSION:' project.yml | sed -E 's/.*"(.*)".*/\1/')
echo "Larder ${version} (build ${build})"
