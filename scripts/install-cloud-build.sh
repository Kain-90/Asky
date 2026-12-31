#!/bin/bash
# 安装 GitHub 编译好的 Asky，这台 Mac 不需要 Xcode。
# 用法：install-cloud-build.sh [运行编号 | Asky.zip 路径]，不写参数就装 main 最新的一次。
# 每次都用同一张本机证书重新签名，这样更新后 macOS 仍然认得它，不用重新授权。
set -euo pipefail

repo="${ASKY_REPO:-Kain-90/Asky}"
target=/Applications/Asky.app
work="$(mktemp -d "${TMPDIR:-/tmp}/asky-install.XXXXXX")"
trap 'rm -rf "$work"' EXIT
fail() { echo "错误：$*" >&2; exit 1; }

identities="$(security find-identity -v -p codesigning)"
if [[ -n "${ASKY_SIGN_IDENTITY:-}" ]]; then
    line="$(grep -F "$ASKY_SIGN_IDENTITY" <<<"$identities" | head -n 1 || true)"
else
    line="$(grep -E '"(Developer ID Application|Apple Development): |"Asky Local Signing"' <<<"$identities" | head -n 1 || true)"
fi
[[ -n "$line" ]] || fail "没有可用的签名证书。先运行 python3 scripts/setup-local-signing.py 建一张本机证书。"
identity="$(awk '{print $2}' <<<"$line")"
echo "签名证书：$(cut -d'"' -f2 <<<"$line")"

source="${1:-}"
if [[ -f "$source" ]]; then
    zip="$source"
else
    command -v gh >/dev/null || fail "需要 GitHub 命令行工具：brew install gh，然后 gh auth login。"
    if [[ -z "$source" ]]; then
        source="$(gh run list -R "$repo" -w package-app.yml -b main -s success -L 1 --json databaseId --jq '.[].databaseId')"
        [[ -n "$source" ]] || fail "main 还没有编译好的安装包。"
    fi
    echo "下载：https://github.com/$repo/actions/runs/$source"
    gh run download "$source" -R "$repo" -n asky-app -D "$work/download"
    zip="$work/download/Asky.zip"
    (cd "$work/download" && shasum -a 256 -c Asky.zip.sha256) || fail "下载的文件不完整。"
fi

ditto -x -k "$zip" "$work/new"
app="$work/new/Asky.app"
codesign --verify --deep --strict "$app" || fail "安装包不完整。"

timestamp=--timestamp
[[ "$line" == *'"Asky Local Signing"'* ]] && timestamp=--timestamp=none
# Inside out: the outer signature seals the inner ones.
for item in Contents/MacOS/asky-mcp Contents/MacOS/asky-ocr Contents/XPCServices/AskyPluginRuntime.xpc ""; do
    codesign --force --sign "$identity" "$timestamp" --options runtime --preserve-metadata=entitlements "$app${item:+/$item}"
done
codesign --verify --deep --strict "$app"

# Permissions given to the installed copy only carry over if the new one meets its requirement.
same_signer=true
if [[ -d "$target" ]]; then
    requirement="$(codesign -d -r- "$target" 2>/dev/null | sed -n 's/^#* *designated => //p')"
    [[ -n "$requirement" ]] && codesign --verify -R="$requirement" "$app" 2>/dev/null || same_signer=false
fi

pids() { ps -axo pid=,comm= | awk -v exe="$target/Contents/MacOS/Asky" '{ pid=$1; sub(/^ *[0-9]+ +/, ""); if ($0 == exe) print pid }'; }
running="$(pids)"
if [[ -n "$running" ]]; then
    kill -TERM $running
    for ((i = 0; i < 50; i++)); do [[ -z "$(pids)" ]] && break; sleep 0.2; done
    [[ -z "$(pids)" ]] || fail "Asky 没有退出，请手动退出后再运行。旧版没有改动。"
fi

[[ ! -d "$target" ]] || mv "$target" "$work/previous.app"
if ! ditto "$app" "$target"; then
    rm -rf "$target"
    [[ ! -d "$work/previous.app" ]] || mv "$work/previous.app" "$target"
    fail "安装失败，已恢复旧版。"
fi
if [[ "$same_signer" == false ]]; then
    # The old grants still show as on in System Settings but no longer work, so clear them.
    tccutil reset All "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" >/dev/null || true
    echo "签名换了，已用 tccutil 清掉失效的旧权限，请在 Asky 里重新授权一次。以后用同一张证书更新就不用了。"
fi
open "$target"
echo "已安装：$(plutil -extract CFBundleShortVersionString raw "$target/Contents/Info.plist")（$(plutil -extract KHReleaseCommit raw "$target/Contents/Info.plist" | cut -c1-7)）"
