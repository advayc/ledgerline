#!/bin/zsh
# Explicit opt-in only. Requires the Excel app and the user’s Automation approval.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build.sh --debug
mkdir -p "$PWD/.work"
dir=$(mktemp -d "$PWD/.work/excel.XXXXXXXX")
echo "Checking a generated workbook in Microsoft Excel. Test directory $dir"
open -n -W "$PWD/dist/Ledgerline Debug.app" --args --test-excel "$dir"
cat "$dir/excel-check.txt"
echo
grep -q '^PASS$' "$dir/excel-check.txt"
