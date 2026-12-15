#!/usr/bin/env bash
# Publish sat-wiki.github.io from a Linux/macOS checkout or from CI.
# Build Hugo -> prune files the last build published and this one does not ->
# copy to the repo root (the branch Pages serves) -> .nojekyll -> manifest ->
# subresource-integrity check -> commit -> push.
#
# Used by .github/workflows/publish.yml, which supplies Hugo on PATH and the
# git identity; locally, point HUGO at the binary if it is not on PATH.
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
HUGO="${HUGO:-hugo}"
MESSAGE="${1:-}"

cd "$REPO"

# Never let a build commit retrigger the workflow that produced it.
if [[ "$MESSAGE" != *"[skip ci]"* ]]; then
  [ -n "$MESSAGE" ] || MESSAGE="build: publish site $(date '+%Y-%m-%d %H:%M')"
  MESSAGE="$MESSAGE [skip ci]"
fi

reserved=" src .git .build .github .gitignore .gitmodules .nojekyll .publish-manifest.txt deploy.sh deploy.ps1 README.md "

rm -rf "$REPO/.build" "$REPO/src/.build"
"$HUGO" --gc --minify --source "$REPO/src" --destination "$REPO/.build"

# Never prune the published tree against a build that did not happen.
[ -f "$REPO/.build/index.html" ] || { echo "build produced no index at $REPO/.build; aborting" >&2; exit 1; }

# Remove files a previous build published that this one no longer produces.
if [ -f .publish-manifest.txt ]; then
  while IFS= read -r rel || [ -n "$rel" ]; do
    rel="${rel%$'\r'}"
    [ -z "$rel" ] && continue
    top="${rel%%/*}"
    case "$reserved" in *" $top "*) continue ;; esac
    if [ ! -e ".build/$rel" ] && [ -e "$rel" ]; then
      rm -f "$rel"
      echo "removed stale $rel"
    fi
  done < .publish-manifest.txt
fi

cp -a .build/. .
: > .nojekyll

(cd .build && find . -type f | sed 's|^\./||' | sort) > .publish-manifest.txt

# Integrity check: any line-ending or byte rewrite between build and publish
# silently disables the site's CSS/JS in browsers, so verify every hash.
python3 - <<'PY'
import base64, hashlib, os, re, sys
bad = []
pat = re.compile(r'<(?:script|link)[^>]*integrity="sha512-([^"]+)"[^>]*>')
for root, dirs, files in os.walk('.'):
    dirs[:] = [d for d in dirs if d not in ('.git', '.build')]
    for name in files:
        if not name.endswith('.html'):
            continue
        html = open(os.path.join(root, name), encoding='utf-8').read()
        for m in pat.finditer(html):
            pm = re.search(r'(?:src|href)="?([^ ">]+)', m.group(0))
            if not pm:
                continue
            asset = pm.group(1)
            if not re.match(r'^/(css|js|lib)/', asset):
                continue
            path = asset.lstrip('/')
            if not os.path.exists(path):
                bad.append('missing ' + asset)
                continue
            digest = base64.b64encode(hashlib.sha512(open(path, 'rb').read()).digest()).decode()
            if digest != m.group(1):
                bad.append('hash mismatch ' + asset)
if bad:
    sys.exit('Subresource integrity check failed: ' + '; '.join(bad))
print('Integrity check passed.')
PY

git add -A
if [ -z "$(git status --porcelain)" ]; then
  echo "No changes to publish."
  exit 0
fi
git commit -m "$MESSAGE"

# A push can lose a race with an edit made in the browser while the build ran.
for attempt in 1 2 3; do
  if git push origin HEAD:main; then
    echo "Published."
    exit 0
  fi
  echo "push rejected (attempt $attempt); rebasing on origin/main" >&2
  git pull --rebase --autostash origin main >/dev/null 2>&1 || true
done

echo "Could not publish: origin/main kept moving." >&2
exit 1
