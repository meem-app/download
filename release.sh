#!/bin/bash
# Publish an Android build:  ./release.sh path/to/app-release.apk [notes.txt]
# Try the machinery without an app:  ./release.sh --selftest
# The phone app (com.meemapp.mobile) → meem.apk, tag v1.0.0 (or v1.0.0-b2 if that one exists),
#   the newest release, page list latest.json.
# The TV app (com.meemapp.tv) → meem-tv.apk, tag tv-v1.0.0-b8, never «latest»; the release «tv»
#   always holds the newest one, page list latest-tv.json.
set -euo pipefail
cd "$(dirname "$0")"
N=meem PRE=v JSON=latest.json
LATEST=https://github.com/meem-app/download/releases/latest/download/meem.apk
die() { echo "STOP: $*" >&2; exit 1; }

git fetch -q origin main --tags
W=$(mktemp -d)
trap 'git worktree remove --force "$W/t" 2>/dev/null || true; rm -rf "$W"' EXIT

if [ "${1:-}" = --selftest ]; then
  APK=$W/trial.apk
  head -c 3000000 /dev/urandom > "$APK"
  TAG=selftest-$(date +%s); TITLE=$TAG; CODE=0; NOTES=
else
  APK=${1:?APK path}
  [ -f "$APK" ] || die "no file $APK"
  TOOLS=$(ls -d "$HOME"/Library/Android/sdk/build-tools/* | sort -V | tail -1)
  export JAVA_HOME="${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}"
  INFO=$("$TOOLS/aapt2" dump badging "$APK")
  PKG=$(sed -n "s/^package: name='\([^']*\)'.*/\1/p" <<< "$INFO")
  CODE=$(sed -n "s/^package:.*versionCode='\([^']*\)'.*/\1/p" <<< "$INFO")
  NAME=$(sed -n "s/^package:.*versionName='\([^']*\)'.*/\1/p" <<< "$INFO")
  case $PKG in
    com.meemapp.mobile) CERT=8da1c92245f824838e00882c4ba69cbac1518c297f7ed22622dac665223a331c ;;
    com.meemapp.tv) CERT=d6186c1d91c75a565ee926c9d00c9ec39bdd31b4cac87e208c0818523de424bb
      N=meem-tv PRE=tv-v JSON=latest-tv.json
      LATEST=https://github.com/meem-app/download/releases/download/tv/meem-tv.apk ;;
    *) die "this is $PKG, not one of our apps" ;;
  esac
  grep -q application-debuggable <<< "$INFO" && die "a debug build"
  "$TOOLS/apksigner" verify --print-certs "$APK" | grep -q "$CERT" || die "not signed with our key: customers could not update"
  LAST=$(git for-each-ref --format='%(contents:subject)' "refs/tags/$PRE*" | sed -n 's/^versionCode=//p' | sort -n | tail -1)
  [ -z "$LAST" ] || [ "$CODE" -gt "$LAST" ] || die "build $CODE is not higher than the released $LAST"
  TAG=$PRE$NAME; TITLE="ميم $NAME"; [ $N = meem-tv ] && TAG=$TAG-b$CODE TITLE="ميم TV $NAME ($CODE)"
  git rev-parse -q --verify "refs/tags/$TAG" > /dev/null && TAG=$TAG-b$CODE
  NOTES=$([ -n "${2:-}" ] && cat "$2" || { [ $N = meem ] && echo "نزّل الملف meem.apk وافتحه على جوالك." || echo "نزّل الملف meem-tv.apk وثبّته على التلفزيون أو جهاز أندرويد تي في."; })
fi

git worktree add -q --detach "$W/t" origin/main
mkdir "$W/t/parts"
# Small pieces, one push each: a slow line drops one big push (HTTP 408).
split -b 6000000 "$APK" "$W/parts."
for P in "$W"/parts.*; do
  mv "$P" "$W/t/parts/$N.apk.${P##*.}"
  git -C "$W/t" add -A
  git -C "$W/t" commit -q -m "part ${P##*.}"
  for TRY in 1 2 3 4 5; do
    git -C "$W/t" push -q -f origin HEAD:refs/heads/upload && break
    [ $TRY = 5 ] && die "could not upload part ${P##*.}"
    sleep 5
  done
  echo "part ${P##*.} up"
done
echo "$(shasum -a 256 "$APK" | cut -d' ' -f1)  $N.apk" > "$W/t/$N.apk.sha256"
printf '%s\n%s\n' "$TITLE" "$NOTES" > "$W/t/notes.md"
git -C "$W/t" add -A
git -C "$W/t" commit -q -m "$TAG"
git -C "$W/t" tag -a "$TAG" -m "versionCode=$CODE"
git push origin "refs/tags/$TAG"
git push -q origin :refs/heads/upload
echo "pushed $TAG; GitHub is making the release"
[ "${1:-}" = --selftest ] && { git tag -d "$TAG" > /dev/null; echo "result: https://github.com/meem-app/download/actions"; exit 0; }

# Done only when a visitor gets this very file from the link on our page.
for _ in $(seq 1 60); do
  sleep 10
  curl -fsL "${LATEST}.sha256" -o "$W/live" 2> /dev/null || continue
  cmp -s "$W/live" "$W/t/$N.apk.sha256" || continue
  curl -fsSL "$LATEST" -o "$W/got.apk" && cmp "$W/got.apk" "$APK" || continue
  # Now our page may offer it: it reads latest.json from main.
  git pull -q --ff-only origin main
  python3 manifest.py "$TAG" $N > "$W/$JSON" && mv "$W/$JSON" $JSON
  git add $JSON && git commit -q -m "$JSON: $TAG" && git push -q origin main
  echo "LIVE: $TAG at $LATEST"; exit 0
done
die "not live yet, see https://github.com/meem-app/download/actions"
