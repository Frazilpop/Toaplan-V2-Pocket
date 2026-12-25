#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Save states tried at many moments, in the board harness: a run forks at each
# and the copy saves, loads or resets (sim/batsugun/ss_trials.h).
#
#   tools/pocket/state_trials.sh <set> <state> <proof>...
#
# <set> is a ROM image's name in build/pocket, <state> a file state_test.sh or
# tb_batsugun --state-save made of it: loaded first, so that the run stands
# where it was saved in two frames. The proofs:
#   round    20 saves, 3 frames apart, each file loaded again somewhere else
#   load     the state loaded at 20 moments spread over a frame's clocks
#   still    a save read out at the Pocket's pace (1,440 clocks a word, 1.5 s)
#            against the run that never saves: the picture stands still, and
#            the 120 after it are the same ones
#   refuse   other boards' and sets' files (REFUSE="FILE ..") and a header with
#            each of its words wrong: the game goes on the same
#   cut      files cut short, then the reset the Pocket's side gives, against
#            that reset alone: the same pictures in the end (CUTS=1 the worst
#            only, a file a word short)
#   reset    1,000 resets (Reset Game) over a frame, N by RESETS
#   resave   that reset in the middle of a save. Two of the ten are BAD, the
#            68000 parked: the engine leaves it to the shell to hold it off
#   wait     a save asked every 5 frames, 24 of them: how long until its point
#   eeprom   FixEight: loaded over another save's settings
#   boot     from power-on instead: a save asked every 5 frames, 1 to 300
#            (BOOT_FROM, BOOT_TO)
#   bootround ROUNDS (10) saves from power-on, ROUND_STEP clocks apart, each
#            loaded again
# Through the shell's pocket_state and a model of the Pocket's bridge at its
# fastest, a pair of words every 75 clocks of clk_74a (ss_pocket.h):
#   bround   20 saves over a frame's lines, each file against the same save's
#            through the window alone, loaded again and saved from there
#   bwake    the state as a wake brings it, in the Pocket's reset
#   bmenu    a save and a load under the Pocket's menu
#   bshort   a file cut short: an error, and the game as after a plain reset
#   brefuse  other boards' and sets' files (REFUSE), then a good one after each
#   breset   Reset Game in the middle of a save, and the Pocket's reset: held
#            off until the board has let go, then given
#   bstop    a Pocket that stops half way, or asks out of turn (the waits are
#            the real 2 and 5 s: an hour on one board)
# INPUTS=FILE holds the controls for boot and bootround (Test Mode), and for
# still, where they go on from where the state was saved.
# OUT is the folder (default build/trials), OBJ the harness.
set -uo pipefail
cd "$(dirname "$0")/../.."
[ $# -ge 3 ] || { sed -n '3,45p' "$0"; exit 2; }
set_name=$1 sta=$2; shift 2
tb=${OBJ:-build/obj_batsugun}/tb_batsugun out=${OUT:-build/trials}
in=(); [ -n "${INPUTS:-}" ] && in=(--inputs "$INPUTS")
mkdir -p "$out"
fail=0
for p in "$@"; do
    d=$out/$set_name-$p${TAG:-}
    a=(--state-load "$sta" --load-at 2 --after 0)
    case $p in
        round)  a+=(--trials round:20:4912223) ;;
        load)   a+=(--trials load:20:79231) ;;
        still)  a=(--state-load "$sta" --load-at 2 --after 120 --pace 1440 --trials plain:1:1 ${in[@]+"${in[@]}"}) ;;
        refuse) a=(--state-load "$sta" --load-at 2 --after 6 --trials refuse:1:1)
                for f in ${REFUSE:-}; do a+=(--refuse "$f"); done ;;
        cut)    a=(--state-load "$sta" --load-at 2 --after 240 --trials "cut:${CUTS:-5}:316917") ;;
        reset)  a+=(--trials "reset:${RESETS:-1000}:1583") ;;
        resave) a+=(--trials resave:10:1901111) ;;
        wait)   a+=(--trials wait:24:7922881) ;;
        eeprom) a+=(--trials eeprom:3:100003) ;;
        boot)   n=$(( (${BOOT_TO:-300} - ${BOOT_FROM:-1}) / 5 ))
                a=(${in[@]+"${in[@]}"} --trials "wait:$n:7800003:${BOOT_FROM:-1}") ;;
        bootround) a=(${in[@]+"${in[@]}"} --trials "round:${ROUNDS:-10}:${ROUND_STEP:-45000003}:${BOOT_FROM:-2}") ;;
        bround) a+=(--trials bround:20:79231) ;;
        bwake)  a+=(--trials bwake:3:316917) ;;
        bmenu)  a+=(--trials bmenu:2:700001) ;;
        bshort) a=(--state-load "$sta" --load-at 2 --after 20 --trials bshort:2:316917) ;;
        breset) a+=(--trials breset:14:116917) ;;
        bstop)  a+=(--trials bstop:8:100003) ;;
        brefuse) a+=(--trials brefuse:1:1)
                for f in ${REFUSE:-}; do a+=(--refuse "$f"); done ;;
        *) echo "state_trials.sh: unknown $p" >&2; exit 2 ;;
    esac
    "$tb" "build/pocket/$set_name.rom" 1000000 "$d" "${a[@]}" > "$d.log" 2>&1
    rc=$?
    echo "== $set_name $p: $(tail -1 "$d.log")$([ $rc = 0 ] || echo " (exit $rc)")"
    grep -E 'BAD|WRONG|OVERFLOW|^plain|^state: status' "$d.log" | cut -c1-400 | head -12
    { [ $rc = 0 ] && ! grep -Eq "BAD|OVERFLOW" "$d.log"; } || fail=1
done
exit $fail
