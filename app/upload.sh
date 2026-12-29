#!/bin/sh
# Builds the app from main and uploads it to App Store Connect. It does not send it to review.
# Needs what setup.sh needs, Local.xcconfig, and an Apple account that is signed in to Xcode.
set -eu
app=$(cd "$(dirname "$0")" && pwd)
cd "$app"

git fetch origin main
if [ -n "$(git status --porcelain)" ]; then
	echo "There are changes that are not committed. Commit or remove them first." >&2
	exit 1
fi
if [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
	echo "This is not the newest commit on main. Run: git switch main && git pull" >&2
	exit 1
fi

./setup.sh

version=$(sed -n 's/^ *MARKETING_VERSION: "\(.*\)"$/\1/p' project.yml)
build=$(sed -n 's/^ *CURRENT_PROJECT_VERSION: "\(.*\)"$/\1/p' project.yml)
# Xcode lists the archives in this folder under Window > Organizer.
archive="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)/MCBI $version ($build).xcarchive"

xcodebuild archive -project MCBI.xcodeproj -scheme MCBI -configuration Release \
	-destination 'generic/platform=iOS' -archivePath "$archive" -allowProvisioningUpdates
# Xcode's export runs rsync and fails when Homebrew's comes before the one in macOS.
PATH="/usr/bin:$PATH" xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist upload-options.plist \
	-allowProvisioningUpdates

echo "Uploaded $version ($build), built from $(git rev-parse --short HEAD)."
