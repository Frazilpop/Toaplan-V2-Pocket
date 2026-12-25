// SPDX-License-Identifier: GPL-3.0-or-later
// tb_batsugun.cpp's Pocket: the shell's pocket_state (a model of its own,
// Vbridge) between the board's window and a stand-in for the Pocket, which
// gives the Savestate commands as core_bridge_cmd does and reads and writes the
// 0x4 window as apf/io_bridge_peripheral does: a pair of words every `period`
// clocks of clk_74a (75, the fastest), 40,000 clocks of nothing after each
// 4 KB, and then the last pair read again. A read gets what the read before
// it fetched. The board's resets and its pause are made as core_top makes them.
struct Pocket {
    static constexpr int WORDS = 0x18000, CHUNK = 2048, MS = 94500;
    Vbridge* b;
    Vtb_batsugun* t;
    int period = 75, stall = 40000, gap = 0;
    // the shell's levels, as they come to clk_sys
    bool reset_n = true, inmenu = false;
    int host_rst = 0;                       // Reset Game: clocks of it left
    // the Pocket
    enum Op { NONE, START, SPOLL, READ, WRITE, LOAD, LPOLL } op = NONE;
    int result = 0;                         // the last command's: 2 ok, 3 an error
    std::vector<uint16_t> file = std::vector<uint16_t>(WORDS, 0);
    int a = 0, end = 0, pt = 0, chunk = 0;
    bool first = true;
    int phase;                              // clk_74a against clk: 11 clocks to 14
    // what was seen
    uint64_t clk = 0, t_frozen = 0, t_ok = 0, rst_up = 0, rst_down = 0;
    int resets = 0, bad_status = 0, not_dark = 0, loading_for = 0;
    bool rst_was = false, filled = false;

    Pocket(Vtb_batsugun* t_, int phase_) : t(t_), phase(phase_ % 14) {
        b = new Vbridge;
        b->clk = 0; b->clk_74a = 0; b->bridge_endian_little = 0; b->bridge_addr = 0; b->bridge_rd = 0;
        b->bridge_wr = 0; b->bridge_wr_data = 0; b->savestate_start = 0; b->savestate_load = 0;
        b->reset_n = 1; b->host_rst = 0; b->board_loaded = 1; b->ss_status = t->ss_status; b->ss_loading = 0; b->ss_do = 0;
        b->eval();
        for (int k = 0; k < 40; k++) shell();       // out of its power-up before it is on the board
    }
    bool busy() const { return op != NONE; }
    void start() { op = START; result = 0; t_frozen = t_ok = 0; }
    void load() { op = LOAD; result = 0; }
    void read(int words = WORDS) { op = READ; a = 0; end = words; pt = -gap; chunk = CHUNK; first = true; }
    void write(const std::vector<uint16_t>& f, int words = WORDS) {
        file = f; op = WRITE; a = 0; end = words; pt = 0; chunk = CHUNK;
    }
    void clk74() {
        b->bridge_rd = 0; b->bridge_wr = 0;
        switch (op) {
        case START: b->savestate_start = 1; if (b->savestate_start_ack) { b->savestate_start = 0; op = SPOLL; } break;
        case SPOLL:
            if (b->savestate_start_ok || b->savestate_start_err) {
                result = b->savestate_start_err ? 3 : 2; t_ok = clk; op = NONE;
            }
            break;
        case LOAD: b->savestate_load = 1; if (b->savestate_load_ack) { b->savestate_load = 0; op = LPOLL; } break;
        case LPOLL:
            if (b->savestate_load_ok || b->savestate_load_err) { result = b->savestate_load_err ? 3 : 2; op = NONE; }
            break;
        case READ:
            // the address, the bus as the read before left it, then the strobe
            if (pt == 0) b->bridge_addr = 0x40000000u + 2 * a;
            if (pt == 4 && !first) { file[a - 2] = b->bridge_rd_data >> 16; file[a - 1] = (uint16_t)b->bridge_rd_data; }
            if (pt == 5) b->bridge_rd = 1;
            if (++pt == period) {
                pt = 0; first = false;
                if (a >= end) op = NONE;
                else if (a == chunk) { chunk += CHUNK; first = true; pt = -stall; }
                else a += 2;
            }
            break;
        case WRITE:
            if (pt == 0) { b->bridge_addr = 0x40000000u + 2 * a; b->bridge_wr_data = (uint32_t)file[a] << 16 | file[a + 1]; }
            if (pt == 5) b->bridge_wr = 1;
            if (++pt == period) {
                pt = 0; a += 2;
                if (a >= end) op = NONE;
                else if (a == chunk) { chunk += CHUNK; pt = -stall; }
            }
            break;
        default: break;
        }
        b->clk_74a = 1; b->eval(); b->clk_74a = 0; b->eval();
    }
    void shell() {
        if ((phase += 11) >= 14) { phase -= 14; clk74(); }
        b->reset_n = reset_n; b->host_rst = host_rst > 0;
        if (host_rst) host_rst--;
        b->clk = 1; b->eval(); b->clk = 0; b->eval();
        clk++;
    }
    // before a clock of the board: each side takes what the other's registers held
    void edge() {
        int st = t->ss_status, ld = t->ss_loading, d = t->ss_do;
        t->ss_save = b->ss_save; t->ss_go = b->ss_go; t->ss_addr = b->ss_addr;
        t->ss_rd = b->ss_rd; t->ss_wr = b->ss_wr; t->ss_di = b->ss_di;
        t->rst = b->game_rst; t->ss_rst = b->abort_rst;
        t->pause_n = !(inmenu && !b->pause_lift);
        if (t->rst && !rst_was) { resets++; rst_up = clk; }
        if (!t->rst && rst_was) rst_down = clk;
        rst_was = t->rst;
        if (st != 2) t_frozen = 0; else if (!t_frozen) t_frozen = clk;
        if ((op == READ || op == WRITE) && st == 3) bad_status++;
        // the picture is black from a load's header to its ok
        if (!ld) filled = false; else if (b->savestate_load_ok) filled = true;
        loading_for = ld && !filled && !t->ss_rst ? loading_for + 1 : 0;
        if (loading_for > 3 && !b->load_blank) not_dark++;
        b->ss_status = st; b->ss_loading = ld; b->ss_do = d;
        shell();
    }
};
