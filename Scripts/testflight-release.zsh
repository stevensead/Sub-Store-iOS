#!/bin/zsh

# TestFlight 发布脚本：只接受显式外部凭据，不修改仓库中的共享签名配置。
set -euo pipefail

readonly REQUIRED_CONFIRMATION="UPLOAD_TO_TESTFLIGHT"
readonly PROJECT_ROOT="${0:A:h:h}"
readonly PROJECT_PATH="$PROJECT_ROOT/SubStoreNative.xcodeproj"
readonly SHARED_CONFIG="$PROJECT_ROOT/Config/Shared.xcconfig"

readonly TEAM_ID="${SUB_STORE_TESTFLIGHT_TEAM_ID:-}"
readonly BUNDLE_ID="${SUB_STORE_TESTFLIGHT_BUNDLE_ID:-}"
readonly BUILD_NUMBER="${SUB_STORE_TESTFLIGHT_BUILD_NUMBER:-}"
readonly KEY_ID="${SUB_STORE_TESTFLIGHT_KEY_ID:-}"
readonly ISSUER_ID="${SUB_STORE_TESTFLIGHT_ISSUER_ID:-}"
readonly KEY_PATH="${SUB_STORE_TESTFLIGHT_KEY_PATH:-}"
readonly ASSOCIATED_DOMAINS="${SUB_STORE_TESTFLIGHT_ASSOCIATED_DOMAINS:-}"
readonly CONFIRMATION="${SUB_STORE_TESTFLIGHT_CONFIRM:-}"

function usage() {
  cat >&2 <<'EOF'
TestFlight 发布默认拒绝执行。请准备正式 Bundle ID、Apple Developer Team、App Store Connect API Key、
递增 Build Number 和已经部署 AASA 的生产 App Link 域名，然后显式设置：

SUB_STORE_TESTFLIGHT_TEAM_ID=<10位TeamID>
SUB_STORE_TESTFLIGHT_BUNDLE_ID=<正式BundleID>
SUB_STORE_TESTFLIGHT_BUILD_NUMBER=<大于当前值的整数>
SUB_STORE_TESTFLIGHT_KEY_ID=<API Key ID>
SUB_STORE_TESTFLIGHT_ISSUER_ID=<Issuer UUID>
SUB_STORE_TESTFLIGHT_KEY_PATH=</绝对路径/AuthKey_*.p8>
SUB_STORE_TESTFLIGHT_ASSOCIATED_DOMAINS=<applinks:example.com[,applinks:www.example.com]>
SUB_STORE_TESTFLIGHT_CONFIRM=UPLOAD_TO_TESTFLIGHT
./Scripts/testflight-release.zsh

脚本会生成签名 Archive、验证 IPA 并立即上传 App Store Connect；不会读取或改写工程中的 Team 配置。
EOF
}

function fail_guard() {
  print -r -- "$1" >&2
  usage
  exit 2
}

if [[ -z "$TEAM_ID" || -z "$BUNDLE_ID" || -z "$BUILD_NUMBER" || \
      -z "$KEY_ID" || -z "$ISSUER_ID" || -z "$KEY_PATH" || \
      -z "$ASSOCIATED_DOMAINS" || "$CONFIRMATION" != "$REQUIRED_CONFIRMATION" ]]; then
  fail_guard "缺少发布凭据或显式上传确认，未执行任何网络、签名或文件写入操作。"
fi

