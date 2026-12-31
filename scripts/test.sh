#!/bin/zsh
# Runs the tests that need no mouse.
cd "$(dirname "$0")/.." || exit 1
setopt extendedglob
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
xcrun swiftc -swift-version 5 Sources/**/*.swift~Sources/App/main.swift Tests/main.swift -o "$work/tests" && "$work/tests"
