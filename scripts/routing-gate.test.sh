#!/bin/sh
# Regression tests for the commit-routing gate (scripts/routing-lib.sh).
# Runs in a throwaway git repo, so it never touches this checkout.
# ROUTING_LIB overrides the library under test (used to prove the tests
# fail against an older copy of the library).

set -eu

repo_root=$(cd "$(dirname "$0")/.." && pwd)
lib=${ROUTING_LIB:-"$repo_root/scripts/routing-lib.sh"}

# shellcheck source=scripts/routing-lib.sh
# shellcheck disable=SC1090,SC1091
. "$lib"

failures=0
fail() {
  echo "FAIL: $1" >&2
  failures=$((failures + 1))
}

for path in .gitleaks.toml tsconfig.base.json .github/workflows/ci.yml \
  githooks/pre-push scripts/routing-lib.sh packages/sdk/src/index.ts \
  pnpm-lock.yaml INVARIANTS.md; do
  is_protected "$path" || fail "is_protected should cover $path"
done
for path in HANDOFF.md LEARNINGS.md docs/demo-story.html; do
  is_protected "$path" && fail "is_protected should not cover $path"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q
git config user.name test
git config user.email test@example.invalid
git config core.hooksPath /dev/null

mkdir -p .github/workflows
printf 'name: ci\n' >.github/workflows/ci.yml
printf '# handoff\n' >HANDOFF.md
printf 'HANDOFF.md\n.pushallowlist\n' >.pushallowlist
git add -A
git commit -q -m base
base=$(git rev-parse HEAD)

# A protected file renamed to a new path that the same push allowlists.
printf 'zz.md\n' >>.pushallowlist
git mv .github/workflows/ci.yml zz.md
git add -A
git commit -q -m rename

load_allowlist
blocked=$(blocked_paths "$(changed_paths "$base..HEAD")")
printf '%s\n' "$blocked" | grep -qxF .github/workflows/ci.yml ||
  fail "a rename must still block the protected source path (blocked: '$blocked')"

# A protected path added to the allowlist is ignored, so changing it
# is still blocked.
git reset -q --hard "$base"
printf 'useDefault = true\n' >.gitleaks.toml
git add .gitleaks.toml
git commit -q -m gitleaks
base2=$(git rev-parse HEAD)
printf '.gitleaks.toml\n' >>.pushallowlist
printf '[allowlist]\n' >>.gitleaks.toml
git add -A
git commit -q -m allowlist-floor-path
load_allowlist 2>/dev/null
blocked=$(blocked_paths "$(changed_paths "$base2..HEAD")")
printf '%s\n' "$blocked" | grep -qxF .gitleaks.toml ||
  fail "an allowlist entry under the floor must be ignored (blocked: '$blocked')"

# Control: an allowlisted-only change passes.
git reset -q --hard "$base"
printf 'more\n' >>HANDOFF.md
git commit -q -am docs
load_allowlist
blocked=$(blocked_paths "$(changed_paths "$base..HEAD")")
[ -z "$blocked" ] || fail "an allowlisted-only change must pass (blocked: '$blocked')"

if [ "$failures" -ne 0 ]; then
  echo "routing-gate tests: $failures failure(s)" >&2
  exit 1
fi
echo "routing-gate tests: all passed"
