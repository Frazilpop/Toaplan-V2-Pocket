// SPDX-License-Identifier: GPL-3.0-or-later
// Toaplan V2 (Pocket) - the save states' parts, proved one at a time on the
// whole board, before the engine that will drive them (tb_batsugun.cpp's
// --ss-measure and --ss-parts). The harness stands in for that engine: it drives
// dogyuun_game's ss_* through tb_batsugun.sv, a clock at a time.
//
// The clean point, as the engine will take it: the 68000 asked to park as line
// 239 begins, its enables held once it has; from line 243 the sound board
// caught at the first clock it stands between two things. Not there by the end
// of line 239 or of line 259: the next frame.
//
// --ss-parts forks at the freeze. One process goes on as a run that saved
// does (the V25's own bank load, then the let-go when the raster is back at the
// point); each of the others first does something to one chip - scrambles it, or
// resets it and puts back what was read - and lets go on the same clock.
// Every one sums its 68000 bus, V25 bus, sound and pictures with their clocks,
// frame by frame, and the sums have to agree. The controls put back something
// wrong, and have to differ.
#pragma once
#include <sys/wait.h>
#include <unistd.h>
#include <cmath>

struct SaveParts {
    Vtb_batsugun* t;
    std::function<void()> step;
    std::string outdir;

    // ---- the YM2151 as the V25 writes it: the shadow a load replays
    // (in the checkpoint: a restored run has it too)
    struct Shadow {
        uint8_t reg[256] = {0}; bool set[256] = {false};
        uint8_t kon[8] = {0}; bool kon_set[8] = {false};
        uint8_t pmd = 0, addr = 0; bool pmd_set = false;
    } ym_sh;
    uint8_t (&ym_reg)[256] = ym_sh.reg; bool (&ym_set)[256] = ym_sh.set;
    uint8_t (&ym_kon)[8] = ym_sh.kon; bool (&ym_kon_set)[8] = ym_sh.kon_set;
    uint8_t &ym_pmd = ym_sh.pmd, &ym_addr = ym_sh.addr; bool& ym_pmd_set = ym_sh.pmd_set;
    struct Kon { uint64_t clk; uint8_t d; };
    std::vector<Kon> kons;                     // since the let-go
    std::vector<uint32_t> ops;                 // {slot, the operator's output}, a phi1 cycle each
    std::vector<uint64_t> op_clk;
    bool log_ops = false, log_vw = false;
    std::vector<uint32_t> vw;                  // the V25's writes, in order
    bool vw_prev = false;
    int ph_last = -1;
    uint64_t clk = 0;

    void watch() {                             // after every clock
        clk++;
        if (t->opm_wr) {
            if (!t->opm_wr_a0) ym_addr = t->opm_wr_d;
            else if (ym_addr == 0x08) {
                ym_kon[t->opm_wr_d & 7] = t->opm_wr_d; ym_kon_set[t->opm_wr_d & 7] = true;
                if (log_ops) kons.push_back({clk, t->opm_wr_d});
            }
            else if (ym_addr == 0x19 && (t->opm_wr_d & 0x80)) { ym_pmd = t->opm_wr_d; ym_pmd_set = true; }
            else { ym_reg[ym_addr] = t->opm_wr_d; ym_set[ym_addr] = true; }
        }
        bool w = t->v25_mem_active && !t->v25_r_w;
        if (log_vw && w && !vw_prev) vw.push_back(t->v25_addr << 8 | t->v25_dout);
        vw_prev = w;
        if (log_ops) {
            int ph = t->ss_ym_phase & 31;
            if (ph != ph_last) { ops.push_back((uint32_t)ph << 16 | (t->opm_op & 0x3fff)); op_clk.push_back(clk); }
            ph_last = ph;
        }
    }
    void n(int k) { while (k--) step(); }

