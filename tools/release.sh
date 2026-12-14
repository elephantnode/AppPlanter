#!/bin/bash
# 配布用の DMG を作る: archive → Developer ID で export → 署名の確認 → 公証 → staple → DMG の署名と公証 → DMG の SHA-256。
#
# 使い方:
#   tools/release.sh                  # すべて行う（Apple の公証サービスに送る）
#   tools/release.sh --skip-notarize  # export・署名の確認・DMG の作成まで（Apple には何も送らない）
#   tools/release.sh --keep-build     # 確認用に、書き出した .app と xcarchive を消さずに残す
#
# 終わると、DMG 以外のアプリのコピー（xcarchive の中、書き出した .app、ビルドの中間物）を
# LaunchServices の登録から外して消す。同じバンドル ID・同じビルド番号のコピーが残っていると、
# macOS がヘルパーの実体として別のコピーを選び、承認しても起動しないことがある
# （Launch Constraint Violation。docs/RELEASE_CHECKLIST.md §4）。
#
# 公証の認証情報はキーチェーンのプロファイルから読む。最初に一度だけ次を実行しておく:
#   xcrun notarytool store-credentials AppPlanterNotary --apple-id <Apple ID> --team-id P4Q6T79UFJ
# パスワードを引数や環境変数で渡さないこと（ps やシェルの履歴から読めてしまう）。
#
# 環境変数（任意）:
#   NOTARY_PROFILE  キーチェーンのプロファイル名（既定: AppPlanterNotary）
#   BUILD_DIR       成果物の置き場所（既定: <repo>/build。.gitignore の対象）
set -euo pipefail

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
team_id="P4Q6T79UFJ"
app_name="AppPlanter"
helper_name="AppPlanterHostsHelper"
agent_tool_name="appplanter-agent"
daemon_plist="com.elephantnode.AppPlanter.HostsHelper.plist"
notary_profile="${NOTARY_PROFILE:-AppPlanterNotary}"
build_dir="${BUILD_DIR:-$repo_dir/build}"

skip_notarize=0
keep_build=0
for arg in "$@"; do
    case "$arg" in
        --skip-notarize) skip_notarize=1 ;;
        --keep-build) keep_build=1 ;;
        *) echo "error: unknown option: $arg" >&2; exit 2 ;;
    esac
done

lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# 中間物を ~/Library/Developer/Xcode/DerivedData に散らさず、ここにまとめて後で消す。
derived_data="$build_dir/DerivedData"
archive_path="$build_dir/$app_name.xcarchive"
export_dir="$build_dir/export"
app_path="$export_dir/$app_name.app"
helper_path="$app_path/Contents/MacOS/$helper_name"

step() { printf '\n==> %s\n' "$1"; }
fail() { echo "error: $1" >&2; exit 1; }

# このスクリプトが作ったアプリのコピーを LaunchServices の登録から外す。失敗して止まったときも行う。
unregister_copies() {
    local dir app
    for dir in "$archive_path" "$export_dir" "$derived_data"; do
        [[ -n "$dir" && -d "$dir" ]] || continue
        while IFS= read -r -d '' app; do
            "$lsregister" -u "$app" 2>/dev/null || true
        done < <(find "$dir" -name "$app_name.app" -type d -prune -print0 2>/dev/null)
    done
}

trap unregister_copies EXIT

# notarytool に出して Accepted を待つ。失敗したら Apple のログを表示して止める。
notarize() {
    local file="$1" result status submission_id
    result="$(xcrun notarytool submit "$file" --keychain-profile "$notary_profile" \
        --wait --output-format json)" || fail "notarytool submit failed for $file"
    status="$(plutil -extract status raw - <<<"$result")"
    submission_id="$(plutil -extract id raw - <<<"$result")"
    echo "submission $submission_id: $status"
    if [[ "$status" != "Accepted" ]]; then
        xcrun notarytool log "$submission_id" --keychain-profile "$notary_profile" || true
        fail "notarization of $file was not accepted ($status)"
    fi
}

