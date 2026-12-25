// SPDX-License-Identifier: GPL-3.0-or-later
// tb_batsugun.cpp's save states, inside main(): the board's window driven a
// word every --pace clocks (38, its fastest), and the log from the let-go that
// tools/pocket/compare_state.py sets side by side. Then the trials (ss_trials.h).
    {
        const int WORDS = 0x18000, PACE = st_pace;
        auto n = [&](int c) { while (c--) step(); };
        auto pulse = [&](auto& p) { p = 1; step(); p = 0; };
        auto say = [&](const char* fmt, ...) {
            va_list ap; va_start(ap, fmt); vfprintf(stderr, fmt, ap); va_end(ap); fflush(stderr);
        };
        auto ppm = [&](const char* name) {
            FILE* f = fopen((outdir + "/" + name).c_str(), "wb");
            fprintf(f, "P6\n320 240\n255\n"); fwrite(img.data(), 1, img.size(), f); fclose(f);
        };
        auto where = [&]() { say("line %d dot %d.%d", t->ss_vcnt, t->ss_hcnt, t->ss_div); };
        // busy until ok (2) or an error (3)
        auto ready = [&](const char* what) {
            uint64_t c0 = cyc; int f0 = frame;
            n(2);
            while (t->ss_status == 1) step();
            say("state: %s: status %d after %llu clocks, %d frames, %d tries, ", what, t->ss_status,
                (unsigned long long)(cyc - c0), frame - f0, t->ss_tries);
            where(); say("\n");
            return t->ss_status == 2;
        };
        std::vector<uint16_t> file(WORDS);
        auto read_words = [&]() {
            for (int a = 0; a < WORDS; a++) {
                t->ss_addr = a; pulse(t->ss_rd); n(PACE - 1);
                file[a] = t->ss_do;
            }
        };
        auto read_out = [&](const char* path) {
            read_words();
            FILE* f = fopen(path, "wb");
            for (uint16_t w : file) { uint8_t b[2] = {(uint8_t)(w >> 8), (uint8_t)w}; fwrite(b, 1, 2, f); }
            fclose(f);
            if (t->ss_status != 2) say("state: status %d after the read-out\n", t->ss_status);
        };
        struct Side { int frame; uint32_t j1, j2, j3, start, coin, service, test, dipsw; } side;
        bool ok = false;
        plan_hold = false;
        if (st_file || st_load) {
        if (st_file) {
            while (frame < st_save_at) step();
            while (t->ss_vcnt != 0) step();
            pulse(t->ss_save);
            // the inputs stand still with the board, from the frame it froze in
            uint64_t c0 = cyc;
            while (!t->ss_frozen && t->ss_status == 1) step();
            plan_hold = true;
            side = {frame, t->joy1_n, t->joy2_n, t->joy3_n, t->start_n, t->coin_n, t->service_n, t->test_n, t->dipsw};
            say("state: frozen in frame %d after %llu clocks, V25 %s, OKI %x, ", frame, (unsigned long long)(cyc - c0),
                t->ss_v25_isr ? "in its interrupt" : "in its program", t->ss_oki_status & 15);
            where(); say("\n");
            ppm("freeze.ppm");
            ok = ready("save");
            if (ok) {
                read_out(st_file);
                FILE* f = fopen((std::string(st_file) + ".side").c_str(), "wb");
                fwrite(&side, sizeof side, 1, f); fclose(f);
                pulse(t->ss_go);
            }
        } else {
            FILE* f = fopen(st_load, "rb");
            if (!f) { perror(st_load); return 1; }
            std::vector<uint8_t> b(2 * WORDS);
            size_t got = fread(b.data(), 1, b.size(), f);
            fclose(f);
            f = fopen((std::string(st_load) + ".side").c_str(), "rb");
            if (!f || fread(&side, sizeof side, 1, f) != 1 || got != b.size()) { fprintf(stderr, "%s: not a state\n", st_load); return 1; }
            fclose(f);
            for (int a = 0; a < WORDS; a++) file[a] = b[2 * a] << 8 | b[2 * a + 1];
            for (auto& z : st_zero) for (int a = z.first; a < z.first + z.second; a++) file[a] = 0;
            while (frame < st_load_at) step();
            n(123457);
            plan_hold = true;
            for (int a = 0; a < WORDS; a++) {
                t->ss_addr = a; t->ss_di = file[a]; pulse(t->ss_wr); n(PACE - 1);
                if (a == 15) {
                    say("state: header %s\n", t->ss_refused ? "REFUSED" : t->ss_loading ? "taken" : "NOT TAKEN");
                    if (!t->ss_loading) break;
                }
            }
            if (t->ss_loading) {
                pulse(t->ss_go);
                ok = ready("load");
                if (ok && st_resave) {
                    pulse(t->ss_save);
                    if ((ok = ready("saved again"))) { read_out(st_resave); pulse(t->ss_go); }
                }
                t->joy1_n = side.j1; t->joy2_n = side.j2; t->joy3_n = side.j3; t->start_n = side.start;
                t->coin_n = side.coin; t->service_n = side.service; t->test_n = side.test; t->dipsw = side.dipsw;
            }
        }
        if (!ok) { say("state: NOT OK\n"); return 1; }
        uint64_t c0 = cyc;
        while (t->ss_frozen) step();
        // both runs' logs count from here
        say("state: let go in frame %d after %llu clocks, ", frame, (unsigned long long)(cyc - c0)); where(); say("\n");
        if (t->ss_status != 0) say("state: status %d after the let-go\n", t->ss_status);
        plan_hold = false; plan_lost = frame - side.frame;
        if (st_load) { plan_i = 0; while (plan_i < plan.size() && plan[plan_i].frame <= side.frame) plan_i++; }
        cyc0 = cyc;
        ev_m68 = {}; ev_v25 = {}; ev_oki = {}; as_prev = false; v25_act_prev = false;
        after = fopen((outdir + "/after.csv").c_str(), "w");
        opsf = fopen((outdir + "/ops.bin").c_str(), "wb");
        konf = fopen((outdir + "/kons.bin").c_str(), "wb");
        while (after_n < st_after) {
            int was = after_n;
            step();
            if (after_n != was && (after_n == 1 || after_n == st_after)) ppm(after_n == 1 ? "first.ppm" : "last.ppm");
        }
        fclose(after); fclose(opsf); fclose(konf); after = nullptr;
        }
        if (!trials.empty()) {
#include "ss_trials.h"
        }
        frames = frame;
    }
