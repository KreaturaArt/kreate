#!/usr/bin/env bash
# The tour of Kreate (spec §11.6.11), as a writer takes it, without a screen: a fresh Kreate
# offers to start the kreatelings tutorial, writes it into an empty folder and opens lesson 01,
# which is solved in the editor, unsaved, and then saved; the tour goes on to lesson 02, and a
# restart offers to continue and opens lesson 02. It talks to Kreate as a script does, on its
# control socket (fizzy's docs/CONTROL.md), with curl and jq.
#
#     tests/tour.sh [zig-out/bin/kreate]
set -euo pipefail

app=$(realpath "${1:-zig-out/bin/kreate}")
work=$(mktemp -d)
pid=
finish() {
  if [ -n "$pid" ]; then kill "$pid" 2> /dev/null || true; fi
  rm -rf "$work"
}
trap finish EXIT
export SDL_VIDEO_DRIVER="${SDL_VIDEO_DRIVER:-offscreen}"
profile="$work/profile"
folder="$work/Documents"
mkdir "$profile" "$folder"
socket=$("$app" --profile "$profile" --control-path)

fail() {
  echo "tour: $*" >&2
  tail -n 40 "$work/log.txt" >&2 || true
  exit 1
}

# Starts Kreate with nothing open, until it has shown its window.
start() {
  "$app" --profile "$profile" > "$work/log.txt" 2>&1 &
  pid=$!
  for _ in $(seq 120); do
    if grep --quiet "startup: shown" "$work/log.txt"; then return; fi
    sleep 0.5
  done
  fail "Kreate didn't start"
}

stop() {
  kill "$pid"
  wait "$pid" 2> /dev/null || true
  pid=
}

# GET or POST on the socket: a path, then curl's own arguments.
ask() {
  local path=$1
  shift
  curl --silent --show-error --fail-with-body --unix-socket "$socket" "http://kreate$path" "$@"
}

call() {
  local arguments=${2:-}
  [ -n "$arguments" ] || arguments="{}"
  ask "/commands/$1" --request POST --header "Content-Type: application/json" --data "$arguments"
}

is_enabled() {
  [ "$(ask "/commands/$1" | jq --raw-output .enabled)" = true ]
}

# Waits until the tour shows lesson $1 in the state $2.
expect_lesson() {
  local lesson=
  for _ in $(seq 120); do
    lesson=$(call kreate.tutorialLesson || true)
    if [ "$(jq --raw-output '"\(.number) \(.state)"' <<< "$lesson" 2> /dev/null)" = "$1 $2" ]; then
      return
    fi
    sleep 0.5
  done
  fail "the tour shows no lesson $1 that is $2, but: $lesson"
}

# Waits until the open document is the lesson's script $1, and gives its text.
expect_open() {
  local read=
  for _ in $(seq 60); do
    read=$(call text.read 2> /dev/null || true)
    if [[ "$(jq --raw-output .path <<< "$read" 2> /dev/null)" == *"$1" ]]; then return; fi
    sleep 0.5
  done
  fail "'$1' isn't open, but: $read"
}

start
is_enabled kreate.startTutorial || fail "a fresh Kreate doesn't offer to start the tutorial"
! is_enabled kreate.continueTutorial || fail "a fresh Kreate offers to continue a tutorial"

call kreate.startTutorial "$(jq --null-input --arg folder "$folder" '{folder: $folder}')" > /dev/null
[ -f "$folder/lessons.ziggy" ] || fail "the lessons weren't written into the empty folder"
expect_lesson 1 unsolved
expect_open lessons/01_first_light.krt

# Typed, not saved: the tour checks the text in the editor.
replace=$(jq --null-input '{
  find: "\n        The lamp on the quay is lit.",
  with: "\n        | The lamp on the quay is lit."
}')
call text.replace "$replace" > /dev/null
expect_lesson 1 solved
grep --quiet "^        The lamp" "$folder/lessons/01_first_light.krt" ||
  fail "the lesson was saved before the writer saved it"
call fizzy.save > /dev/null
call kreate.nextLesson > /dev/null
expect_lesson 2 unsolved
expect_open lessons/02_the_quay.krt
stop

start
is_enabled kreate.continueTutorial || fail "a restart doesn't offer to continue the tutorial"
! is_enabled kreate.startTutorial || fail "a restart offers to start another tutorial"
call kreate.continueTutorial > /dev/null
expect_lesson 2 unsolved
expect_open lessons/02_the_quay.krt
stop
echo "tour: the tutorial starts, lesson 01 is solved in the editor, and a restart continues"
