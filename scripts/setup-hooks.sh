#!/bin/sh
# One-time setup after cloning: use the tracked hooks in .githooks/.
set -e
cd "$(git rev-parse --show-toplevel)"
git config core.hooksPath .githooks
chmod +x .githooks/*
echo "Git hooks enabled (core.hooksPath = .githooks). Bypass once with: git push --no-verify"
