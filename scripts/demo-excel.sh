#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:---live}"
case "$mode" in
    --live) options=(--demo-live) ;;
    --file) options=() ;;
    *) print -u2 "Usage: scripts/demo-excel.sh [--live | --file]"; exit 2 ;;
esac

fixture="$PWD/.work/nyu/fcffsimpleginzu.xlsx"
pin=d6ffb67d965dc22463e4d013636befab3da431e7fc608936a82612fa73198e72
mkdir -p "$PWD/.work/nyu"
if [[ ! -e "$fixture" ]]; then
    staged=$(mktemp "$PWD/.work/nyu/download.XXXXXXXX")
    trap 'rm -f "$staged"' EXIT
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 45 \
        'https://pages.stern.nyu.edu/~adamodar/pc/fcffsimpleginzu.xlsx' -o "$staged"
    [[ "$(shasum -a 256 "$staged" | cut -d ' ' -f 1)" == "$pin" ]] || {
        print -u2 "The public workbook changed. The test needs the pinned Almarai example."; exit 1
    }
    mv "$staged" "$fixture"
fi
[[ "$(shasum -a 256 "$fixture" | cut -d ' ' -f 1)" == "$pin" ]] || {
    print -u2 "The public workbook differs from the pinned Almarai example."; exit 1
}

scripts/build.sh --debug
folder=$(mktemp -d "$PWD/.work/almarai.XXXXXXXX")
echo "Test output $folder"
open -n -W "$PWD/dist/Ledgerline Debug.app" --args --demo-dir "$folder" --demo-model "$fixture" "${options[@]}"
cat "$folder/result.txt"
rg -qx PASS "$folder/result.txt"
