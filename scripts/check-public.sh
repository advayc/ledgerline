#!/bin/zsh
# Run after scripts/bench.sh --public. Never fetch data or write to the fixtures.
set -euo pipefail
cd "$(dirname "$0")/.."
bin="$PWD/dist/ledger"
[[ -x "$bin" ]] || { echo "Run scripts/build.sh first."; exit 1; }
work=$(mktemp -d -t ledgerline-check)
trap 'rm -rf "$work"' EXIT

function verify_workbook_update {
    local source="$1" checksum="$2" request="$3" ref="$4" name="$5"
    if [[ ! -e "$source" ]] || [[ "$(shasum -a 256 "$source" | cut -d ' ' -f 1)" != "$checksum" ]]; then
        echo "Missing or changed public example. Run scripts/bench.sh --public and check the pinned versions."
        exit 1
    fi
    local updated="$work/$name-updated.xlsx" merged="$work/$name-merged.xlsx"
    "$bin" ask "$source" "$request" --direct --save-as "$updated" > "$work/preview"
    grep -Fq '1 cell would change.' "$work/preview"
    grep -Fq "$ref " "$work/preview"
    "$bin" compare "$source" "$updated" > "$work/compare"
    grep -Eq '^1 input or formula changes and ' "$work/compare"
    "$bin" update "$source" "$updated" --save-as "$merged" > "$work/import"
    grep -Fq '1 matching input from' "$work/import"
    "$bin" compare "$updated" "$merged" > "$work/roundtrip"
    grep -Fq '0 input or formula changes and 0 other result changes' "$work/roundtrip"
    unzip -tqq "$updated"
    unzip -tqq "$merged"
    [[ "$(shasum -a 256 "$source" | cut -d ' ' -f 1)" == "$checksum" ]]
    echo "Verified $ref in $name. Direct update and same-layout import agree."
}

verify_workbook_update .work/nyu/fcffsimpleginzu.xlsx \
    d6ffb67d965dc22463e4d013636befab3da431e7fc608936a82612fa73198e72 \
    'Set effective tax rate to 18%' "'Input sheet'!B23" fcff
verify_workbook_update .work/nyu/capstru.xlsx \
    32ccdad0e50d87226908162ab512e067a7614fbbe26b9291b7f0de155d2b7115 \
    'Set Inputs!B37 to 4%' 'Inputs!B37' capital
