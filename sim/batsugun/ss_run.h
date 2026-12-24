// SPDX-License-Identifier: GPL-3.0-or-later
// tb_batsugun.cpp's --ss-measure and --ss-parts, inside main() (ss_parts.h).
    ss.step = [&]() { step(); };
    ss.has_oki = t->ss_board != 4;             // TP-027 has none
    auto run_to = [&](int f) { while (frame < f) ss.step(); };

    if (ssm_every) {
        FILE* f = fopen((outdir + "/ssm.csv").c_str(), "w");
        fprintf(f, "asked,taken,waited,no_park,no_point,park_clk,point_clk,v25_run,uaddr,line,pc\n");
        int next = frame + 1, worst = 0;
        bool timed = false;
        std::map<int, int> hist;
        while (frame < frames) {
            run_to(next);
            int asked = frame, np = 0, nq = 0, r;
            std::string last;
            // (the frame counted on line 240, so an ask from there waits for the next 239)
            while ((r = ss.try_freeze()) != SaveParts::OK && frame < frames) {
                (r == SaveParts::NO_PARK ? np : nq)++;
                if (r == SaveParts::NO_POINT)
                    fprintf(stderr, "frame %d: no point: of %d clocks V25 busy %d, YM %d, OKI %d, EEPROM %d\n",
                            frame, ss.why_n, ss.why_idle, ss.why_ym, ss.why_oki, ss.why_ee);
                if (np + nq >= 120) break;
            }
            int waited = np + nq;
            if (r == SaveParts::OK) {
                hist[waited]++;
                if (waited > worst) worst = waited;
                fprintf(f, "%d,%d,%d,%d,%d,%d,%d,%d,%03x,%d,%06x\n", asked, frame, waited, np, nq, ss.park_clk,
                        ss.point_clk, t->ss_v25_on, ss.uaddr, t->ss_vcnt, (unsigned)t->ss_pc);
                fflush(f);
                if (!timed && frame > frames / 2) {
                    // a bus word's clocks, region by region: each word read and written back
                    timed = true;
                    int board = t->ss_board;
                    struct R { const char* n; uint32_t a; int words; };
                    std::vector<R> rg = {{"work RAM", 0x100000, 0x2000},
                        {"shared RAM", board == 3 ? 0x280000u : board == 2 ? 0x200000u : 0x210000u, board == 2 ? 0x400 : 0x4000},
                        {"palette", 0x400000, 0x800}, {"GP9001 0", 0x300004, 0x800}};
                    if (board < 2) rg.push_back({"GP9001 1", 0x500004, 0x800});
                    if (board == 3) {
                        rg.push_back({"text VRAM", 0x500000, 0x1000}); rg.push_back({"line select", 0x502000, 0x100});
                        rg.push_back({"line scroll", 0x503000, 0x100}); rg.push_back({"text graphics", 0x600000, 0x4000});
                    }
                    for (auto& g : rg) {
                        int rmax = 0, wmax = 0; long rsum = 0, wsum = 0, bad = 0;
                        bool gp = g.n[0] == 'G';
                        for (int k = 0; k < 256; k++) {
                            uint16_t d = 0, e = 0, p = k * 7;
                            uint32_t a = gp ? g.a : g.a + 2 * (uint32_t)(k * 37 % g.words);
                            if (gp) ss.bus(true, g.a - 4, p);
                            int c = ss.bus(false, a, d); rsum += c; rmax = std::max(rmax, c);
                            if (gp) ss.bus(true, g.a - 4, p);
                            uint16_t w = d;
                            c = ss.bus(true, a, w); wsum += c; wmax = std::max(wmax, c);
                            if (gp) ss.bus(true, g.a - 4, p);
                            ss.bus(false, a, e); bad += e != d;
                        }
                        fprintf(stderr, "bus %-14s read %.1f clocks (most %d), write %.1f (most %d), %ld of 256 words back wrong\n",
                                g.n, rsum / 256.0, rmax, wsum / 256.0, wmax, bad);
                    }
                    t->ss_own = 0;
                    ss.n(2);
                }
                ss.n(20);
                ss.let_go();
            } else fprintf(f, "%d,-,%d,%d,%d\n", asked, waited, np, nq);
            next = std::max(frame, asked + ssm_every);
        }
        fclose(f);
        fprintf(stderr, "ss-measure: the longest wait %d frames;", worst);
        for (auto& h : hist) fprintf(stderr, " %d waited %d", h.second, h.first);
        fprintf(stderr, "\n");
    }

    if (ssp_list) {
        std::vector<std::string> specs;
        for (std::string s = ssp_list; !s.empty();) {
            size_t q = s.find(',');
            specs.push_back(s.substr(0, q));
            s = q == std::string::npos ? "" : s.substr(q + 1);
        }
        struct Rec { uint32_t m68, m68n, v25, v25n, snd, pic; };
        // from the let-go: keep frames, each one's sums; and the YM2151's operators
        auto run_on = [&](const std::string& name) {
            for (int k = 0; k < ssp_hold; k++) {
                int f0 = frame;
                while (frame == f0) ss.step();       // past this frame's end
            }
            ss.wait_point();
            ev_m68 = {}; ev_v25 = {}; ev_snd = {};
            as_prev = false; v25_act_prev = false;
            ss.kons.clear(); ss.ops.clear(); ss.op_clk.clear(); ss.log_ops = true; ss.ph_last = -1; ss.clk = 0;
            ss.let_go();
            if (ss.late) {
                while (ss.t->ss_v_idle) ss.step();
                t->ss_scramble = 1; ss.step(); t->ss_scramble = 0;
            }
            std::vector<Rec> rec;
            FILE* cf = crcf; crcf = tmpfile();
            for (int k = 0; k < ssp_keep; k++) {
                int f0 = frame;
                auto a = ev_m68; auto b = ev_v25; auto c = ev_snd;
                while (frame == f0) { a = ev_m68; b = ev_v25; c = ev_snd; ss.step(); }
                rec.push_back({a.c, a.n, b.c, b.n, c.c, crc_add(~0u, img.data(), img.size())});
            }
            fclose(crcf); crcf = cf;
            ss.log_ops = false;
            // and the sound board's whole state at the next clean point
            ss.delay = ss.where = 0;
            // (a control can leave the V25 where it never stands still again)
            int tries = 0;
            while (ss.try_freeze() != SaveParts::OK && ++tries < 12) ;
            bool stood = tries < 12;
            if (stood) {
                if (t->ss_v25_on) ss.bank(true);
                ss.read_state();
            }
            std::vector<uint16_t> end(ss.v25, ss.v25 + 256);
            for (int v : {ss.a_v25, ss.a_ym, ss.a_oki, ss.phase, t->ss_vcnt * 432 + t->ss_hcnt}) end.push_back(v);
            for (auto b : ss.ym) end.push_back(b);
            for (auto b : ss.oki) end.push_back(b);
            if (stood) ss.let_go(); else end.clear();
            FILE* f = fopen(name.c_str(), "wb");
            uint32_t h[3] = {(uint32_t)rec.size(), (uint32_t)ss.ops.size(), (uint32_t)ss.kons.size()};
            fwrite(h, 4, 3, f);
            fwrite(rec.data(), sizeof(Rec), rec.size(), f);
            fwrite(ss.ops.data(), 4, ss.ops.size(), f);
            fwrite(ss.op_clk.data(), 8, ss.op_clk.size(), f);
            fwrite(ss.kons.data(), sizeof(SaveParts::Kon), ss.kons.size(), f);
            uint32_t ne = end.size(); fwrite(&ne, 4, 1, f); fwrite(end.data(), 2, ne, f);
            fclose(f);
        };
        struct Run { std::vector<Rec> rec; std::vector<uint32_t> ops; std::vector<uint64_t> clk; std::vector<SaveParts::Kon> kons; std::vector<uint16_t> end; };
        auto rd = [&](const std::string& name) {
            Run r; uint32_t h[3] = {0, 0, 0};
            FILE* f = fopen(name.c_str(), "rb");
            if (!f || fread(h, 4, 3, f) != 3) { if (f) fclose(f); return r; }
            r.rec.resize(h[0]); r.ops.resize(h[1]); r.clk.resize(h[1]); r.kons.resize(h[2]);
            size_t ok = fread(r.rec.data(), sizeof(Rec), h[0], f) + fread(r.ops.data(), 4, h[1], f) +
                        fread(r.clk.data(), 8, h[1], f) + fread(r.kons.data(), sizeof(SaveParts::Kon), h[2], f);
            uint32_t ne = 0;
            if (fread(&ne, 4, 1, f) == 1) { r.end.resize(ne); ok += fread(r.end.data(), 2, ne, f); }
            (void)ok; fclose(f);
            return r;
        };
        FILE* res = fopen((outdir + "/parts.txt").c_str(), "w");
        auto say = [&](const char* fmt, ...) {
            va_list ap; va_start(ap, fmt); vfprintf(res, fmt, ap); va_end(ap);
            va_start(ap, fmt); vfprintf(stderr, fmt, ap); va_end(ap);
            fflush(res);
        };
        char ppm[512];
        int next = ssp_from ? ssp_from : frame + 1, done = 0;
        for (int pt = 0; pt < ssp_points; pt++) {
            run_to(next);
            // where in the window: at once, then anywhere in it; every third in
            // the V25's interrupt, every sixth with its request behind a mask
            ss.where = pt % 3 == 1 ? 1 : pt % 6 == 5 ? 2 : 0;
            ss.delay = pt && !ss.where ? (pt * 7919 + ssp_from * 131) % 60000 : 0;
            int waited = 0, plain_f0 = frame;
            // a run that never saves, for the order of the V25's writes
            fflush(nullptr);
            ss.vw.clear();
            pid_t plain = fork();
            if (plain == 0) {
                trace = v25 = events = nullptr; save_path = nullptr; dumps.clear();
                stats = fopen("/dev/null", "w"); crcf = nullptr; wav.f = nullptr;
                if (freopen("/dev/null", "w", stderr) == nullptr) _exit(3);
                ss.log_vw = true;
                run_to(plain_f0 + ssp_keep + 2);
                FILE* f = fopen((outdir + "/plain.bin").c_str(), "wb");
                fwrite(ss.vw.data(), 4, ss.vw.size(), f); fclose(f);
                _exit(0);
            }
            waitpid(plain, nullptr, 0);
            ss.log_vw = true;
            while (ss.try_freeze() != SaveParts::OK && ++waited < (ss.where ? 40 : 120)) ;
            if (!t->ss_frozen) {
                say("point %d: frame %d: %s in %d frames\n", pt + 1, frame,
                    ss.where == 1 ? "never in the interrupt" : ss.where == 2 ? "no request behind a mask" : "NO CLEAN POINT", waited);
                ss.log_vw = false;
                next = frame + 1;
                continue;
            }
            ss.here();
            unsigned pc = t->v25_pc;
            if (t->ss_v25_on) ss.bank(true);
            int bank_clk = ss.bank_clk;
            ss.read_state();
            int bank_now = ss.v25[0x124 / 2] & 7, gap = ss.v25[0x124 / 2] >> 3 & 31, ispr = ss.v25[0x1fc / 2] & 0xff;
            int voices = 0;
            for (int k = 0; k < 8; k++) voices += (ss.ym_kon[k] & 0x78) != 0;
            say("point %d: frame %d (waited %d) line %d dot %d.%d, V25 %s pc %05x bank %d gap %d ispr %02x tmic2 %02x timer %u, "
                "OKI %x, FM voices keyed %d, bank load %d clocks, a V25 word %d\n", pt + 1, frame, waited, ss.fz_v, ss.fz_h, ss.fz_d,
                ss.v25_on ? "on" : "in reset", pc, bank_now, gap, ispr, ss.v25[0x19e / 2] & 0xff,
                ss.v25[0x128 / 2] | (unsigned)ss.v25[0x12a / 2] << 16, t->ss_oki_status & 15, voices, bank_clk, ss.vclk);
            fflush(nullptr);
            for (size_t i = 0; i < specs.size(); i++) {
                pid_t p = fork();
                if (p == 0) {
                    trace = v25 = events = nullptr; save_path = nullptr; dumps.clear();
                    stats = fopen("/dev/null", "w");
                    if (freopen("/dev/null", "w", stderr) == nullptr) _exit(3);
                    crcf = nullptr; wav.f = nullptr;
                    if (!ss.change(specs[i])) _exit(2);
                    run_on(outdir + "/branch_" + specs[i] + ".bin");
                    _exit(0);
                }
                int st = 0;
                waitpid(p, &st, 0);
                if (st) say("  %s: ended %x\n", specs[i].c_str(), st);
                fprintf(stderr, "%d of %d\n", ++done, ssp_points * (int)(specs.size() + 1));
            }
            run_on(outdir + "/branch_saver.bin");
            fprintf(stderr, "%d of %d\n", ++done, ssp_points * (int)(specs.size() + 1));
            ss.log_vw = false;
            {
                std::vector<uint32_t> p;
                if (FILE* f = fopen((outdir + "/plain.bin").c_str(), "rb")) {
                    uint32_t w; while (fread(&w, 4, 1, f) == 1) p.push_back(w);
                    fclose(f);
                }
                size_t m = std::min(p.size(), ss.vw.size()), k = 0;
                while (k < m && p[k] == ss.vw[k]) k++;
                say("  against a run that never saved: the V25's writes the same in order for %zu of %zu\n", k, m);
                // the 68000 stood still for some lines before the V25 did, so a command
                // can fall elsewhere among the V25's own work: then, address by address
                if (k < m) {
                    std::map<uint32_t, std::vector<uint8_t>> x, y;
                    for (uint32_t w : p) x[w >> 8].push_back(w);
                    for (uint32_t w : ss.vw) y[w >> 8].push_back(w);
                    int same = 0, other = 0; std::string o;
                    for (auto& e : x) {
                        auto& f = y[e.first];
                        size_t q = std::min(e.second.size(), f.size()), i = 0;
                        while (i < q && e.second[i] == f[i]) i++;
                        if (i == q) same++;
                        else if (other++ < 8) {
                            char t[64]; snprintf(t, sizeof t, " %05x (%zu of %zu)", e.first, i, q); o += t;
                        }
                    }
                    say("    from there: %d addresses take the same bytes in order, %d do not:%s\n", same, other, o.c_str());
                    for (auto* v : {&p, &ss.vw}) {
                        o.clear();
                        for (size_t i = k > 3 ? k - 3 : 0; i < std::min(v->size(), k + 9); i++) {
                            char t[24]; snprintf(t, sizeof t, " %05x=%02x", (*v)[i] >> 8, (*v)[i] & 0xff); o += t;
                        }
                        say("    %s%s\n", v == &p ? "never saved:" : "saved:      ", o.c_str());
                    }
                }
            }
            Run a = rd(outdir + "/branch_saver.bin");
            for (auto& s : specs) {
                Run b = rd(outdir + "/branch_" + s + ".bin");
                int d[4] = {-1, -1, -1, -1};
                for (size_t k = 0; k < a.rec.size() && k < b.rec.size(); k++) {
                    bool e[4] = {a.rec[k].m68 == b.rec[k].m68, a.rec[k].v25 == b.rec[k].v25,
                                 a.rec[k].snd == b.rec[k].snd, a.rec[k].pic == b.rec[k].pic};
                    for (int j = 0; j < 4; j++) if (!e[j] && d[j] < 0) d[j] = k + 1;
                }
                std::string o;
                static const char* nm[] = {"68000", "V25", "sound", "picture"};
                for (int j = 0; j < 4; j++)
                    o += std::string(j ? ", " : "") + nm[j] + (d[j] < 0 ? " same" : " differs from frame " + std::to_string(d[j]));
                say("  %-8s %s (%zu frames, %u V25 accesses in the last)\n", s.c_str(), o.c_str(), b.rec.size(),
                    a.rec.empty() ? 0 : a.rec.back().v25n);
                std::string w; int nw = 0;
                for (size_t k = 0; k < a.end.size() && k < b.end.size(); k++)
                    if (a.end[k] != b.end[k] && nw++ < 8) {
                        char q[48];
                        if (k < 256) snprintf(q, sizeof q, " V25 %03x", (unsigned)(2 * k));
                        else if (k < 261) snprintf(q, sizeof q, " %s", (const char*[]){"V25 enables", "YM enables", "OKI enables", "YM phase", "the point"}[k - 256]);
                        else if (k < 261 + SaveParts::YM_BITS) snprintf(q, sizeof q, " YM bit %zu", k - 261);
                        else snprintf(q, sizeof q, " OKI bit %zu", k - 261 - SaveParts::YM_BITS);
                        w += q;
                    }
                if (a.end.size() != b.end.size()) say("    no clean point at the end: the V25 is lost\n");
                else say("    the sound board's state at the end: %s%d of %zu differ%s%s\n", nw ? "" : "the same, ", nw, a.end.size(), nw ? ":" : "", w.c_str());
                if (s.find('F') != std::string::npos && !a.ops.empty() && a.ops.size() == b.ops.size()) {
                    // each channel's last difference against the first time a note of it
                    // starts again (off to on; the games write on over on every tick).
                    // The operator out in slot s is channel s + 3's.
                    double last[8], on[8]; bool off[8]; long nd = 0;
                    for (int c = 0; c < 8; c++) { last[c] = on[c] = -1; off[c] = false; }
                    for (auto& k : a.kons) {
                        int c = k.d & 7;
                        if (!(k.d & 0x78)) off[c] = true;
                        else if (off[c] && on[c] < 0) on[c] = k.clk / 94500.0;
                    }
                    for (size_t k = 0; k < a.ops.size(); k++)
                        if (a.ops[k] != b.ops[k]) { last[((a.ops[k] >> 16) + 3) & 7] = a.clk[k] / 94500.0; nd++; }
                    say("    operators: %ld of %zu outputs differ; by channel, next key-on / last difference (ms):", nd, a.ops.size());
                    for (int c = 0; c < 8; c++) say(" %.1f/%.1f", on[c], last[c]);
                    say("\n");
                }
            }
            next = frame + ssp_every;
            snprintf(ppm, sizeof ppm, "%s/point_%02d.ppm", outdir.c_str(), pt + 1);
            if (FILE* f = fopen(ppm, "wb")) {
                fprintf(f, "P6\n320 240\n255\n"); fwrite(img.data(), 1, img.size(), f); fclose(f);
            }
        }
        fclose(res);
        frames = frame;
    }