# 公証に出す前に、配布できる署名になっているかを手元で確かめる（REL-01 の完了条件）。
# 引数: 署名を確かめる対象（バンドルか実行ファイル）、アーキテクチャを確かめる実行ファイル。
verify_signature() {
    local target="$1" binary="$2" info entitlements archs
    info="$(codesign -dv --verbose=4 "$target" 2>&1)"
    grep -q "^Authority=Developer ID Application: .*($team_id)$" <<<"$info" \
        || fail "$target is not signed with Developer ID Application ($team_id)"$'\n'"$info"
    grep -q "^TeamIdentifier=$team_id$" <<<"$info" || fail "$target has a different team"
    grep -q "^Timestamp=" <<<"$info" || fail "$target has no secure timestamp"
    grep -q "(runtime)" <<<"$info" || fail "$target is not built with Hardened Runtime"
    entitlements="$(codesign -d --entitlements - --xml "$target" 2>/dev/null || true)"
    if grep -q "get-task-allow" <<<"$entitlements"; then
        fail "$target still has the get-task-allow entitlement"
    fi
    archs="$(lipo -archs "$binary")"
    [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] \
        || fail "$target is not universal (archs: $archs)"
    echo "ok: $(basename "$target") — Developer ID, timestamp, runtime, $archs"
}

cd "$repo_dir"

if [[ -n "$(git status --porcelain)" ]]; then
    echo "warning: the working tree has uncommitted changes; the build will not match any commit." >&2
fi

if (( ! skip_notarize )); then
    # 長いビルドの後で失敗しないよう、先にプロファイルがあるかを確かめる。
    xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null 2>&1 \
        || fail "keychain profile '$notary_profile' is missing or invalid. Run: xcrun notarytool store-credentials $notary_profile --apple-id <Apple ID> --team-id $team_id"
fi

rm -rf "$archive_path" "$export_dir" "$derived_data"
mkdir -p "$build_dir"

step "Archive"
xcodebuild -project "$app_name.xcodeproj" -scheme "$app_name" -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$derived_data" \
    -archivePath "$archive_path" archive -quiet

step "Export with Developer ID"
xcodebuild -exportArchive -archivePath "$archive_path" \
    -exportOptionsPlist "$repo_dir/tools/ExportOptions.plist" -exportPath "$export_dir" -quiet
[[ -d "$app_path" ]] || fail "exported app not found at $app_path"

step "Verify signatures"
codesign --verify --deep --strict --verbose=2 "$app_path"
verify_signature "$app_path" "$app_path/Contents/MacOS/$app_name"
verify_signature "$helper_path" "$helper_path"
verify_signature "$app_path/Contents/MacOS/$agent_tool_name" "$app_path/Contents/MacOS/$agent_tool_name"
[[ -f "$app_path/Contents/Library/LaunchDaemons/$daemon_plist" ]] \
    || fail "the helper's launchd plist is not in the bundle"

version="$(plutil -extract CFBundleShortVersionString raw "$app_path/Contents/Info.plist")"
build="$(plutil -extract CFBundleVersion raw "$app_path/Contents/Info.plist")"
echo "version $version (build $build)"
dmg_path="$export_dir/$app_name-$version.dmg"
# DMG には、アプリに付いているのと同じ Developer ID で署名する。
identity="$(codesign -dv --verbose=4 "$app_path" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p' | head -n 1)"

if (( ! skip_notarize )); then
    step "Notarize app"
    app_zip="$export_dir/$app_name.zip"
    ditto -c -k --sequesterRsrc --keepParent "$app_path" "$app_zip"
    notarize "$app_zip"
    rm -f "$app_zip"
    xcrun stapler staple "$app_path"
    xcrun stapler validate "$app_path"
fi

step "Build DMG"
"$repo_dir/tools/build_dmg.sh" "$app_path" "$dmg_path"
codesign --sign "$identity" --timestamp "$dmg_path"
codesign --verify --verbose=2 "$dmg_path"

if (( ! skip_notarize )); then
    step "Notarize DMG"
    notarize "$dmg_path"
    xcrun stapler staple "$dmg_path"
    xcrun stapler validate "$dmg_path"

    step "Gatekeeper"
    spctl --assess --type execute --verbose=2 "$app_path"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg_path"
else
    echo "skipped notarization; Gatekeeper will reject these until they are notarized."
fi

# staple は DMG を書き換えるので、チェックサムは staple の後に取る。
# ファイル名だけを書くので、ダウンロードしたフォルダで `shasum -a 256 -c` がそのまま使える。
step "Checksum"
checksum_path="$dmg_path.sha256"
(cd "$(dirname "$dmg_path")" && shasum -a 256 "$(basename "$dmg_path")") > "$checksum_path"
(cd "$(dirname "$dmg_path")" && shasum -a 256 -c "$(basename "$checksum_path")")
cat "$checksum_path"

step "Clean up"
unregister_copies
if (( keep_build )); then
    echo "kept $archive_path and $app_path (unregistered from LaunchServices)"
else
    rm -rf "$archive_path" "$app_path" "$derived_data"
    echo "removed the archive, the exported app, and the intermediate build"
fi

step "Done"
if (( keep_build )); then echo "  $app_path"; fi
echo "  $dmg_path"
echo "  $checksum_path"
