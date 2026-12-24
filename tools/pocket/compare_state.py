#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Two runs of the board harness from a save state's let-go, side by side.

  compare_state.py <saving run's folder> <loaded run's folder> <the state>

after.csv, a line a frame: the 68000's bus cycles, the V25's bus accesses, the
OKI's output and the picture, each summed with the clocks from the let-go. All
have to be the same. The YM2151 is put back from its registers, so a note held
across the load starts again: ops.bin has every operator's output, a phi1
cycle each, and kons.bin the key-ons. A note starts off to on: the games write
on over on at every tick, which starts nothing. It attacks from the level the
last one left, so the first after the load may reach full level some envelope
ticks apart in the two runs and decay that much out of step, a percent or two
of its level; the second starts from the same. So an operator may differ until
its channel's second note, and for as long after as the slowest operator takes
to attack from silence, by the state's registers, or 9 ms if that is longer,
as a note can bring a patch of its own. From there to the end they have to be
the same. A load with the chip's phases or its free-running counters wrong
never is.
The operator out in timing slot s is channel s + 3's.
"""
import array
import sys

CLK_MS = 94500.0
PHI1 = 56                       # clocks of 94.5 MHz a phi1 cycle
TICK = 96 * PHI1 / CLK_MS       # ms: the envelopes' clock, every third sample


def attack(state, c):
    """ms for channel c's slowest operator from silence to full, by the YM2151's
    registers in the state (a byte a word from byte 0x600)"""
    reg = lambda a: state[0x600 + 2 * a + 1]
    slowest = 9.0
    for op in range(4):
        v = reg(0x80 + 8 * op + c)
        if not v & 0x1f:
            continue
        rate = min(63, 2 * (v & 0x1f) + ((reg(0x28 + c) >> 2) >> (3 - (v >> 6))))
        shift = max(0, 11 - (rate >> 2))
        step = (4 + (rate & 3)) / 8 * (1 << max(0, (rate >> 2) - 11))
        level, ticks, owed = 1023, 0, 0.0
        while level > 0 and rate < 62:
            ticks += 1 << shift
            owed += step
            n, owed = int(owed), owed % 1
            for _ in range(n):
                level = max(0, level + (~level >> 4))
        slowest = max(slowest, ticks * TICK)
    return slowest


def rows(d):
    return [l.strip().split(",") for l in open(d + "/after.csv") if l.count(",") == 8]


def load(path, code):
    a = array.array(code)
    with open(path, "rb") as f:
        a.frombytes(f.read())
    return a


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    a, b, sta = sys.argv[1:]
    with open(sta, "rb") as f:
        state = f.read()
    ra, rb = rows(a), rows(b)
    ok = len(ra) == len(rb) and len(ra) > 0
    n = min(len(ra), len(rb))
    print(f"  {n} frames of {len(ra)} and {len(rb)}")
    for name, cols in (("clock", (1,)), ("68000", (2, 3)), ("V25", (4, 5)), ("OKI", (6, 7)), ("picture", (8,))):
        d = next((i for i in range(n) if any(ra[i][c] != rb[i][c] for c in cols)), None)
        total = sum(int(r[cols[0]]) for r in ra) if len(cols) == 2 else len(set(r[cols[0]] for r in ra))
        what = f"{total} events" if len(cols) == 2 else f"{total} different"
        print(f"  {name:<8} " + ("the same" if d is None else f"DIFFERS from frame {d + 1}") + f"  ({what})")
        ok &= d is None

    oa, ob = load(a + "/ops.bin", "H"), load(b + "/ops.bin", "H")
    ka = load(a + "/kons.bin", "I")
    kb = load(b + "/kons.bin", "I")
    both = min(len(ka), len(kb))        # (one run can be the shorter, a control's)
    if ka[:both] != kb[:both] or (len(ra) == len(rb) and len(ka) != len(kb)):
        print("  key-ons  DIFFER")
        ok = False
    on, off = [[] for _ in range(8)], [False] * 8
    for i in range(0, len(ka), 2):
        c = ka[i + 1] & 7
        if not ka[i + 1] & 0x78:
            off[c] = True
        elif off[c]:
            off[c] = False
            on[c].append(ka[i] / CLK_MS)
    last, diffs = [None] * 8, 0
    m = min(len(oa), len(ob))
    ma, mb = memoryview(oa), memoryview(ob)
    step = 8192
    for i in range(0, m, step):
        if ma[i:i + step] == mb[i:i + step]:
            continue
        for j in range(i, min(i + step, m), 2):
            if oa[j] != ob[j]:
                ok = False          # the slots themselves out of step
                print("  the timing generators are out of step")
                diffs = -1
                break
            if oa[j + 1] != ob[j + 1]:
                last[(oa[j] + 3) & 7] = j // 2 * PHI1 / CLK_MS
                diffs += 1
        if diffs < 0:
            break
    sounding = sum(1 for v in oa[1::66] if v not in (0, 0x3fff))
    print(f"  FM       {diffs} of {m // 2} operator outputs differ ({sounding} of every 33rd not silent); "
          "by channel, the first two notes + an attack / the last difference (ms):")
    line = []
    for c in range(8):
        t = attack(state, c)
        f = " ".join(f"{x:.1f}" for x in on[c][:2]) + f"+{t:.0f}" if on[c] else "-"
        g = "-" if last[c] is None else f"{last[c]:.1f}"
        late = last[c] is not None and (not on[c] or last[c] > on[c][min(1, len(on[c]) - 1)] + t)
        bad = late and len(on[c]) > 1
        ok &= not bad
        line.append(f"{f}/{g}" + ("!" if bad else "?" if late else ""))
    print("           " + "  ".join(line))
    if any("?" in x for x in line):
        print("           (? no second note in these frames to judge by)")
    print("  " + ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


sys.exit(main())
