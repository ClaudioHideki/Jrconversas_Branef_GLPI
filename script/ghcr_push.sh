#!/usr/bin/env bash
# Only the publish job invokes this script, after validating the local image.
set -euo pipefail
ref="ghcr.io/${IMAGE:?}:sha-${SOURCE_SHA:?}"
log="${RUNNER_TEMP:?}/push.log"
trap 'rm -f "$log"' EXIT
for delay in 0 12 45; do
  sleep "$delay"
  # Never overwrite a tag, even if a failed attempt actually published it.
  python3 script/ghcr_tag_absent.py "$IMAGE" "$SOURCE_SHA"
  if docker push "$ref" 2>&1 | tee "$log"; then
    exit 0
  fi
  if [[ $delay == 45 ]] || ! tail -n 1 "$log" | grep -Eiq '^unknown blob[[:space:]]*$'; then
    exit 1
  fi
  echo "GHCR reported an unknown blob. Rechecking tag absence before retrying this same image."
done
