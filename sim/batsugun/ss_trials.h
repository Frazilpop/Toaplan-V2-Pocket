// SPDX-License-Identifier: GPL-3.0-or-later
// tb_batsugun.cpp's save states tried at many moments, inside ss_state.h's
// block (its n, pulse, ready, read_words, file). The run itself never saves:
// at each moment it forks, and the copy does what the kind says, prints a line
// and ends, 0 if all was as it should be.
        {
            quiet = true;
            const int LAST = WORDS - 1;
            int done = 0, bad = 0, all = 0;
            for (auto& tr : trials) all += tr.kind == "refuse" || tr.kind == "brefuse" ? 1 : tr.n;
            std::string line;                       // the copy's report
            auto put = [&](const char* fmt, ...) {
                char b[512]; va_list ap; va_start(ap, fmt); vsnprintf(b, sizeof b, fmt, ap); va_end(ap); line += b;
            };
            // a log of N frames from here, as after.csv has it
            struct Log { std::vector<std::string> rows; };
            auto log_frames = [&](int frames_n, bool from_reset = false) {
                Log l; char* buf = nullptr; size_t len = 0;
                cyc0 = cyc; ev_m68 = {}; ev_v25 = {}; ev_oki = {}; oki_last = ~0u; ph_last = -1;
                if (!from_reset) { as_prev = false; v25_act_prev = false; }
                after = open_memstream(&buf, &len); opsf = fopen("/dev/null", "wb"); konf = fopen("/dev/null", "wb"); after_n = 0;
                while (after_n < frames_n) step();
                fclose(after); fclose(opsf); fclose(konf); after = nullptr;
                char* s = nullptr;
                for (char* r = strtok_r(buf, "\n", &s); r; r = strtok_r(nullptr, "\n", &s)) l.rows.push_back(r);
                free(buf);
                return l;
            };
            // the first frame at which two logs differ, and in what
            auto differs = [&](const Log& a, const Log& b) -> std::string {
                static const char* what[] = {"frame", "clock", "68000 count", "68000", "V25 count", "V25", "OKI count", "OKI", "picture"};
                if (a.rows.size() != b.rows.size()) return "lengths";
                for (size_t i = 0; i < a.rows.size(); i++) {
                    std::string x = a.rows[i] + ",", y = b.rows[i] + ",";
                    for (int c = 0; c < 9; c++) {
                        std::string u = x.substr(0, x.find(',')), v = y.substr(0, y.find(','));
                        if (u != v) return "frame " + std::to_string(i + 1) + ", " + what[c];
                        x.erase(0, u.size() + 1); y.erase(0, v.size() + 1);
                    }
                }
                return "";
            };
            auto write_words = [&](const std::vector<uint16_t>& f, int count) {
                for (int a = 0; a < count; a++) {
                    t->ss_addr = a; t->ss_di = f[a]; pulse(t->ss_wr); n(PACE - 1);
                    if (a == 15 && !t->ss_loading) return false;
                }
                return true;
            };
            auto wait_ready = [&]() { n(2); while (t->ss_status == 1) step(); return t->ss_status == 2; };
            auto let_go = [&]() { uint64_t c0 = cyc; while (t->ss_frozen && cyc - c0 < 4000000) step(); return !t->ss_frozen; };
            auto same_file = [&](const std::vector<uint16_t>& a, const std::vector<uint16_t>& b) {
                for (int i = 0; i < WORDS; i++) if (i != 14 && i != 15 && a[i] != b[i]) return i;
                return -1;
            };
            // a file loaded, read back, let go and logged; "" if whole
            auto load_and_log = [&](const std::vector<uint16_t>& f, Log& l, int frames_n) -> std::string {
                if (!write_words(f, WORDS)) return "the header not taken";
                pulse(t->ss_go);
                if (!wait_ready()) return "the load ends in status " + std::to_string(t->ss_status);
                pulse(t->ss_save);
                if (!wait_ready()) return "the read-back ends in status " + std::to_string(t->ss_status);
                read_words();
                int d = same_file(f, file);
                pulse(t->ss_go);
                if (!let_go()) return "never let go";
                l = log_frames(frames_n);
                if (d >= 0) { char b[64]; snprintf(b, sizeof b, "read back other at word %05x", d); return b; }
                return "";
            };
            auto reset_board = [&](int clocks, bool engine) {
                t->rst = 1; t->ss_rst = engine; n(clocks); t->rst = 0; t->ss_rst = 0;
            };
            auto eeprom = [&]() {
                std::vector<uint16_t> e;
                for (int w = 0; w < 64; w++) { t->nv_addr = w; n(2); e.push_back(t->nv_dout); }
                return e;
            };
            auto read_state = [&](const char* path) {
                std::vector<uint16_t> w(WORDS); std::vector<uint8_t> b(2 * WORDS);
                FILE* f = fopen(path, "rb");
                if (!f || fread(b.data(), 1, b.size(), f) != b.size()) { fprintf(stderr, "%s: not a state\n", path); _exit(9); }
                fclose(f);
                for (int a = 0; a < WORDS; a++) w[a] = b[2 * a] << 8 | b[2 * a + 1];
                return w;
            };
            // a copy: its files its own, its end this function's
            auto copy = [&](std::function<bool()> what) {
                fflush(nullptr);
                pid_t p = fork();
                if (p == 0) {
                    stats = fopen("/dev/null", "w");
                    trace = v25 = events = crcf = nullptr; wav.f = nullptr;
                    sd_bad = 0; sd_reads = 0;
                    bool good = what();
                    if (sd_bad) { good = false; put(" SDRAM: %llu reads WRONG, first %s", (unsigned long long)sd_bad, sd_first); }
                    line += good ? " | ok\n" : " | BAD\n";
                    (void)!write(2, line.data(), line.size());
                    _exit(good ? 0 : 1);
                }
                return p;
            };
            auto reap = [&](pid_t p) { int ws = 0; waitpid(p, &ws, 0); return WIFEXITED(ws) && WEXITSTATUS(ws) == 0; };
            // a copy's words for the parent
            const std::string tmp = outdir + "/trial.bin";
            auto dump = [&](const std::string& path, const std::vector<uint32_t>& v) { FILE* f = fopen(path.c_str(), "wb"); fwrite(v.data(), 4, v.size(), f); fclose(f); };
            auto undump = [&](const std::string& path) {
                std::vector<uint32_t> v; uint32_t w; FILE* f = fopen(path.c_str(), "rb");
                if (f) { while (fread(&w, 4, 1, f) == 1) v.push_back(w); fclose(f); }
                return v;
            };

            for (auto& tr : trials) {
                while (frame < tr.from) step();
                const std::string& kind = tr.kind;
                for (int i = 0; i < tr.n; i++) {
                    line.clear();
                    put("%s %d: frame %d line %d dot %d.%d:", kind.c_str(), i + 1, frame, t->ss_vcnt, t->ss_hcnt, t->ss_div);
                    bool good = true;
                    if (kind == "wait") {
                        good = reap(copy([&] {
                            int f0 = frame; uint64_t c0 = cyc;
                            pulse(t->ss_save);
                            bool r = wait_ready();
                            put(" status %d, %d tries, %d frames, %llu clocks, line %d", t->ss_status, t->ss_tries, frame - f0, (unsigned long long)(cyc - c0), t->ss_vcnt);
                            return r;
                        }));
                    } else if (kind == "round") {
                        good = reap(copy([&] {
                            plan_hold = true;
                            pulse(t->ss_save);
                            if (!wait_ready()) { put(" the save ends in status %d", t->ss_status); return false; }
                            put(" %d tries, line %d", t->ss_tries, t->ss_vcnt);
                            read_words();
                            std::vector<uint16_t> f = file;
                            pulse(t->ss_go);
                            if (!let_go()) { put(" never let go"); return false; }
                            Log a = log_frames(3), b;
                            n(200003 + i * 78517);          // another moment, another phase
                            put(", loaded at line %d dot %d.%d", t->ss_vcnt, t->ss_hcnt, t->ss_div);
                            std::string e = load_and_log(f, b, 3);
                            if (e.empty()) e = differs(a, b);
                            put(", %s", e.empty() ? "the same" : e.c_str());
                            return e.empty();
                        }));
                    } else if (kind == "load") {
                        if (!st_load) { fprintf(stderr, "load trials need --state-load\n"); return 2; }
                        const std::string ref = outdir + "/trial_ref.txt";
                        good = reap(copy([&] {
                            plan_hold = true;
                            Log b, a;
                            std::string e = load_and_log(read_state(st_load), b, 3);
                            if (i == 0) { FILE* f = fopen(ref.c_str(), "w"); for (auto& r : b.rows) fprintf(f, "%s\n", r.c_str()); fclose(f); }
                            else {
                                FILE* f = fopen(ref.c_str(), "r"); char l[256];
                                while (f && fgets(l, sizeof l, f)) { l[strcspn(l, "\n")] = 0; a.rows.push_back(l); }
                                if (f) fclose(f);
                                if (e.empty()) e = differs(a, b);
                            }
                            put(" %s, 68000 %s", e.empty() ? "the same" : e.c_str(), b.rows.empty() ? "-" : b.rows[0].c_str());
                            return e.empty();
                        }));
                    } else if (kind == "reset") {
                        good = reap(copy([&] {
                            reset_board(3000, false);
                            cyc0 = cyc; std::vector<uint32_t> m; m68w = &m;
                            n(60000);
                            uint32_t c = crc_add(~0u, m.data(), std::min<size_t>(m.size(), 1000) * 4);
                            // the vectors: the stack pointer and the first instruction, from the image
                            bool vec = m.size() > 8;
                            for (int k = 0; vec && k < 4; k++) vec = (m[2 * k] & 0xffffff) == (uint32_t)(2 * k) && m[2 * k + 1] >> 16 == sdram.read_word(0, k);
                            put(" %zu accesses, the first 500's sum %08x, vectors %s", m.size() / 2, c, vec ? "right" : "WRONG");
                            m68w = nullptr;
                            return vec;
                        }));
                    } else if (kind == "plain") {
                        const std::string pf = outdir + "/plain_pics.bin", wf = outdir + "/plain_v25.bin", hf = outdir + "/plain_held.bin";
                        pid_t p = copy([&] {
                            std::vector<uint32_t> pc, w; pics = &pc; v25w = &w;
                            pulse(t->ss_save);
                            while (!t->ss_frozen && t->ss_status == 1) step();
                            plan_hold = true;
                            int f0 = frame; uint32_t first = pc.size();
                            if (!wait_ready()) { put(" the save ends in status %d", t->ss_status); return false; }
                            uint64_t c0 = cyc;
                            read_words();
                            pulse(t->ss_go);
                            if (!let_go()) { put(" never let go"); return false; }
                            uint32_t held = frame - f0;
                            put(" held %u frames at %d clocks a word (%.2f s)", held, PACE, (cyc - c0) / 94.5e6);
                            plan_hold = false; plan_lost += held;
                            while ((int)pc.size() < (int)(first + held) + st_after) step();
                            dump(pf, pc); dump(wf, w); dump(hf, {first, held});
                            return true;
                        });
                        std::vector<uint32_t> pc, w; pics = &pc; v25w = &w;
                        // (the run itself goes on: a plain trial is its kind's last)
                        while ((int)pc.size() < st_after + 3) step();
                        pics = v25w = nullptr;
                        good = reap(p);
                        std::vector<uint32_t> sp = undump(pf), sw = undump(wf), h = undump(hf);
                        if (good && h.size() == 2) {
                            uint32_t first = h[0], held = h[1], still_bad = 0, diff = 0; int from = -1;
                            for (uint32_t k = first; k < first + held; k++) still_bad += sp[k] != pc[first];
                            for (uint32_t k = 0; k + held < sp.size() && k < pc.size(); k++)
                                if (sp[k < first ? k : k + held] != pc[k]) { diff++; if (from < 0) from = k; }
                            std::set<uint32_t> kinds(pc.begin(), pc.end());
                            say("plain %d: %u still pictures, %u not the plain run's next one; then %zu pictures (%zu different), %u other than the plain run's%s\n",
                                i + 1, held, still_bad, sp.size() - held, kinds.size(), diff, diff ? (" from " + std::to_string(from)).c_str() : "");
                            // the V25's bytes, address by address
                            std::map<uint32_t, std::vector<uint8_t>> A, B;
                            for (uint32_t x : w) A[x >> 8].push_back(x);
                            for (uint32_t x : sw) B[x >> 8].push_back(x);
                            int other = 0; std::string which;
                            for (auto& [ad, v] : A) {
                                auto& u = B[ad]; size_t m = std::min(v.size(), u.size()), k = 0;
                                while (k < m && v[k] == u[k]) k++;
                                if (k < m) { char b[48]; snprintf(b, sizeof b, " %05x(%zu of %zu)", ad, k, m); if (other++ < 12) which += b; }
                            }
                            bool order = true; for (size_t k = 0; k < std::min(w.size(), sw.size()); k++) if (w[k] != sw[k]) { order = false; break; }
                            say("plain %d: the V25's writes, %zu and %zu to %zu addresses: %s; %d addresses with other bytes%s\n", i + 1, w.size(), sw.size(), A.size(),
                                order ? "one order" : "another order among them", other, which.c_str());
                            good = !still_bad && !diff;
                        } else good = false;
                        if (!good) say("plain %d BAD\n", i + 1);
                    } else if (kind == "refuse") {
                        // the good header, as the board gives it
                        const std::string cf = outdir + "/refuse_ref.txt";
                        auto keep = [&](const Log& l) { FILE* f = fopen(cf.c_str(), "w"); for (auto& r : l.rows) fprintf(f, "%s\n", r.c_str()); fclose(f); };
                        auto kept = [&]() { Log a; FILE* f = fopen(cf.c_str(), "r"); char l[256]; while (f && fgets(l, sizeof l, f)) { l[strcspn(l, "\n")] = 0; a.rows.push_back(l); } if (f) fclose(f); return a; };
                        const std::string own = outdir + "/refuse_own.sta";
                        good &= reap(copy([&] { put(" nobody writing"); plan_hold = true; n(1); keep(log_frames(st_after)); return true; }));
                        good &= reap(copy([&] {
                            put(" its own save, for its header"); pulse(t->ss_save);
                            if (!wait_ready()) return false;
                            read_words(); FILE* f = fopen(own.c_str(), "wb");
                            for (uint16_t w : file) { uint8_t b[2] = {(uint8_t)(w >> 8), (uint8_t)w}; fwrite(b, 1, 2, f); }
                            fclose(f); return true;
                        }));
                        struct Case { std::string name; std::vector<uint16_t> f; };
                        std::vector<Case> cases;
                        for (auto& r : refuse) cases.push_back({r, read_state(r.c_str())});
                        static const char* hw[] = {"magic", "magic", "version", "board", "size", "size", "length", "length", "sum", "sum", "zero", "zero"};
                        for (int w = 0; w < 12; w++) { Case c = {std::string(hw[w]) + " wrong (word " + std::to_string(w) + ")", read_state(own.c_str())}; c.f[w] ^= w < 6 ? 1 : 0x8000; cases.push_back(c); }
                        for (auto& c : cases) {
                            good &= reap(copy([&] {
                                plan_hold = true; put(" %s:", c.name.c_str());
                                // written while the frames are logged: a word each PACE clocks from within step's log
                                int a = 0, wait = 0; bool took = false;
                                n(1);
                                cyc0 = cyc; ev_m68 = {}; ev_v25 = {}; ev_oki = {}; oki_last = ~0u; ph_last = -1; as_prev = false; v25_act_prev = false;
                                char* buf = nullptr; size_t len = 0;
                                after = open_memstream(&buf, &len); opsf = fopen("/dev/null", "wb"); konf = fopen("/dev/null", "wb"); after_n = 0;
                                while (after_n < st_after) {
                                    t->ss_wr = 0; t->ss_go = 0;
                                    if (a < WORDS && wait-- == 0) { t->ss_addr = a; t->ss_di = c.f[a]; t->ss_wr = 1; a++; wait = PACE - 1; if (a == WORDS) wait = 100; }
                                    else if (a == WORDS && wait-- == 0) t->ss_go = 1;
                                    step(); took |= t->ss_loading || t->ss_status != 0;
                                }
                                fclose(after); after = nullptr;
                                Log l; char* s = nullptr;
                                for (char* r = strtok_r(buf, "\n", &s); r; r = strtok_r(nullptr, "\n", &s)) l.rows.push_back(r);
                                std::string d = differs(kept(), l);
                                bool ref = t->ss_refused, all_in = a == WORDS;
                                // and the board can still save
                                pulse(t->ss_save); bool sv = wait_ready();
                                put(" %s, %s, the whole file %s, the game %s; a save after it %s", ref ? "refused" : "NOT REFUSED", took ? "THE BOARD STOPPED" : "never stopped",
                                    all_in ? "written" : "NOT WRITTEN", d.empty() ? "the same clock for clock" : ("DIFFERS from " + d).c_str(), sv ? "is ok" : "FAILS");
                                return ref && !took && all_in && d.empty() && sv;
                            }));
                        }
                        i = tr.n;       // once
                    } else if (kind == "cut") {
                        // both held in reset as long, from the same clock
                        static const int cuts[] = {0x17fff, 0x9000, 1024, 1000, 16};
                        int cw = cuts[i % 5];
                        const uint64_t at = cyc + (uint64_t)cw * PACE + 1000;
                        auto go_on = [&](std::vector<uint32_t>& m, std::vector<uint32_t>& pc, bool eng) {
                            while (cyc < at) step();
                            reset_board(65535, eng);
                            m68w = &m; pics = &pc; as_prev = false;
                            while ((int)pc.size() < st_after) step();
                            m68w = pics = nullptr;
                        };
                        good = reap(copy([&] {
                            std::vector<uint32_t> m, pc; put(" the reset alone"); plan_hold = true;
                            go_on(m, pc, false); auto e = eeprom(); for (auto x : e) pc.push_back(x);
                            dump(outdir + "/cut_m.bin", m); dump(outdir + "/cut_p.bin", pc); return true;
                        }));
                        good &= reap(copy([&] {
                            plan_hold = true;
                            auto f = st_load ? read_state(st_load) : file;
                            for (int k = 0x100; k < 0x140; k++) f[k] ^= 0x5555;     // an EEPROM not the board's
                            put(" cut at word %05x:", cw);
                            if (!write_words(f, cw)) { put(" the header not taken"); return false; }
                            bool stopped = t->ss_loading;
                            std::vector<uint32_t> m, pc; go_on(m, pc, true); auto e = eeprom(); for (auto x : e) pc.push_back(x);
                            auto M = undump(outdir + "/cut_m.bin"), P = undump(outdir + "/cut_p.bin");
                            size_t k = 0, l = std::min(m.size(), M.size()); while (k < l && m[k] == M[k]) k++;
                            size_t other = 0; for (size_t q = 0; q < l; q += 2) other += m[q] != M[q] || m[q + 1] != M[q + 1];
                            bool ee = std::equal(P.end() - 64, P.end(), pc.end() - 64);
                            // the video RAM is not reset: until the game has cleared it the two show what each had
                            int last = 0; for (int q = 0; q < st_after; q++) if (pc[q] != P[q]) last = q + 1;
                            std::set<uint32_t> kinds(P.begin(), P.begin() + st_after);
                            pulse(t->ss_save); bool sv = wait_ready();
                            put(" stopped %d, after the reset %zu of %zu 68000 accesses other%s, %zu and %zu in all; the pictures the same from frame %d of %d (%zu different, the last %08x), the EEPROM %s, a save after it %s", stopped, other, l / 2,
                                [&] { char b[48] = ""; if (k < l) snprintf(b, sizeof b, " (from %06x)", M[k & ~1] & 0xffffff); return std::string(b); }().c_str(), m.size() / 2, M.size() / 2,
                                last + 1, st_after, kinds.size(), pc[st_after - 1], ee ? "untouched" : "CHANGED", sv ? "ok" : "FAILS");
                            ppm(("cut_" + std::to_string(i + 1) + ".ppm").c_str());
                            return stopped && last < st_after - 20 && ee && sv;
                        }));
                    } else if (kind == "eeprom") {
                        good = reap(copy([&] {
                            plan_hold = true;
                            auto f = read_state(st_load);
                            std::vector<uint16_t> want(f.begin() + 0x100, f.begin() + 0x140);
                            // another save's words, through the save slot's port
                            for (int w = 0; w < 64; w++) { t->nv_addr = w; t->nv_din = want[w] ^ (0x1111 * (1 + (w + i) % 15)); t->nv_we = 1; n(1); }
                            t->nv_we = 0; n(4);
                            auto e = eeprom(); int other = 0; for (int w = 0; w < 64; w++) other += e[w] != want[w];
                            put(" %d of 64 words other than the file's, dirty %d;", other, t->nv_dirty);
                            Log l; std::string r = load_and_log(f, l, 3);
                            e = eeprom(); int left = 0; for (int w = 0; w < 64; w++) left += e[w] != want[w];
                            put(" loaded%s: %d other, dirty %d", r.empty() ? "" : (" (" + r + ")").c_str(), left, t->nv_dirty);
                            return other == 64 && !left && t->nv_dirty && r.empty();
                        }));
                    } else if (kind == "resave") {
                        // Reset Game in the middle of a save, the engine not reset with the board
                        static const char* wh[] = {"looking for the point", "parked", "reading the board out", "ready", "let go"};
                        good = reap(copy([&] {
                            plan_hold = true; int w = i % 5;
                            pulse(t->ss_save);
                            if (w == 0) n(100000);
                            if (w >= 1) while (t->ss_state != 4) step();      // E_WIN
                            if (w >= 2) { while (!t->ss_frozen) step(); n(1000 + 1300 * (i / 5 % 5)); }
                            if (w >= 3) wait_ready();
                            if (w == 4) { pulse(t->ss_go); n(2000); }
                            put(" reset while %s (engine's state %d),", wh[w], t->ss_state);
                            reset_board(3000, false);
                            wait_ready(); int st1 = t->ss_status;
                            if (st1 == 2) { read_words(); pulse(t->ss_go); }
                            bool go = let_go();
                            uint64_t m0 = m68_cycles; std::vector<uint32_t> pc; pics = &pc;
                            while (pc.size() < 30) step();
                            pics = nullptr;
                            uint64_t ran = m68_cycles - m0;
                            pulse(t->ss_save); bool sv = wait_ready();
                            put(" then status %d, %s; %llu 68000 accesses in 30 frames, the last picture %08x; a save after it %s", st1, go ? "let go" : "NEVER LET GO",
                                (unsigned long long)ran, pc.back(), sv ? "ok" : "FAILS");
                            return go && ran > 100000 && sv;
                        }));
#include "ss_bridge.h"
                    } else { fprintf(stderr, "no such trials: %s\n", kind.c_str()); return 2; }
                    bad += !good; done++;
                    say("%d of %d, %d bad\n", done, all, bad);
                    n(tr.step);
                }
            }
            say("trials: %d, %d bad; the run itself read the SDRAM %llu times, %llu wrong\n", done, bad, (unsigned long long)sd_reads, (unsigned long long)sd_bad);
        }
