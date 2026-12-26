#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/test.sh
bin=$(swift build -c debug --show-bin-path)
"$bin/Ledgerline" --render-fixtures "$PWD/.impeccable/review"
grep -q 'Apply, undo, redo verified' .impeccable/review/status.txt
work=$(mktemp -d -t ledgerline)
trap 'rm -rf "$work"' EXIT
"$bin/ledger" dcf "$work/model.xlsx"
"$bin/ledger" dcf "$work/exercise.xlsx" --drill
"$bin/ledger" audit "$work/exercise.xlsx" --csv "$work/audit.csv"
"$bin/ledger" ask "$work/exercise.xlsx" 'repair all' --direct --save-as "$work/fixed.xlsx"
"$bin/ledger" compare "$work/model.xlsx" "$work/fixed.xlsx" > "$work/comparison.txt"
grep -q '0 input or formula changes and 0 other result changes' "$work/comparison.txt"
"$bin/ledger" ask "$work/model.xlsx" 'Set WACC to 10% and set 2028 revenue growth to 6%' --direct --save-as "$work/updated.xlsx"
"$bin/ledger" update "$work/model.xlsx" "$work/updated.xlsx" --save-as "$work/merged.xlsx"
"$bin/ledger" compare "$work/updated.xlsx" "$work/merged.xlsx" > "$work/comparison.txt"
grep -q '0 input or formula changes and 0 other result changes' "$work/comparison.txt"
"$bin/ledger" ask "$work/merged.xlsx" 'Goal seek value per share to 35 by changing WACC' --direct
if "$bin/ledger" ask "$work/model.xlsx" 'Set WACC to 2%' --direct --save-as "$work/rejected.xlsx" >/dev/null 2>&1; then
    echo "Unsafe WACC was accepted."
    exit 1
fi
[[ ! -e "$work/rejected.xlsx" ]]
echo 'Native captures, in-memory revisions, audit, repair, comparison, merge and valuation checks passed.'
