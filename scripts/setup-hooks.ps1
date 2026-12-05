# One-time setup after cloning: use the tracked hooks in .githooks/.
# Run from anywhere in the repo:  powershell -ExecutionPolicy Bypass -File scripts/setup-hooks.ps1
$ErrorActionPreference = "Stop"
$root = git rev-parse --show-toplevel
if ($LASTEXITCODE -ne 0) { throw "Not inside a git repository." }
git -C $root config core.hooksPath .githooks
if ($LASTEXITCODE -ne 0) { throw "git config failed." }
Write-Host "Git hooks enabled (core.hooksPath = .githooks). Bypass once with: git push --no-verify"
