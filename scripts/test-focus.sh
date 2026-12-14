#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
# Exercise pure checks without starting NSApplication or accessing live windows.
grep -q '^let directory = FileManager' main.swift
sed '/^let directory = FileManager/,$d' main.swift > build/check.swift
cat scripts/focus-checks.swift >> build/check.swift
swift build/check.swift
