#!/bin/bash
# 只裝 Command Line Tools 時，swift-testing 不在預設搜尋路徑，要手動指定
set -euo pipefail
cd "$(dirname "$0")"
CLT=/Library/Developer/CommandLineTools
FW=$CLT/Library/Developer/Frameworks
exec swift test --disable-sandbox --cache-path "$TMPDIR/spm" \
  -Xswiftc -F -Xswiftc "$FW" \
  -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
  -Xswiftc -plugin-path -Xswiftc "$CLT/usr/lib/swift/host/plugins/testing" \
  -Xlinker -F -Xlinker "$FW" -Xlinker -rpath -Xlinker "$FW" \
  -Xlinker -rpath -Xlinker "$CLT/Library/Developer/usr/lib" "$@"
