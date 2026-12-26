#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
# Standalone Command Line Tools ship Swift Testing outside the default
# framework search path. Xcode supplies the paths via swift test itself.
lib="$(xcode-select -p)/Library/Developer"
typeset -a flags
if [[ -d "$lib/Frameworks/Testing.framework" ]]; then
    flags=(-Xswiftc "-F$lib/Frameworks" -Xlinker -rpath -Xlinker "$lib/Frameworks"
           -Xlinker -rpath -Xlinker "$lib/usr/lib")
fi
swift test --disable-xctest -j 4 "${flags[@]}" "$@"
