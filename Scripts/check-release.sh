#!/bin/bash
# Compare the release metadata with a trusted base commit. Does not check out or execute the old tree.
set -euo pipefail
cd "$(dirname "$0")/.."
old="$(git show "${1:?Pass the previous release commit}:Scripts/Info.plist")"
python3 - "$old" <<'PY'
import pathlib, plistlib, re, sys
prev = plistlib.loads(sys.argv[1].encode())
info = plistlib.loads(pathlib.Path("Scripts/Info.plist").read_bytes())
def version(value):
    if not re.fullmatch(r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*))?', value):
        raise SystemExit("バージョンは 1.2 または 1.2.1 の形式で指定してください。")
    return tuple(int(n) for n in (value.split('.') + ['0'])[:3])
if version(info['CFBundleShortVersionString']) <= version(prev['CFBundleShortVersionString']):
    raise SystemExit("前回より新しい CFBundleShortVersionString が必要です。")
if not info['CFBundleVersion'].isdigit() or int(info['CFBundleVersion']) <= int(prev['CFBundleVersion']):
    raise SystemExit("前回より大きい CFBundleVersion が必要です。")
for field in ['CFBundleIdentifier', 'SUPublicEDKey', 'SUFeedURL']:
    if field in prev and prev[field] != info[field]:
        raise SystemExit(f"{field} の変更には更新経路の移行が必要です。")
PY
