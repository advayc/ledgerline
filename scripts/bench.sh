#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
runs="${RUNS:-21}"
if [[ ${1:-} != "" && ${1:-} != "--public" ]]; then
    echo "Usage: RUNS=21 scripts/bench.sh [--public]"
    exit 1
fi
swift build -j 4 -c release --product ledger
bin="$(swift build -c release --show-bin-path)/ledger"
"$bin" bench "Examples/Northlake DCF.xlsx" --runs "$runs"
"$bin" bench "Examples/Audit exercise.xlsx" --runs "$runs"
if [[ ${1:-} != "--public" ]]; then exit 0; fi
# Fetch public research examples only on explicit opt-in. Never upload data.
mkdir -p .work/nyu
function benchmark_reference {
    local name="$1" expected="$2" target=".work/nyu/$1.xlsx"
    if [[ ! -e "$target" ]]; then
        curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 45 \
          "https://pages.stern.nyu.edu/~adamodar/pc/$name.xlsx" -o "$target.download"
        mv "$target.download" "$target"
    fi
    local actual=$(shasum -a 256 "$target" | cut -d ' ' -f 1)
    if [[ "$actual" != "$expected" ]]; then
        echo "Reference file changed upstream. Skipping $name. Observed SHA-256 $actual"
        return 0
    fi
    "$bin" bench "$target" --runs "$runs"
}
benchmark_reference fcffsimpleginzu d6ffb67d965dc22463e4d013636befab3da431e7fc608936a82612fa73198e72
benchmark_reference fcffginzu df8f9e91cc53afe2bdb33cf39b8f2719206ac03b6a5031f1858f82235ea944c9
benchmark_reference capstru 32ccdad0e50d87226908162ab512e067a7614fbbe26b9291b7f0de155d2b7115
