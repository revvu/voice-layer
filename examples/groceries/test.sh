#!/bin/sh
# Drives grocery-list the way Voice Layer runs it, by the agreement in docs/voice-layer-apps.md, "Commands that
# destroy something": a removal is held under VOICE_LAYER_CONFIRM=ask and changes nothing until it runs with "yes".
set -u
tool=$1
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
export GROCERIES_FILE="$folder/list.txt"
unset VOICE_LAYER_CONFIRM
failed=0

# expect WHAT STATUS OUTPUT ARGUMENT...: runs the tool and compares its exit status and what it prints.
expect() {
  what=$1 status=$2 output=$3; shift 3
  got=$("$tool" "$@" 2>&1); code=$?
  if [ "$code" = "$status" ] && [ "$got" = "$output" ]; then echo "ok    $what"
  else echo "FAIL  $what: wanted $status '$output', got $code '$got'"; failed=1; fi
}

expect "an empty list says so" 0 "The list is empty." show
export VOICE_LAYER_CONFIRM=ask
expect "adding runs at once" 0 "Added Milk, sourdough bread, eggs." add Milk "sourdough bread" eggs
expect "a removal is held" 10 "remove milk, eggs" remove milk eggs
expect "a held removal changed nothing" 0 "Milk
sourdough bread
eggs" show
export VOICE_LAYER_CONFIRM=yes
expect "a confirmed removal runs" 0 "Removed milk, eggs." remove milk eggs
expect "it removed only what it named" 0 "sourdough bread" show
expect "an item that is not there is refused" 1 "remove: jam is not on the list" remove "sourdough bread" jam
expect "a refused removal changed nothing" 0 "sourdough bread" show
exit $failed
