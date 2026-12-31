#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"
git init -q
git config user.name Fixture
git config user.email fixture@example.com
mkdir -p scripts CockpitApp CockpitCore CockpitMCP
cp "$root/scripts/verify" scripts/
echo base > base
git add .
git commit -qm base
git update-ref refs/remotes/origin/main HEAD
check() {
  actual="$(scripts/verify "$@")"
  if [[ "$actual" != "$expected" ]]; then
    printf 'expected:\n%s\nactual:\n%s\n' "$expected" "$actual" >&2
    exit 1
  fi
}
expected='scripts/check-drift.sh'
echo docs > notes.md
check --list
echo app > CockpitApp/App.swift
check --list
echo core > CockpitCore/Core.swift
expected=$'scripts/check-drift.sh\nswift test --package-path CockpitCore\nswift test --package-path CockpitMCP'
check --list
rm CockpitCore/Core.swift
echo helper > CockpitMCP/Helper.swift
expected=$'scripts/check-drift.sh\nswift test --package-path CockpitMCP'
check --list
rm CockpitMCP/Helper.swift
expected=$'scripts/check-drift.sh\nswift test --package-path CockpitCore\nswift test --package-path CockpitMCP'
check --full --list
# Deletions and renames out of the package must still select its tests.
echo core > CockpitCore/Core.swift
git add CockpitCore/Core.swift
git commit -qm core
check --list
git mv CockpitCore/Core.swift Core.swift
check --list HEAD
git reset -q --hard HEAD
echo core > $'CockpitCore/Local\tFixture.swift'
check --list HEAD
git add CockpitCore
git diff --cached --quiet && exit 1
check --list HEAD
rm -f $'CockpitCore/Local\tFixture.swift'
git reset -q --hard HEAD
echo ambiguous > HEAD
git add HEAD
echo changed >> CockpitCore/Core.swift
check --list HEAD
if scripts/verify --list no-such-revision > /dev/null 2>&1; then
  echo 'verify accepted an invalid base' >&2; exit 1
fi
echo 'verify fixtures passed'
