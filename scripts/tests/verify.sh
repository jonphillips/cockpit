#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"
git init -q
git config user.name Fixture
git config user.email fixture@example.com
mkdir -p scripts CockpitApp CockpitCore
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
expected=$'scripts/check-drift.sh\nswift test --package-path CockpitCore'
check --list
rm CockpitCore/Core.swift
check --full --list
# Deletions and renames out of the package must still select its tests.
echo core > CockpitCore/Core.swift
git add CockpitCore/Core.swift
git commit -qm core
git mv CockpitCore/Core.swift Core.swift
check --list HEAD
echo 'verify fixtures passed'