    // ---------------------------------------------------------- the clean point
    enum { OK = 0, NO_PARK, NO_POINT };
    int park_clk = 0, point_clk = 0, why_idle = 0, why_ym = 0, why_oki = 0, why_ee = 0, why_n = 0;
    unsigned uaddr = 0;
    // when from line 243 on: after delay clocks, and with where 1 inside the
    // V25's timer interrupt, 2 with the timer's request pending behind a mask
    int delay = 0, where = 0;
    bool there() {
        if (where == 1) return t->ss_v25_isr;
        if (where == 2) return t->ss_v25_pend;
        return true;
    }
    int try_freeze() {
        while (!(t->ss_vcnt == 239 && t->ss_hcnt == 0)) step();
        t->ss_park = 1;
        bool parked = false;
        park_clk = 0;
        while (t->ss_vcnt == 239) {
            step(); park_clk++;
            if (t->ss_atstart && t->ss_busidle && !t->fx_as) { parked = true; break; }
        }
        if (!parked) { t->ss_park = 0; step(); return NO_PARK; }
        uaddr = t->ss_uaddr;
        // the enables held with enPhi1 the next one
        for (;;) {
            if (!(t->ss_cen_q >> 8 & 1)) {
                t->ss_hold68 = 1; n(3);
                if (!(t->ss_cen_q >> 8 & 1)) break;
                t->ss_hold68 = 0;
            }
            step();
        }
        while (t->ss_vcnt != 243) step();
        for (int k = 0; k < delay; k++) step();
        while (!there() && t->ss_vcnt < 260) step();
        t->ss_want = 1;
        point_clk = why_n = why_idle = why_ym = why_oki = why_ee = 0;
        while (!(t->ss_frozen && t->ss_want) && t->ss_vcnt >= 243 && t->ss_vcnt < 260) {
            t->ss_want = there();
            step(); point_clk++; why_n++;
            why_idle += !t->ss_v_idle; why_ym += t->ss_ym_busy || t->ss_ym_recent;
            why_oki += !t->ss_oki_dead; why_ee += !t->ss_ee_idle;
        }
        if (!(t->ss_frozen && t->ss_want)) { let_go(); return NO_POINT; }
        return OK;
    }
    void let_go() { t->ss_want = 0; t->ss_hold68 = 0; t->ss_park = 0; step(); }

    // ---------------------------------------------------------- the 68000's bus
    // address and data two clocks before AS, AS until DTACK, a read's word a
    // clock after; returns the clocks from the address to the next one's
    int bus(bool wr, uint32_t a, uint16_t& d) {
        int c = 0;
        t->ss_own = 1; t->ss_a = a >> 1; t->ss_rw = !wr; if (wr) t->ss_d = d;
        step(); c++; step(); c++;
        t->ss_as = 1;
        int guard = 0;
        do { step(); c++; } while (!t->ss_dtack && ++guard < 400);
        step(); c++;
        if (!wr) d = t->ss_q;
        t->ss_as = 0; step(); c++;
        return guard >= 400 ? 9999 : c;
    }

    // ---------------------------------------------------------- the V25
    int vclk = 0;
    uint16_t vword(int a, bool wr, uint16_t d) {
        t->ss_v_req = 1; t->ss_v_we = wr; t->ss_v_a = a; t->ss_v_d = d;
        vclk = 0;
        do { step(); vclk++; } while (!t->ss_v_ack && vclk < 1000);
        uint16_t q = t->ss_v_q;
        t->ss_v_req = 0;
        do { step(); vclk++; } while (t->ss_v_ack);
        return q;
    }
    int bank_clk = 0;
    void bank(bool keep) {
        t->ss_bank_keep = keep; t->ss_bank_go = 1; step(); t->ss_bank_go = 0; n(2);
        bank_clk = 3;
        while (t->ss_bank_busy && bank_clk < 1000) { step(); bank_clk++; }
        n(2);
    }

    // ---------------------------------------------------------- the chains
    enum { YM_BITS = 164, OKI_BITS = 505 };
    std::vector<uint8_t> chain(bool oki, int bits, const std::vector<uint8_t>* in) {
        std::vector<uint8_t> out(bits);
        if (oki) { t->ss_oki_scan = 1; n(2); }
        for (int i = 0; i < bits; i++) {
            out[i] = oki ? t->ss_oki_so : t->ss_ym_so;
            int b = in ? (*in)[i] : out[i];        // round again, or the saved one
            if (oki) { t->ss_oki_si = b; t->ss_oki_sh = 1; } else { t->ss_ym_si = b; t->ss_ym_sh = 1; }
            step();
            t->ss_oki_sh = 0; t->ss_ym_sh = 0;
            n(2);
        }
        if (oki) { t->ss_oki_scan = 0; n(2); }
        return out;
    }
    void acc(int which, int v) { t->ss_acc_d = v; t->ss_acc_we = 1 << which; step(); t->ss_acc_we = 0; step(); }

