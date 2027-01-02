#!/bin/sh
# Headless Release archive, sanity check, and optional TestFlight upload using an App Store Connect API Key (.p8).
# Uses cloud-managed distribution signing via xcodebuild -authenticationKey*, avoiding macOS GUI/login Keychain prompts.
set -eu

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IOS_DIR="$REPO_ROOT/ios"
ENV_FILE="${ASC_ENV_FILE:-$IOS_DIR/AppStoreConnect.local.env}"
SIGNING_CONFIG="$IOS_DIR/Signing.local.xcconfig"
SPM_CACHE="${DENDRITE_SPM_CACHE:-$HOME/Library/Caches/Dendrite/SourcePackages}"
WORK_DIR="$IOS_DIR/DerivedData/testflight"
ARCHIVE_PATH="$WORK_DIR/Dendrite.xcarchive"
EXPORT_DIR="$WORK_DIR/export"

MODE="dry-run"
MODE_SET=0

usage() {
    cat <<'EOF'
Usage: scripts/upload-testflight.sh [--dry-run | --upload]

Headlessly archives Dendrite in Release configuration, verifies the Release
binary and metadata, and optionally uploads it to TestFlight using an
App Store Connect API Key (.p8) without touching the macOS GUI/login Keychain.

Modes:
  --dry-run   (default) Validate config, build a Release archive, verify bundle ID,
              version/build number, and absence of -demo / LiveCheck strings, then exit.
  --upload    Run all checks above, then sign via App Store Connect API cloud signing
              and upload directly to TestFlight.
  -h, --help  Show this help message.

Configuration (never commit secrets):
  1. ios/Signing.local.xcconfig (gitignored):
       DEVELOPMENT_TEAM = YOURTEAMID
       DENDRITE_BUNDLE_ID = your.registered.bundle.id

  2. ios/AppStoreConnect.local.env (gitignored) or environment variables:
       ASC_KEY_ID=YOUR_KEY_ID
       ASC_ISSUER_ID=YOUR_ISSUER_UUID
       ASC_KEY_PATH=/path/to/AuthKey_YOUR_KEY_ID.p8

     Generate the .p8 key in App Store Connect -> Users and Access -> Integrations
     -> App Store Connect API (App Manager or Admin role), save it with chmod 600,
     and point ASC_KEY_PATH at it.
EOF
}

print_asc_setup_instructions() {
    cat >&2 <<EOF

Setup instructions for headless TestFlight uploads:
  1. Open App Store Connect -> Users and Access -> Integrations -> App Store Connect API.
  2. Create a Team API Key with the App Manager (or Admin) role and download AuthKey_<KEY_ID>.p8.
  3. Store the key outside the repo with restricted permissions, e.g.:
       mkdir -p ~/.appstoreconnect/private_keys
       mv ~/Downloads/AuthKey_<KEY_ID>.p8 ~/.appstoreconnect/private_keys/
       chmod 600 ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
  4. Create $ENV_FILE (gitignored) with:
       ASC_KEY_ID=<KEY_ID>
       ASC_ISSUER_ID=<ISSUER_UUID>
       ASC_KEY_PATH=$HOME/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
     (Or export ASC_KEY_ID, ASC_ISSUER_ID, and ASC_KEY_PATH in your environment.)
EOF
}

print_signing_setup_instructions() {
    cat >&2 <<EOF

Setup instructions for $SIGNING_CONFIG (gitignored):
  Create the file with your Apple Developer Team ID and registered bundle ID:
    DEVELOPMENT_TEAM = YOURTEAMID
    DENDRITE_BUNDLE_ID = your.registered.bundle.id
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
    --dry-run)
        if [ "$MODE_SET" = 1 ] && [ "$MODE" != "dry-run" ]; then
            echo "Error: cannot pass both --dry-run and --upload." >&2
            exit 2
        fi
        MODE="dry-run"
        MODE_SET=1
        ;;
    --upload)
        if [ "$MODE_SET" = 1 ] && [ "$MODE" != "upload" ]; then
            echo "Error: cannot pass both --dry-run and --upload." >&2
            exit 2
        fi
        MODE="upload"
        MODE_SET=1
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        echo "Error: unknown argument '$1'." >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
done