[[ ${#TEAM_ID} -eq 10 && "$TEAM_ID" != *[^A-Z0-9]* ]] || \
  fail_guard "Team ID 格式无效。"
[[ ${#KEY_ID} -eq 10 && "$KEY_ID" != *[^A-Z0-9]* ]] || \
  fail_guard "App Store Connect API Key ID 格式无效。"
[[ "$ISSUER_ID" =~ '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$' ]] || \
  fail_guard "App Store Connect Issuer ID 格式无效。"
[[ "$BUNDLE_ID" == *.* && "$BUNDLE_ID" != *[^A-Za-z0-9.-]* && \
   "$BUNDLE_ID" != .* && "$BUNDLE_ID" != *. && "$BUNDLE_ID" != *..* ]] || \
  fail_guard "正式 Bundle ID 格式无效。"
[[ "$BUILD_NUMBER" == <-> && "$BUILD_NUMBER" -gt 0 ]] || \
  fail_guard "Build Number 必须是正整数。"
[[ "$KEY_PATH" == /* && -f "$KEY_PATH" && ! -L "$KEY_PATH" && "$KEY_PATH" == *.p8 ]] || \
  fail_guard "API Key 必须是绝对路径指向的非符号链接 .p8 文件。"

readonly KEY_MODE="$(stat -f '%Lp' "$KEY_PATH")"
[[ "$KEY_MODE" == "400" || "$KEY_MODE" == "600" ]] || \
  fail_guard "API Key 文件权限过宽（当前 $KEY_MODE），请执行 chmod 600 后重试。"

readonly CURRENT_BUILD="$(awk -F= '/^[[:space:]]*CURRENT_PROJECT_VERSION[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' "$SHARED_CONFIG")"
readonly MARKETING_VERSION="$(awk -F= '/^[[:space:]]*MARKETING_VERSION[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' "$SHARED_CONFIG")"
[[ "$CURRENT_BUILD" == <-> && "$BUILD_NUMBER" -gt "$CURRENT_BUILD" ]] || \
  fail_guard "Build Number 必须大于仓库当前值 $CURRENT_BUILD。"
[[ -n "$MARKETING_VERSION" ]] || fail_guard "无法读取 MARKETING_VERSION。"

readonly TIMESTAMP="$(date -u '+%Y%m%dT%H%M%SZ')"
readonly OUTPUT_ROOT="$PROJECT_ROOT/.build/testflight/$TIMESTAMP"
readonly ARCHIVE_PATH="$OUTPUT_ROOT/SubStoreNative.xcarchive"
readonly EXPORT_PATH="$OUTPUT_ROOT/export"
readonly EXPORT_OPTIONS="$OUTPUT_ROOT/ExportOptions.plist"
readonly ENTITLEMENTS_PATH="$OUTPUT_ROOT/SubStoreNative-TestFlight.entitlements"
readonly IDENTITIES_LOG="$OUTPUT_ROOT/signing-identities.txt"
readonly APPS_LOG="$OUTPUT_ROOT/app-store-apps.json"

mkdir -p "$OUTPUT_ROOT" "$EXPORT_PATH"
chmod 700 "$OUTPUT_ROOT"

security find-identity -v -p codesigning > "$IDENTITIES_LOG"
if ! grep -Eq "(Apple Distribution|iPhone Distribution): .+ \\($TEAM_ID\\)" "$IDENTITIES_LOG"; then
  print -r -- "找不到 Team $TEAM_ID 对应的有效 Distribution 签名身份，停止发布。" >&2
  exit 1
fi
print -r -- "✓ Distribution 签名身份有效"

xcrun altool --list-apps \
  --filter-bundle-id "$BUNDLE_ID" \
  --api-key "$KEY_ID" \
  --api-issuer "$ISSUER_ID" \
  --p8-file-path "$KEY_PATH" \
  --output-format json > "$APPS_LOG"
if ! grep -Fq "$BUNDLE_ID" "$APPS_LOG"; then
  print -r -- "App Store Connect 中找不到 Bundle ID $BUNDLE_ID 对应的 App 记录。" >&2
  exit 1
fi
print -r -- "✓ App Store Connect App 记录与 API Key 权限有效"

plutil -create xml1 "$ENTITLEMENTS_PATH"
/usr/libexec/PlistBuddy -c "Add :com.apple.developer.associated-domains array" "$ENTITLEMENTS_PATH"

typeset domain_index=0
typeset -a validated_associated_domains
validated_associated_domains=()
for associated_domain in ${(s:,:)ASSOCIATED_DOMAINS}; do
  associated_domain="${associated_domain//[[:space:]]/}"
  [[ "$associated_domain" =~ '^applinks:[A-Za-z0-9][A-Za-z0-9.-]*[A-Za-z0-9]$' && \
     "$associated_domain" == applinks:*.* && "$associated_domain" != *..* && \
     "$associated_domain" != *.-* && "$associated_domain" != *-.* ]] || {
    print -r -- "Associated Domain 格式无效：$associated_domain" >&2
    exit 1
  }
  validated_associated_domains+=("$associated_domain")
  /usr/libexec/PlistBuddy \
    -c "Add :com.apple.developer.associated-domains:$domain_index string $associated_domain" \
    "$ENTITLEMENTS_PATH"

  typeset aasa_host="${associated_domain#applinks:}"
  typeset aasa_path="$OUTPUT_ROOT/aasa-$domain_index.json"
  curl --fail --silent --show-error --location --compressed --max-time 15 \
    "https://$aasa_host/.well-known/apple-app-site-association" \
    --output "$aasa_path"
  plutil -lint "$aasa_path" > /dev/null
  if ! grep -Fq "$TEAM_ID.$BUNDLE_ID" "$aasa_path"; then
    print -r -- "$aasa_host 的 AASA 未声明 $TEAM_ID.$BUNDLE_ID。" >&2
    exit 1
  fi
  print -r -- "✓ AASA 已部署：$aasa_host"
  domain_index=$((domain_index + 1))
done
[[ "$domain_index" -gt 0 ]] || {
  print -r -- "至少需要一个生产 Associated Domain。" >&2
  exit 1
}

plutil -create xml1 "$EXPORT_OPTIONS"
/usr/libexec/PlistBuddy -c "Add :method string app-store-connect" "$EXPORT_OPTIONS"
/usr/libexec/PlistBuddy -c "Add :destination string export" "$EXPORT_OPTIONS"
/usr/libexec/PlistBuddy -c "Add :teamID string $TEAM_ID" "$EXPORT_OPTIONS"
/usr/libexec/PlistBuddy -c "Add :signingStyle string automatic" "$EXPORT_OPTIONS"
/usr/libexec/PlistBuddy -c "Add :distributionBundleIdentifier string $BUNDLE_ID" "$EXPORT_OPTIONS"
/usr/libexec/PlistBuddy -c "Add :manageAppVersionAndBuildNumber bool false" "$EXPORT_OPTIONS"
/usr/libexec/PlistBuddy -c "Add :uploadSymbols bool true" "$EXPORT_OPTIONS"

typeset -a authentication_args
authentication_args=(
  -authenticationKeyPath "$KEY_PATH"
  -authenticationKeyID "$KEY_ID"
  -authenticationKeyIssuerID "$ISSUER_ID"
)

print -r -- "开始生成签名 Archive：$MARKETING_VERSION ($BUILD_NUMBER)"
xcodebuild archive \
  -project "$PROJECT_PATH" \
  -scheme SubStoreNative \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  -hideShellScriptEnvironment \
  "${authentication_args[@]}" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGN_STYLE=Automatic \
  CODE_SIGN_ENTITLEMENTS="$ENTITLEMENTS_PATH"

readonly APP_RELATIVE_PATH="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:ApplicationPath' "$ARCHIVE_PATH/Info.plist")"
readonly ARCHIVED_APP="$ARCHIVE_PATH/Products/$APP_RELATIVE_PATH"
[[ -d "$ARCHIVED_APP" ]] || {
  print -r -- "Archive 缺少应用产物：$ARCHIVED_APP" >&2
  exit 1
}
[[ -f "$ARCHIVED_APP/PrivacyInfo.xcprivacy" ]] || {
  print -r -- "Archive 缺少 PrivacyInfo.xcprivacy。" >&2
  exit 1
}
codesign --verify --deep --strict "$ARCHIVED_APP"
readonly ARCHIVED_ENTITLEMENTS="$OUTPUT_ROOT/archived-entitlements.plist"
codesign -d --xml --entitlements - "$ARCHIVED_APP" \
  > "$ARCHIVED_ENTITLEMENTS" 2> /dev/null
plutil -lint "$ARCHIVED_ENTITLEMENTS" > /dev/null

readonly ARCHIVED_APPLICATION_ID="$(/usr/libexec/PlistBuddy \
  -c 'Print :application-identifier' "$ARCHIVED_ENTITLEMENTS")"
readonly ARCHIVED_TEAM_ID="$(/usr/libexec/PlistBuddy \
  -c 'Print :com.apple.developer.team-identifier' "$ARCHIVED_ENTITLEMENTS")"
[[ "$ARCHIVED_APPLICATION_ID" == "$TEAM_ID.$BUNDLE_ID" && \
   "$ARCHIVED_TEAM_ID" == "$TEAM_ID" ]] || {
  print -r -- "Archive 的应用标识或 Team entitlement 与发布参数不一致。" >&2
  exit 1
}

for expected_domain in "${validated_associated_domains[@]}"; do
  if ! /usr/libexec/PlistBuddy \
      -c 'Print :com.apple.developer.associated-domains' "$ARCHIVED_ENTITLEMENTS" \
      | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' \
      | grep -Fqx -- "$expected_domain"; then
    print -r -- "Archive 缺少 Associated Domain entitlement：$expected_domain" >&2
    exit 1
  fi
done
print -r -- "✓ Archive 签名、隐私清单与 Associated Domains 有效"

xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_PATH" \
  -exportOptionsPlist "$EXPORT_OPTIONS" \
  -allowProvisioningUpdates \
  "${authentication_args[@]}"

readonly IPA_PATH="$(find "$EXPORT_PATH" -maxdepth 1 -type f -name '*.ipa' -print -quit)"
[[ -n "$IPA_PATH" && -f "$IPA_PATH" ]] || {
  print -r -- "导出完成但未找到 IPA。" >&2
  exit 1
}

xcrun altool --validate-app -f "$IPA_PATH" \
  --api-key "$KEY_ID" \
  --api-issuer "$ISSUER_ID" \
  --p8-file-path "$KEY_PATH" \
  --output-format json | tee "$OUTPUT_ROOT/validation.json"
print -r -- "✓ App Store Connect 验证通过"

xcrun altool --upload-app -f "$IPA_PATH" \
  --api-key "$KEY_ID" \
  --api-issuer "$ISSUER_ID" \
  --p8-file-path "$KEY_PATH" \
  --output-format json \
  --show-progress | tee "$OUTPUT_ROOT/upload.json"

print -r -- "✓ TestFlight 上传已提交"
print -r -- "发布产物：$OUTPUT_ROOT"
print -r -- "下一步：在 App Store Connect 等待处理完成，再邀请内部测试并执行 iPhone／iPad 真机验收。"
