#!/bin/bash
# Double-click on a Mac to get Cairn ready for your own iPhone.
# Sets the app's bundle identifier, and copies the team you chose in Xcode to both Debug and Release.

ID="com.k88g.cairn"

cd "$(dirname "$0")" || exit 1
FILE="Cairn.xcodeproj/project.pbxproj"

if [ ! -f "$FILE" ]; then
  echo "Cannot find $FILE. Keep this file in the Cairn folder."
  exit 1
fi
if pgrep -x Xcode >/dev/null 2>&1; then
  echo "Xcode is open. Quit it with Command + Q, then double-click this file again."
  exit 1
fi

NEW="$(mktemp)"
sed "s/com\.example\.cairn/$ID/g" "$FILE" > "$NEW" || exit 1

TEAM="$(grep -oE 'DEVELOPMENT_TEAM = "?[A-Z0-9]{10}' "$NEW" | grep -oE '[A-Z0-9]{10}$' | head -1)"
if [ -n "$TEAM" ]; then
  sed "s/DEVELOPMENT_TEAM = \"\";/DEVELOPMENT_TEAM = $TEAM;/" "$NEW" > "$NEW.2" && mv "$NEW.2" "$NEW"
fi

# Only replace the project file if the new one is complete.
if [ "$(wc -l < "$NEW")" -ne "$(wc -l < "$FILE")" ]; then
  echo "Something went wrong. Nothing was changed."
  rm -f "$NEW"
  exit 1
fi
cat "$NEW" > "$FILE"
rm -f "$NEW"

echo
echo "Done. The app is now called:"
grep "PRODUCT_BUNDLE_IDENTIFIER" "$FILE"
echo
if [ -n "$TEAM" ]; then
  echo "Your team is set. Open Cairn.xcodeproj, choose your iPhone and press Run."
else
  echo "No team chosen yet. Open Cairn.xcodeproj, then Signing & Capabilities, click All and pick your name under Team."
fi