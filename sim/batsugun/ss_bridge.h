// SPDX-License-Identifier: GPL-3.0-or-later
// tb_batsugun.cpp's save states through the Pocket's side, inside ss_trials.h's
// chain of kinds (its copy, reap, put, log_frames and the rest).
                    } else if (kind[0] == 'b') {
                        // ---- in a copy: the Pocket, and what it does
                        Pocket* P = nullptr;
                        auto attach = [&]() { P = pocket = new Pocket(t, i * 5 + 3); plan_hold = true; };
                        auto op_done = [&]() { while (P->busy()) step(); return P->result; };
                        auto save_b = [&]() -> std::string {
                            P->start();
                            if (op_done() != 2) return "Savestate Start answers " + std::to_string(P->result);
                            put(" ok %d clocks after the board is ready,", (int)(P->t_ok - P->t_frozen));
                            P->read(); op_done();
                            return P->bad_status ? "the engine in error in the read-out" : "";
                        };
                        auto load_b = [&](const std::vector<uint16_t>& f, int words = WORDS) {
                            P->write(f, words); op_done(); P->load(); return op_done();
                        };
                        auto gone_on = [&]() -> std::string { return let_go() ? "" : "never let go"; };
                        auto keep_log = [&](const std::string& path, const Log& l) {
                            FILE* f = fopen(path.c_str(), "w"); for (auto& r : l.rows) fprintf(f, "%s\n", r.c_str()); fclose(f);
                        };
                        auto kept_log = [&](const std::string& path) {
                            Log a; FILE* f = fopen(path.c_str(), "r"); char l[256];
                            while (f && fgets(l, sizeof l, f)) { l[strcspn(l, "\n")] = 0; a.rows.push_back(l); }
                            if (f) fclose(f);
                            return a;
                        };
                        auto other_word = [&](const std::vector<uint16_t>& a) -> std::string {
                            int d = same_file(a, P->file); char b[64];
                            if (d < 0) return "";
                            snprintf(b, sizeof b, "word %05x is %04x and not %04x", d, P->file[d], a[d]); return b;
                        };
                        auto runs = [&](int frames_n) {     // the 68000's accesses in so many frames
                            uint64_t m0 = m68_cycles; int f0 = frame; while (frame < f0 + frames_n) step(); return m68_cycles - m0;
                        };
                        // the same save through the window alone: its file, and three frames after it
                        const std::string df = outdir + "/bridge_direct.bin", dl = outdir + "/bridge_direct.txt";
                        auto direct = [&](int frames_n) {
                            return reap(copy([&] {
                                plan_hold = true; put(" the window alone:");
                                pulse(t->ss_save); if (!wait_ready()) { put(" status %d", t->ss_status); return false; }
                                read_words(); dump(df, std::vector<uint32_t>(file.begin(), file.end()));
                                pulse(t->ss_go); if (!let_go()) return false;
                                keep_log(dl, log_frames(frames_n)); put(" saved"); return true;
                            }));
                        };
                        auto direct_file = [&]() { auto v = undump(df); return std::vector<uint16_t>(v.begin(), v.end()); };
                        auto sum_up = [&](std::string e) {
                            if (e.empty() && P->bad_status) e = "the engine in error";
                            if (e.empty() && P->not_dark) e = "a load's picture not black for " + std::to_string(P->not_dark) + " clocks";
                            put(" %s", e.empty() ? "all as it should be" : e.c_str()); return e.empty();
                        };

                        if (kind == "bround") {
                            good = direct(3) && reap(copy([&] {
                                attach();
                                std::string e = save_b();
                                if (e.empty()) e = gone_on();
                                if (!e.empty()) return sum_up(e);
                                std::vector<uint16_t> f = P->file; Log a = log_frames(3);
                                e = other_word(direct_file());
                                if (e.empty()) e = differs(kept_log(dl), a);
                                if (!e.empty()) return sum_up("the save against the window's: " + e);
                                n(200003 + i * 78517); P->stall = i % 2 ? 40000 : 0;
                                put(" loaded from line %d,", t->ss_vcnt);
                                if (load_b(f) != 2) return sum_up("Savestate Load answers an error");
                                e = save_b(); if (e.empty()) e = other_word(f);
                                if (e.empty()) e = gone_on();
                                if (e.empty()) e = differs(a, log_frames(3));
                                if (e.empty() && P->resets) e = "a reset";
                                return sum_up(e.empty() ? e : "the load: " + e);
                            }));
                        } else if (kind == "bwake") {
                            const std::string ref = outdir + "/bridge_wake.txt";
                            auto f = read_state(st_load);
                            if (i == 0) good = reap(copy([&] {
                                put(" the window alone:"); plan_hold = true; Log l; std::string e = load_and_log(f, l, 3); keep_log(ref, l); put(" %s", e.c_str()); return e.empty();
                            }));
                            good &= reap(copy([&] {
                                attach(); P->reset_n = false;
                                n(500000 + i * 316917);
                                put(" the Pocket's reset held (the board's %d),", t->rst);
                                bool held = t->rst;
                                P->write(f); op_done();
                                if (i % 2 == 0) { n(2500); P->reset_n = true; n(2500); }
                                P->load(); if (op_done() != 2) return sum_up("Savestate Load answers an error");
                                std::string e = gone_on();
                                Log l;
                                if (e.empty()) { l = log_frames(3); e = differs(kept_log(ref), l); }
                                put(" released %s Savestate Load,", i % 2 ? "after" : "before");
                                int r0 = P->resets; P->reset_n = true;
                                uint64_t ran = runs(4);
                                if (e.empty() && (P->resets != r0 || !held || ran < 10000)) e = "a reset, or no game";
                                put(" %llu accesses in 4 frames,", (unsigned long long)ran);
                                // and the menu's Reset Game works again
                                P->host_rst = Pocket::MS; n(200); if (e.empty() && !t->rst) e = "Reset Game does nothing after it";
                                return sum_up(e);
                            }));
                        } else if (kind == "bmenu") {
                            good = reap(copy([&] {
                                attach(); P->inmenu = true; runs(1);
                                uint64_t still = runs(4);
                                std::string e = save_b(); std::vector<uint16_t> f = P->file;
                                if (e.empty()) e = gone_on();
                                n(20000); uint64_t after = runs(3);
                                P->inmenu = false; uint64_t ran = runs(4);
                                put(" accesses under the menu before %llu, after %llu, the menu closed %llu;", (unsigned long long)still,
                                    (unsigned long long)after, (unsigned long long)ran);
                                if (e.empty() && (still || after || ran < 10000)) e = "not still, or not going on";
                                if (!e.empty()) return sum_up(e);
                                // loaded with the menu shut, and again under it
                                if (load_b(f) != 2) return sum_up("Savestate Load answers an error");
                                e = save_b(); if (e.empty()) e = other_word(f); if (e.empty()) e = gone_on();
                                Log a = log_frames(3); runs(2);
                                P->inmenu = true; runs(1);
                                if (load_b(f) != 2) return sum_up("Savestate Load under the menu answers an error");
                                if (e.empty()) e = save_b();
                                if (e.empty()) e = other_word(f);
                                P->inmenu = false;          // shut before the board has let go
                                if (e.empty()) e = gone_on();
                                if (e.empty()) e = differs(a, log_frames(3));
                                return sum_up(e);
                            }));
                        } else if (kind == "bshort") {
                            static const int cuts[] = {2048, WORDS - 2, 16, 40000};
                            const std::string at = outdir + "/bridge_at.bin", mm = outdir + "/bridge_m.bin";
                            auto watch = [&](std::vector<uint32_t>& m) { m68w = &m; as_prev = false; int f0 = frame; while (frame < f0 + st_after) step(); m68w = nullptr; };
                            const uint64_t c0 = cyc;
                            good = reap(copy([&] {
                                auto f = read_state(st_load);
                                for (int k = 0x100; k < 0x140; k++) f[k] ^= 0x5555;
                                put(" %d words:", cuts[i % 4]);
                                attach(); auto e0 = eeprom();
                                int r = load_b(f, cuts[i % 4]);
                                while (!P->resets && !t->rst) step();
                                uint64_t up = cyc - c0; while (t->rst) step(); uint64_t down = cyc - c0;
                                dump(at, {(uint32_t)up, (uint32_t)down});
                                std::vector<uint32_t> m; watch(m); dump(mm, m);
                                bool ee = e0 == eeprom();
                                put(" answered %d, reset for %llu clocks,", r, (unsigned long long)(down - up));
                                std::string e = r != 3 ? "no error" : !ee ? "the EEPROM changed" : P->resets != 1 ? "not one reset" : "";
                                if (e.empty()) e = save_b();
                                return sum_up(e);
                            }));
                            good = good && reap(copy([&] {
                                auto v = undump(at); plan_hold = true;
                                while (cyc - c0 < v[0]) step(); t->rst = 1; while (cyc - c0 < v[1]) step(); t->rst = 0;
                                std::vector<uint32_t> m; watch(m); auto M = undump(mm);
                                size_t l = std::min(m.size(), M.size()), other = 0;
                                for (size_t q = 0; q < l; q += 2) other += m[q] != M[q] || m[q + 1] != M[q + 1];
                                put(" against the reset alone: %zu and %zu accesses in %d frames, %zu other", m.size() / 2, M.size() / 2, st_after, other);
                                return m.size() > 20000 && other < l / 2 / 100;
                            }));
                        } else if (kind == "brefuse") {
                            const std::string ref = outdir + "/bridge_plain.txt";
                            good = direct(3) && reap(copy([&] { put(" nobody writing:"); plan_hold = true; n(1); keep_log(ref, log_frames(12)); put(" logged"); return true; }));
                            for (auto& r : refuse) good &= reap(copy([&] {
                                attach(); put(" %s:", r.c_str()); auto f = read_state(r.c_str());
                                n(1);
                                // the file goes in while the frames are logged: Savestate Load is asked at frame 6
                                P->write(f); std::string e; bool asked = false;
                                std::function<void()> none; Log l;
                                {
                                    cyc0 = cyc; ev_m68 = {}; ev_v25 = {}; ev_oki = {}; oki_last = ~0u; ph_last = -1; as_prev = false; v25_act_prev = false;
                                    char* buf = nullptr; size_t len = 0;
                                    after = open_memstream(&buf, &len); opsf = fopen("/dev/null", "wb"); konf = fopen("/dev/null", "wb"); after_n = 0;
                                    while (after_n < 12) { if (!asked && !P->busy() && after_n >= 6) { asked = true; P->load(); } step(); }
                                    fclose(after); after = nullptr;
                                    char* s = nullptr; for (char* q = strtok_r(buf, "\n", &s); q; q = strtok_r(nullptr, "\n", &s)) l.rows.push_back(q);
                                }
                                e = differs(kept_log(ref), l);
                                put(" answered %d, the game %s;", P->result, e.empty() ? "the same clock for clock" : e.c_str());
                                if (P->result != 3 && e.empty()) e = "no error";
                                if (!e.empty()) return sum_up(e);
                                // and a good file straight after it
                                auto g = direct_file(); int a2 = load_b(g);
                                if (a2 != 2) return sum_up("a good file after it answers " + std::to_string(a2));
                                e = save_b(); if (e.empty()) e = other_word(g); if (e.empty()) e = gone_on();
                                if (e.empty()) e = differs(kept_log(dl), log_frames(3));
                                put(" a good file after it:"); return sum_up(e);
                            }));
                            i = tr.n;
                        } else if (kind == "breset") {
                            static const char* wh[] = {"looking for the point", "parked", "reading the board out", "being read", "let go",
                                                       "asked for under it", "in the Pocket's reset, mid-read"};
                            good = direct(1) && reap(copy([&] {
                                attach(); int w = i % 7; std::string e;
                                put(" Reset Game while %s:", wh[w]);
                                if (w == 5) { P->host_rst = Pocket::MS; n(30000); }
                                int r0 = P->resets; uint64_t asked = 0;
                                auto hit = [&]() { if (w == 6) P->reset_n = false; else P->host_rst = Pocket::MS; asked = P->clk; };
                                P->start();
                                if (w == 0) { n(400); hit(); }
                                if (w == 1) { while (t->ss_state != 4 && P->busy()) step(); hit(); }
                                if (w == 2) { while (!t->ss_frozen && P->busy()) step(); n(1000 + 2600 * (i / 7 % 2)); hit(); }
                                if (op_done() != 2) return sum_up("Savestate Start answers an error");
                                P->read();
                                if (w == 3 || w == 6) { n(900000); hit(); }
                                op_done();
                                if (w == 4) { while (t->ss_state != 7 && t->ss_state != 8 && t->ss_frozen) step(); hit(); }
                                std::vector<uint16_t> f = P->file;
                                if (w != 5) e = other_word(direct_file());
                                bool held = P->resets == r0 && !t->rst;
                                if (e.empty()) e = gone_on();
                                if (e.empty() && w == 5) {
                                    // the board as it came out of its reset: loads as any other
                                    uint64_t ran = runs(6); if (ran < 10000) return sum_up("no game after it");
                                    if (load_b(f) != 2) return sum_up("its file does not load");
                                    e = save_b(); if (e.empty()) e = other_word(f); return sum_up(e);
                                }
                                uint64_t lg = P->clk;
                                std::vector<uint32_t> m; m68w = &m; as_prev = false;
                                for (int k = 0; k < 400000 && P->resets == r0; k++) step();
                                if (e.empty() && (!held || P->resets != r0 + 1)) e = "the reset came in the save, or never";
                                put(" given %d clocks after the let-go,", (int)(P->rst_up - lg));
                                if (w == 6) { n(3200000);    // (two frames' clocks: a board in reset draws none)
                                    if (e.empty() && !t->rst) e = "not held in the Pocket's reset"; P->reset_n = true; }
                                n(4); while (t->rst) step(); m.clear(); n(60000); m68w = nullptr;
                                bool vec = m.size() > 8;
                                for (int k = 0; vec && k < 4; k++) vec = (m[2 * k] & 0xffffff) == (uint32_t)(2 * k) && m[2 * k + 1] >> 16 == sdram.read_word(0, k);
                                uint64_t ran = runs(30);
                                put(" its vectors %s, %llu accesses in 30 frames,", vec ? "right" : "WRONG", (unsigned long long)ran);
                                if (e.empty() && (!vec || ran < 100000 || P->resets != r0 + 1)) e = "the game does not start again";
                                if (e.empty()) e = save_b();
                                return sum_up(e);
                            }));
                        } else if (kind == "bstop") {
                            static const char* wh[] = {"1,000 pairs read and no more", "no read at all", "half a file and no Savestate Load",
                                "Savestate Start in the middle of a file", "a second file over half of one", "Savestate Load and no file",
                                "a file whose YM2151 phase never comes round", "Savestate Start in the Pocket's reset"};
                            good = reap(copy([&] {
                                attach(); int w = i % 8; auto f = read_state(st_load); std::string e;
                                put(" %s:", wh[w]);
                                auto expect = [&](int want, const char* what) { int r = op_done(); put(" %s %d,", what, r); if (e.empty() && r != want) e = std::string(what) + " not " + std::to_string(want); };
                                auto again = [&](bool restarts) {   // the game on its way, and a load as good as ever
                                    uint64_t ran = runs(8); put(" %d resets, %llu accesses in 8 frames;", P->resets, (unsigned long long)ran);
                                    if (e.empty() && (P->resets != restarts || ran < 10000)) e = "not going on as it should";
                                    P->write(f); op_done(); P->load(); expect(2, "a load after it");
                                    if (e.empty()) e = save_b();
                                    if (e.empty()) e = other_word(f);
                                };
                                if (w <= 1) {
                                    P->start(); expect(2, "Start"); if (w == 0) { P->read(2000); op_done(); }
                                    uint64_t c0 = P->clk; while (t->ss_frozen && P->clk - c0 < 600000000) step();
                                    put(" goes on after %.2f s,", (P->clk - c0) / 94.5e6);
                                    if (t->ss_frozen) e = "never let go";
                                    again(false);
                                } else if (w == 2) {
                                    P->write(f, WORDS / 2); op_done(); uint64_t c0 = P->clk;
                                    while (!P->resets && P->clk - c0 < 600000000) step();
                                    put(" given up after %.2f s,", (P->clk - c0) / 94.5e6); while (t->rst) step();
                                    P->load(); expect(3, "a late Load"); again(true);
                                } else if (w == 3) {
                                    P->write(f, WORDS / 2); op_done(); P->start(); expect(3, "Start");
                                    // the rest of it
                                    P->op = Pocket::WRITE; P->a = WORDS / 2; P->end = WORDS; P->pt = 0; P->chunk = WORDS / 2 + Pocket::CHUNK;
                                    op_done(); P->load(); expect(2, "Load"); if (e.empty()) e = save_b(); if (e.empty()) e = other_word(f); if (e.empty()) e = gone_on();
                                    again(false);
                                } else if (w == 4) {
                                    P->write(f, WORDS / 2); op_done(); P->write(f); op_done(); P->load(); expect(3, "Load"); again(true);
                                } else if (w == 5) {
                                    P->load(); expect(3, "Load"); again(false);
                                } else if (w == 6) {
                                    auto g = f; g[0x2a] = 0x7f; P->write(g); op_done(); P->load(); expect(3, "Load"); again(true);
                                } else {
                                    P->reset_n = false; n(1000); P->start(); expect(3, "Start"); P->reset_n = true; again(true);
                                }
                                return sum_up(e);
                            }));
                        } else { fprintf(stderr, "no such trials: %s\n", kind.c_str()); return 2; }
