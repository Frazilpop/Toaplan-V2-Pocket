#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# A save state in the board harness: the run that saved against a fresh run
# that loaded its file, from the clock each lets go.
#
#   tools/pocket/state_test.sh <set> <frame> [--inputs FILE] [--after N]
#                              [--from CHECKPOINT] [--load-at F] [--resave]
#                              [--zero A:N,..] [--file DIR] [--out DIR]
#
# <set> is a ROM image's name in build/pocket. The saving run asks for a state
# at <frame>, reads it out and goes on N frames (default 300); the loaded run
# takes it at its frame 30 (--load-at) and runs the same N, the inputs going on
# where they stood. compare_state.py sets the two side by side.
#   --from     the saving run starts from this checkpoint (tb_batsugun --save;
#              good for the same build of the harness only)
#   --resave   the loaded board is read out again before it goes on: the file
#              has to be the one it loaded, but for the frame (bytes 1C-1F)
#   --zero     a control: N words of the file from word A (hex) loaded as 0,
#              which has to FAIL
#   --file     take the saving run of an earlier test, in this folder
# freeze.ppm in the saving run's folder is the picture it froze on.
# Needs sim/batsugun/build.sh's harness (OBJ, default build/obj_batsugun).
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
cd "$repo"
[ $# -ge 2 ] || { sed -n '3,26p' "$0"; exit 2; }
set_name=$1; frame=$2; shift 2
in=(); after=300; from=(); load_at=30; resave=0; zero=(); file=""; out=""
while [ $# -gt 0 ]; do
    case $1 in
        --inputs) in=(--inputs "$2"); shift 2 ;;
        --after) after=$2; shift 2 ;;
        --from) from=(--restore "$2"); shift 2 ;;
        --load-at) load_at=$2; shift 2 ;;
        --resave) resave=1; shift ;;
        --zero) zero=(--state-zero "$2"); shift 2 ;;
        --file) file=$2; shift 2 ;;
        --out) out=$2; shift 2 ;;
        *) echo "state_test.sh: unknown $1" >&2; exit 2 ;;
    esac
done
tb=${OBJ:-build/obj_batsugun}/tb_batsugun
rom=build/pocket/$set_name.rom
[ -x "$tb" ] && [ -f "$rom" ] || { echo "state_test.sh: need $tb and $rom" >&2; exit 1; }
out=${out:-build/state/$set_name-$frame}
mkdir -p "$out"
save=${file:-$out}/save sta=${file:-$out}/state.sta
echo "== $set_name, frame $frame${zero[1]:+, zeroed ${zero[1]}}"
if [ -z "$file" ]; then
    rm -f "$sta"
    "$tb" "$rom" 1000000 "$save" --state-save "$frame" "$sta" --after "$after" \
        ${in[@]+"${in[@]}"} ${from[@]+"${from[@]}"} > "$out/save.log" 2>&1 || true
    grep '^state:' "$out/save.log" | sed 's/^state:/  saved: /'
    [ -f "$sta" ] || { echo "  no state saved"; echo "  FAIL"; exit 1; }
fi
re=(); [ $resave = 1 ] && re=(--resave "$out/resave.sta")
rm -f "$out/resave.sta"
"$tb" "$rom" 1000000 "$out/load" --state-load "$sta" --load-at "$load_at" --after "$after" \
    ${in[@]+"${in[@]}"} ${re[@]+"${re[@]}"} ${zero[@]+"${zero[@]}"} > "$out/load.log" 2>&1 || true
grep '^state:' "$out/load.log" | sed 's/^state:/  loaded:/'
ok=1
if [ $resave = 1 ]; then
    if [ -f "$out/resave.sta" ] &&
       cmp -s <(head -c 28 "$sta") <(head -c 28 "$out/resave.sta") &&
       cmp -s <(tail -c +33 "$sta") <(tail -c +33 "$out/resave.sta"); then
        echo "  read straight back: the same file, but for the frame"
    else
        echo "  read straight back: DIFFERS"; ok=0
        [ -f "$out/resave.sta" ] && { cmp -l "$sta" "$out/resave.sta" || true; } | awk '{printf "    %05x %s %s\n", $1 - 1, $2, $3}' | head -20
    fi
fi
python3 -I tools/pocket/compare_state.py "$save" "$out/load" "$sta" || ok=0
[ $ok = 1 ] || exit 1
