#!/usr/bin/env bash
# Exercise publication with local stubs only. No registry or daemon access.
set -euo pipefail
export IMAGE=local/example SOURCE_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export RUNNER_TEMP="$(mktemp -d)"
trap 'rm -f "$RUNNER_TEMP/events" "$RUNNER_TEMP/push.log"; rmdir "$RUNNER_TEMP"' EXIT
python3() {
  [[ $* == "script/ghcr_tag_absent.py $IMAGE $SOURCE_SHA" ]] || exit 7
  echo check >> "$RUNNER_TEMP/events"
  [[ $CASE != occupied || $(wc -l < "$RUNNER_TEMP/events") -lt 3 ]]
}
docker() {
  [[ $* == "push ghcr.io/$IMAGE:sha-$SOURCE_SHA" ]] || exit 8
  echo send >> "$RUNNER_TEMP/events"
  if [[ $CASE == denied ]]; then echo denied; return 1; fi
  if [[ $CASE == recovered && $(wc -l < "$RUNNER_TEMP/events") -eq 4 ]]; then return 0; fi
  echo 'unknown blob' >&2
  return 1
}
sleep() { :; }
export -f python3 docker sleep
test_case() {
  export CASE=$1
  : > "$RUNNER_TEMP/events"
  rc=0
  bash script/ghcr_push.sh || rc=$?
  [[ $rc == "$2" && $(paste -sd, "$RUNNER_TEMP/events") == "$3" ]] || exit 1
}
test_case recovered 0 check,send,check,send
test_case denied 1 check,send
test_case occupied 1 check,send,check
test_case exhausted 1 check,send,check,send,check,send
echo "4 publishing cases passed"