trim() {
    # Trim leading and trailing whitespace and trailing CR.
    printf '%s' "$1" | sed -e 's/\r$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

strip_quotes() {
    val="$1"
    case "$val" in
    \"*\")
        val="${val#\"}"
        val="${val%\"}"
        ;;
    \'*\')
        val="${val#\'}"
        val="${val%\'}"
        ;;
    esac
    printf '%s' "$val"
}

expand_tilde() {
    case "$1" in
    "~"/*) printf '%s/%s' "$HOME" "${1#~/}" ;;
    *) printf '%s' "$1" ;;
    esac
}

# Preserve any environment variables provided by the caller before loading local env file.
ENV_ASC_KEY_ID="${ASC_KEY_ID:-}"
ENV_ASC_ISSUER_ID="${ASC_ISSUER_ID:-}"
ENV_ASC_KEY_PATH="${ASC_KEY_PATH:-}"

if [ -f "$ENV_FILE" ]; then
    while IFS= read -r raw_line || [ -n "$raw_line" ]; do
        line="$(trim "$raw_line")"
        case "$line" in
        ''|\#*) continue ;;
        export\ *) line="$(trim "${line#export }")" ;;
        esac
        case "$line" in
        *=*)
            key="$(trim "${line%%=*}")"
            val="$(strip_quotes "$(trim "${line#*=}")")"
            case "$key" in
            ASC_KEY_ID)
                [ -n "$ENV_ASC_KEY_ID" ] || ASC_KEY_ID="$val"
                ;;
            ASC_ISSUER_ID)
                [ -n "$ENV_ASC_ISSUER_ID" ] || ASC_ISSUER_ID="$val"
                ;;
            ASC_KEY_PATH)
                [ -n "$ENV_ASC_KEY_PATH" ] || ASC_KEY_PATH="$val"
                ;;
            esac
            ;;
        esac
    done < "$ENV_FILE"
fi

ASC_KEY_ID="${ASC_KEY_ID:-}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-}"
ASC_KEY_PATH="${ASC_KEY_PATH:-}"

# Validate ios/Signing.local.xcconfig
if [ ! -f "$SIGNING_CONFIG" ]; then
    echo "Error: missing $SIGNING_CONFIG." >&2
    print_signing_setup_instructions
    exit 1
fi

DEVELOPMENT_TEAM=""
DENDRITE_BUNDLE_ID=""
while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    # Strip // comments and whitespace.
    line="$(printf '%s' "$raw_line" | sed -e 's|//.*$||' -e 's/\r$//')"
    line="$(trim "$line")"
    case "$line" in
    ''|\#*) continue ;;
    *=*)
        key="$(trim "${line%%=*}")"
        val="$(trim "${line#*=}")"
        case "$key" in
        DEVELOPMENT_TEAM) DEVELOPMENT_TEAM="$val" ;;
        DENDRITE_BUNDLE_ID) DENDRITE_BUNDLE_ID="$val" ;;
        esac
        ;;
    esac
done < "$SIGNING_CONFIG"

if [ -z "$DEVELOPMENT_TEAM" ]; then
    echo "Error: DEVELOPMENT_TEAM is not set in $SIGNING_CONFIG." >&2
    print_signing_setup_instructions
    exit 1
fi

if [ -z "$DENDRITE_BUNDLE_ID" ] || [ "$DENDRITE_BUNDLE_ID" = "local.dendrite.app" ]; then
    echo "Error: DENDRITE_BUNDLE_ID must be set to your registered App Store bundle ID in $SIGNING_CONFIG (not local.dendrite.app)." >&2
    print_signing_setup_instructions
    exit 1
fi

# Validate App Store Connect API Key configuration
missing_asc=""
[ -n "$ASC_KEY_ID" ] || missing_asc="${missing_asc} ASC_KEY_ID"
[ -n "$ASC_ISSUER_ID" ] || missing_asc="${missing_asc} ASC_ISSUER_ID"
[ -n "$ASC_KEY_PATH" ] || missing_asc="${missing_asc} ASC_KEY_PATH"

if [ -n "$missing_asc" ]; then
    if [ ! -f "$ENV_FILE" ]; then
        echo "Error: $ENV_FILE not found and required variable(s) unset:${missing_asc}." >&2
    else
        echo "Error: missing required App Store Connect variable(s):${missing_asc} (checked environment and $ENV_FILE)." >&2
    fi
    print_asc_setup_instructions
    exit 1
fi

ASC_KEY_PATH="$(expand_tilde "$ASC_KEY_PATH")"
if [ ! -f "$ASC_KEY_PATH" ]; then
    if [ -f "$REPO_ROOT/$ASC_KEY_PATH" ]; then
        ASC_KEY_PATH="$REPO_ROOT/$ASC_KEY_PATH"
    elif [ -f "$IOS_DIR/$ASC_KEY_PATH" ]; then
        ASC_KEY_PATH="$IOS_DIR/$ASC_KEY_PATH"
    fi
fi

if [ ! -f "$ASC_KEY_PATH" ] || [ ! -r "$ASC_KEY_PATH" ]; then
    echo "Error: App Store Connect .p8 key file is missing or unreadable." >&2
    print_asc_setup_instructions
    exit 1
fi

if ! grep -q "PRIVATE KEY" "$ASC_KEY_PATH" 2>/dev/null; then
    echo "Error: configured ASC_KEY_PATH does not appear to be a valid .p8 PEM private key." >&2
    exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "Error: xcodebuild is required on macOS to archive and upload." >&2
    exit 1
fi

echo "Config OK: Signing.local.xcconfig present, App Store Connect API key configured (mode: $MODE)."

TMP_EXPORT_PLIST=""
cleanup() {
    if [ -n "$TMP_EXPORT_PLIST" ] && [ -f "$TMP_EXPORT_PLIST" ]; then
        rm -f "$TMP_EXPORT_PLIST"
    fi
}
trap cleanup EXIT HUP INT TERM

mkdir -p "$WORK_DIR" "$SPM_CACHE"
rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR"

echo "Building Release archive (unsigned archive step; no GUI Keychain required)..."
if ! xcodebuild archive \
    -quiet \
    -project "$IOS_DIR/Dendrite.xcodeproj" \
    -scheme Dendrite \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$WORK_DIR/DerivedData" \
    -clonedSourcePackagesDirPath "$SPM_CACHE" \
    -archivePath "$ARCHIVE_PATH" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    > "$WORK_DIR/archive.log" 2>&1; then
    echo "Error: Release archive failed. Tail of $WORK_DIR/archive.log:" >&2
    tail -n 60 "$WORK_DIR/archive.log" >&2
    exit 1
fi

APP_PATH="$ARCHIVE_PATH/Products/Applications/Dendrite.app"
APP_PLIST="$APP_PATH/Info.plist"
APP_BINARY="$APP_PATH/Dendrite"

if [ ! -f "$APP_PLIST" ] || [ ! -f "$APP_BINARY" ]; then
    echo "Error: archive did not produce expected app bundle at $APP_PATH." >&2
    exit 1
fi

# Validate bundle ID, marketing version, and build number from archived Info.plist.
ACTUAL_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_PLIST" 2>/dev/null || true)"
MARKETING_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PLIST" 2>/dev/null || true)"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PLIST" 2>/dev/null || true)"

if [ "$ACTUAL_BUNDLE_ID" != "$DENDRITE_BUNDLE_ID" ]; then
    echo "Error: archived CFBundleIdentifier ('$ACTUAL_BUNDLE_ID') does not match Signing.local.xcconfig DENDRITE_BUNDLE_ID ('$DENDRITE_BUNDLE_ID')." >&2
    exit 1
fi

if [ -z "$MARKETING_VERSION" ]; then
    echo "Error: archived CFBundleShortVersionString is empty." >&2
    exit 1
fi

case "$BUILD_NUMBER" in
''|*[!0-9.]*)
    echo "Error: archived CFBundleVersion ('$BUILD_NUMBER') is not a valid build number." >&2
    exit 1
    ;;
esac

# Verify Release binary does not contain debug-only -demo or LiveCheck strings.
if strings "$APP_BINARY" | grep -E '(^|[^[:alnum:]_-])-demo($|[^[:alnum:]_-])' >/dev/null 2>&1; then
    echo "Error: Release binary contains '-demo' string; refusing to ship debug/demo code." >&2
    exit 1
fi

if strings "$APP_BINARY" | grep -F 'LiveCheck' >/dev/null 2>&1; then
    echo "Error: Release binary contains 'LiveCheck' string; refusing to ship test/debug code." >&2
    exit 1
fi

echo "Release archive sanity checks passed:"
echo "  Bundle ID: $ACTUAL_BUNDLE_ID"
echo "  Version:   $MARKETING_VERSION ($BUILD_NUMBER)"
echo "  Binary:    no '-demo' or 'LiveCheck' strings found"

if [ "$MODE" = "dry-run" ]; then
    echo "Dry run complete: archive verified at $ARCHIVE_PATH (upload skipped)."
    exit 0
fi

# Generate ExportOptions.plist for headless cloud-managed distribution signing + TestFlight upload.
TMP_EXPORT_PLIST="$(mktemp "${TMPDIR:-/tmp}/dendrite-export-options.XXXXXX.plist")"
cat > "$TMP_EXPORT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>upload</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${DEVELOPMENT_TEAM}</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
EOF

echo "Exporting and uploading to TestFlight via App Store Connect API key..."
if ! xcodebuild -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$TMP_EXPORT_PLIST" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$ASC_KEY_PATH" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
    > "$WORK_DIR/upload.log" 2>&1; then
    echo "Error: TestFlight export/upload failed. Tail of $WORK_DIR/upload.log:" >&2
    tail -n 60 "$WORK_DIR/upload.log" >&2
    exit 1
fi

echo "TestFlight upload complete for $ACTUAL_BUNDLE_ID $MARKETING_VERSION ($BUILD_NUMBER)."