    // ---------------------------------------------------------- the state
    uint16_t v25[256]; bool v25_on = false;
    std::vector<uint8_t> oki, ym;
    int a_v25 = 0, a_ym = 0, a_oki = 0, phase = 0;
    void read_state() {
        v25_on = t->ss_v25_on;
        if (v25_on) for (int i = 0; i < 256; i++) v25[i] = vword(2 * i, false, 0);
        a_v25 = t->ss_v25_acc; a_ym = t->ss_ym_acc; a_oki = t->ss_oki_acc; phase = t->ss_ym_phase;
        ym = chain(false, YM_BITS, nullptr);
        if (has_oki) oki = chain(true, OKI_BITS, nullptr);
    }
    bool has_oki = true;

    void ym_write(int a0, uint8_t d) {
        t->ss_ym_a0 = a0; t->ss_ym_d = d; t->ss_ym_wr = 1; n(2);
        while (!t->ss_ym_p1) step();
        t->ss_ym_wr = 0;
        n(600);
        for (int g = 0; t->ss_ym_busy && g < 100000; g++) step();
    }
    void ym_reg_write(uint8_t r, uint8_t d) { ym_write(0, r); ym_write(1, d); }

    bool late = false;
    // what a branch does before the let-go; false: not understood
    bool change(const std::string& s) {
        const char* c = s.c_str();
        if (s == "none") return true;
        if (s == "T") { late = true; return true; }     // a scramble in the middle of an instruction
        if (*c == 'S') { t->ss_scramble = 1; step(); t->ss_scramble = 0; step(); c++; }
        if (*c == 'V' && v25_on) {
            // reset, and every word of its internal space as it was read; V-hhh:
            // the word at hhh put back 0, V^hhh: its bit 0 the other way
            c++;
            int bad = -1; char op = 0;
            if (*c == '-' || *c == '^') { op = *c; bad = strtol(c + 1, (char**)&c, 16); }
            t->ss_v25_rst = 1; n(40); t->ss_v25_rst = 0; n(60);
            for (int i = 0; i < 256; i++)
                vword(2 * i, true, 2 * i != bad ? v25[i] : op == '-' ? 0 : v25[i] ^ 1);
            bank(false);
        } else if (*c == 'V') c++;
        if (*c == 'O' && has_oki) {
            // reset, run alone to its dead phase, the chain; O^n: bit n the other way
            c++;
            std::vector<uint8_t> v = oki;
            if (*c == '^') { int b = strtol(c + 1, (char**)&c, 10); v[b] ^= 1; }
            bool put = true;
            if (*c == '-') { put = false; c++; }     // O-: the chain left out
            t->ss_oki_rst = 1; t->ss_oki_run = 1; n(20000); t->ss_oki_rst = 0; n(20000);
            while (t->ss_oki_dead) step();
            while (!t->ss_oki_dead) step();
            t->ss_oki_run = 0; n(4);
            if (put) chain(true, OKI_BITS, &v);
            acc(2, a_oki);
        }
        else if (*c == 'O') while (*c && *c != 'F') c++;     // TP-027 has no OKI
        if (*c == 'F') {
            c++;
            // Fp: stopped at another phase; Fc: its chain left out
            bool wrong_ph = *c == 'p', no_chain = *c == 'c';
            if (*c) c++;
            t->ss_ym_own = 1; t->ss_ym_run = 1; t->ss_ym_rst = 1; n(94500); t->ss_ym_rst = 0; n(4000);
            uint8_t last = ym_addr;
            for (int r = 0; r < 256; r++)
                if (ym_set[r] && r != 0x08) ym_reg_write(r, r == 0x14 ? ym_reg[r] & 0xcf : ym_reg[r]);
            if (ym_pmd_set) ym_reg_write(0x19, ym_pmd);
            for (int k = 0; k < 8; k++) if (ym_kon_set[k]) ym_reg_write(0x08, ym_kon[k]);
            ym_write(0, last);
            int want = wrong_ph ? phase ^ 4 : phase, was = t->ss_ym_phase;
            for (;;) { step(); int p = t->ss_ym_phase; if (p == want && was != want) break; was = p; }
            t->ss_ym_run = 0; n(4);
            acc(1, a_ym);
            if (!no_chain) chain(false, YM_BITS, &ym);
            t->ss_ym_own = 0; n(2);
        }
        return *c == 0;
    }

    // the let-go: when the raster comes back to the point, frames later
    int fz_v = 0, fz_h = 0, fz_d = 0;
    void here() { fz_v = t->ss_vcnt; fz_h = t->ss_hcnt; fz_d = t->ss_div; }
    void wait_point() {
        t->ss_settle = 1;
        while (!(t->ss_vcnt == fz_v && t->ss_hcnt == fz_h && t->ss_div == fz_d)) step();
        t->ss_settle = 0;
    }
};
