// SPDX-License-Identifier: GPL-3.0-or-later
// Toaplan V2 (Pocket) - save states for the board
//
// The board is saved at a clean point in the lower blanking and loaded into a
// running board, and from the clock each lets go the two are the same.
//
// THE CLEAN POINT. As line 239 begins the 68000 is asked to park at its next
// instruction boundary; parked, its enables are held with enPhi1 the next one.
// The display's snapshots run at the end of that line, so from line 242 on every copy
// equals its source. From line 243 the sound board is caught at the first
// clock where the V25 and both chips stand between two things (ss_want,
// dogyuun_sound). Not parked by the end of line 239, or not caught by the end
// of line 259: the 68000 goes on and the next frame tries; after 120 frames
// the save is an error. The raster never stops: the line, pixel and clock of
// the freeze are kept.
//
// LETTING GO, a save's and a load's alike: at line 242 of the frame to go on
// in, the ROM slots' caches are emptied and the refresh counter started again
// (ss_settle), so the SDRAM is the same in both runs; and when the raster is
// back at the kept line, pixel and clock, everything goes on in one clock.
//
// THE STAGE. All that is not a large RAM goes through one block RAM of
// 1K words, the file's first 2 KB: read out of the board at the freeze, and
// put back only once a whole file is in, so a file cut short has touched the
// board's RAMs and nothing else. The large RAMs are read and written as their
// words are asked for, at their 68000 addresses, by bus cycles in the CPU's place
// (dogyuun_main's ss_own); the GP9001s' through their pointer.
//
// THE 68000. Its registers are read and written by code fed to it (ss_feed:
// its bus cycles answered here and unseen by the board). PC, SR, exception
// latches, clock phase and SSP are read off fx68k's small ports at the freeze.
// The 68000 is then reset there (ss_kill drops the one register write the
// microword latched at the boundary would still make), its vectors answered
// with that SSP and the code at FEED_SAVE:
//     MOVEM.L D0-D7/A0-A6,$200.L   MOVE USP,A0   MOVE.L A0,$23C.L
// written into the stage, and which runs on into the code at FEED_LOAD:
//     MOVEA.L $23C.L,A0   MOVE A0,USP   MOVEM.L $200.L,D0-D7/A0-A6
//     JMP <the instruction's address>.L
// read from the stage. A load starts at FEED_LOAD. At the JMP's dispatch the
// saved decision and SR are set, the CPU runs to the saved boundary, parks,
// and the rest is set. So the run that saved puts its 68000 back exactly as
// the run that loads it does; and its V25 goes through the same bank load.
//
// THE YM2151 keeps nothing addressable, so its registers are shadowed as the
// V25 writes them, and a load writes them back at the chip's own pace, stops it
// at the saved phase of its timing generator and shifts in the chain of all
// that free-runs. A note held across a load starts again.
//
// THE WINDOW. ss_addr is a word of the file (its byte offset / 2). ss_rd
// puts that word on ss_do within SS_CLOCKS clocks, ss_wr writes ss_di there;
// one at a time, SS_CLOCKS apart at the fastest. ss_save asks for a clean
// point; ss_status says 0 running, 1 busy, 2 ok (frozen; or a load put back,
// waiting to go on), 3 error. ss_go ends a save's read-out, or a load's
// writes. A load starts by itself: words 0 to 15 written while the game runs are
// the header, and if words 0 to 11 are this board's and its ROM's, the board
// stops at word 15 for the rest (ss_loading).
//
// THE FILE, version 1, 0x30000 bytes for every board (word offsets; big-endian;
// what a board has not got is 0):
//   00000 header                      00020 the board's words
//   00040 the 68000 (D0-D7 A0-A6 USP SSP, the JMP's target, the rest)
//   00080 the GP9001s' registers, 16 words each (ss_gp_a's order)
//   000C0 the YM2151's chain, 164 bits      000D0 the OKI's, 505
//   00100 the 93C46's 64 words
//   00200 the V25's internal space: RAM 000-0ff, registers and added words 100-1ff
//   00300 the YM2151's shadow, a byte a word
//   00800, 00C00 the sprite lists on screen, chip 0 and 1 (u_object_history)
//   01000 text VRAM                   02000, 04000 the GP9001s' VRAM
//   06000 palette                     06800 text line select, 06900 scroll
//   08000 shared RAM, two bytes a word      0C000 text graphics, the same
//   10000 work RAM

`default_nettype none

module toaplan2_state #(
    parameter [15:0] CORE_VER_HI = 16'h0101,
    parameter [15:0] CORE_VER_LO = 16'h0000
) (
    input  wire         clk,
    input  wire         rst,            // power-up's, and until the ROM is in
    input  wire         snd_rst,        // the sound board's reset

    // ---- the board, from the image's header, and the image's length and sum
    input  wire [2:0]   board,
    input  wire         two_gp,
    input  wire         wram_64k,
    input  wire         has_oki,
    input  wire [31:0]  img_len,
    input  wire [31:0]  img_sum,

    // ---- the window
    input  wire         ss_save,
    input  wire         ss_go,
    output wire [1:0]   ss_status,
    output wire         ss_loading,
    output reg          ss_refused,
    input  wire [16:0]  ss_addr,
    input  wire         ss_rd,
    output reg  [15:0]  ss_do,
    input  wire         ss_wr,
    input  wire [15:0]  ss_di,

    // ---- the raster
    input  wire [3:0]   div,
    input  wire [9:0]   hcnt,
    input  wire [8:0]   vcnt,

    // ---- the freeze, and the line-up before the board goes on
    output reg          ss_sysrst,
    output reg          ss_want,
    output reg          ss_force,
    output reg          ss_settle,
    output reg          ss_snap,
    input  wire         ss_frozen,
    input  wire         ss_snd_ready,

    // ---- the 68000
    output wire         ss_hold68,
    output reg          ss_rst68,
    output reg          ss_park,
    output reg          ss_parkdisp,
    output reg          ss_kill,
    output reg          ss_sr_we, ss_misc_we, ss_grp_we, ss_clk_we, ss_cen_we, ss_din_we, ss_irq_we,
    output wire [15:0]  ss_sr_d, ss_misc_d, ss_grp_d, ss_clk_d, ss_din_d,
    output wire [24:0]  ss_cen_d,
    output wire         ss_irq_d,
    input  wire         ss_atstart,
    input  wire         ss_atdisp,
    input  wire         ss_busidle,
    input  wire [9:0]   ss_uaddr,
    input  wire [31:0]  ss_ssp,
    input  wire [31:0]  ss_pc,
    input  wire [15:0]  ss_sr, ss_misc, ss_grpdisp, ss_clk,
    input  wire [24:0]  ss_cen_q,
    input  wire [15:0]  ss_din_q,
    input  wire         irq4,
    output reg          ss_feed,
    output reg  [15:0]  ss_feed_d,
    output reg          ss_feed_dtack,
    input  wire [22:0]  fx_a,
    input  wire [15:0]  fx_dout,
    input  wire         fx_as,
    input  wire         fx_ds,
    input  wire         fx_rw,

    // ---- the bus, in its place
    output wire         ss_own,
    output reg          ss_as,
    output reg          ss_rw,
    output reg  [22:0]  ss_a,
    output reg  [15:0]  ss_d,
    input  wire [15:0]  ss_q,
    input  wire         ss_dtack,

    // ---- the board's registers
    input  wire [7:0]   coin_control,
    input  wire         ss_v25_run,
    output wire [4:0]   ss_gp_a,
    input  wire [15:0]  ss_gp_q,
    output wire [9:0]   ss_hist_a,
    input  wire [15:0]  ss_hist0_q,
    input  wire [15:0]  ss_hist1_q,

    // ---- the 93C46
    output reg          ss_ee_own,
    output reg          ss_ee_we,
    output wire [5:0]   ss_ee_a,
    output wire [15:0]  ss_ee_d,
    input  wire [15:0]  ss_ee_q,
    input  wire         ss_ee_locked,
    output reg          ss_ee_lock_we,
    output wire         ss_ee_lock_d,

    // ---- the sound board
    output reg  [2:0]   ss_acc_we,
    output wire [11:0]  ss_acc_d,
    input  wire [7:0]   ss_v25_acc,
    input  wire [5:0]   ss_ym_acc,
    input  wire [11:0]  ss_oki_acc,
    input  wire         ss_v25_on,
    output reg          ss_v_req,
    output reg          ss_v_we,
    output wire [8:0]   ss_v_a,
    output wire [15:0]  ss_v_d,
    input  wire [15:0]  ss_v_q,
    input  wire         ss_v_ack,
    output reg          ss_bank_go,
    output reg          ss_bank_keep,
    input  wire         ss_bank_busy,
    input  wire         ym_wr,          // the V25's writes to the YM2151
    input  wire         ym_wr_a0,
    input  wire [7:0]   ym_wr_d,
    output reg          ss_ym_run,
    output reg          ss_ym_rst,
    output reg          ss_ym_own,
    output reg          ss_ym_wr,
    output reg          ss_ym_a0,
    output reg  [7:0]   ss_ym_d,
    input  wire         ss_ym_p1,
    input  wire         ss_ym_busy,
    input  wire [6:0]   ss_ym_phase,
    output wire         ss_ym_sh,
    output wire         ss_ym_si,
    input  wire         ss_ym_so,
    output reg          ss_oki_run,
    input  wire         ss_oki_dead,
    output wire         ss_oki_scan,
    output wire         ss_oki_sh,
    output wire         ss_oki_si,
    input  wire         ss_oki_so
);

    localparam int      SS_CLOCKS   = 38;
    localparam [2:0]    TP023 = 3'd2, TP026 = 3'd3;
    localparam [31:0]   SS_START_PC = 32'd2;
    localparam [31:0]   SS_STOP_PC  = 32'd6;
    localparam [9:0]    SS_STOP_UA  = 10'h3A2;
    localparam [15:0]   FEED_SAVE   = 16'h0100;     // the code's byte addresses
    localparam [15:0]   FEED_LOAD   = 16'h0110;
    wire tp023 = board == TP023;
    wire tp026 = board == TP026;

    // the frame since power-on, for the header
    logic [23:0] frames = '0;
    always_ff @(posedge clk)
        if (div == 4'd13 && hcnt == 10'd0 && vcnt == 9'd240) frames <= frames + 24'd1;

    // ================================================================ the states
    typedef enum logic [5:0] {
        E_RUN, E_SEEK, E_PARK, E_HOLD, E_WIN, E_POINT, E_FROZEN, E_WAITS, E_WAITN,
        L_STOP, L_LOAD,
        C_BRD, C_GP, C_EE, C_YM,
        X_BANK, X_V25, X_CHAIN,                 // a save's and a load's
        P_RUN, P_V25ON, P_YRST, P_YREG, P_YWR, P_YPH, P_OKI, P_EE, P_GP, P_GPB, P_SNAP,
        R_RST, R_GO, R_DISP, R_BND, R_SET
    } est_t;
    est_t st, st_was;

    logic        saving;                        // reading the board out, not putting a file in
    logic        loaded, err, ld_bad, retry, run68, hold68, oki_ch, ret_r;
    logic [6:0]  tries;
    logic [8:0]  k;
    logic [16:0] t;
    logic [21:0] wd;
    logic [8:0]  sv_v;
    logic [9:0]  sv_h;
    logic [3:0]  sv_div;
    logic        sv_v25on;

    assign ss_hold68 = hold68 & ~run68;

    wire frozen_ok = st == E_FROZEN;
    assign ss_status  = err ? 2'd3 : st == E_RUN ? 2'd0 :
                        (frozen_ok || st == E_WAITS || st == E_WAITN) ? 2'd2 : 2'd1;
    assign ss_loading = loaded;

    // ================================================================ the window: a word at a time
    logic        rd_busy, wr_busy;
    logic [5:0]  e_cnt;
    logic [16:0] ea;
    logic [15:0] e_wd;
    wire         e_go = (rd_busy | wr_busy) && e_cnt == 6'd0;
    wire         in_hdr   = ea < 17'h20;
    wire         in_stage = ea < 17'h400;
    wire         in_hist  = ea[16:11] == 6'h01;                 // 0800-0fff
    assign ss_hist_a = ea[9:0];

    // where a word is on the bus: one cycle, or two (a GP9001's pointer, then
    // its data; a byte RAM's two bytes, the high one first)
    logic        e_bus, e_gp, e_bytes;
    logic [22:0] e_ba;
    always_comb begin
        e_bus = 1'b0; e_gp = 1'b0; e_bytes = 1'b0;
        e_ba  = 23'h080000 | 23'(ea[14:0]);                     // 100000 work RAM
        casez (ea[16:11])
            6'b000001: begin                                    // the sprite lists: a load's, through the VRAM
                e_bus = wr_busy && (!ea[10] || two_gp); e_gp = 1'b1;
                e_ba  = ea[10] ? 23'h280000 : 23'h180000;       // 500000 300000
            end
            6'b00001?: begin e_bus = tp026; e_ba = 23'h280000 | 23'(ea[11:0]); end    // 500000
            6'b0001??: begin e_bus = 1'b1;   e_gp = 1'b1; e_ba = 23'h180000; end
            6'b0010??: begin e_bus = two_gp; e_gp = 1'b1; e_ba = 23'h280000; end
            6'b001100: begin e_bus = 1'b1; e_ba = 23'h200000 | 23'(ea[10:0]); end     // 400000
            6'b001101: begin                                    // 502000 503000
                e_bus = tp026 && ea[10:9] == 2'b00;
                e_ba  = {11'h281, ea[8], 3'b000, ea[7:0]};
            end
            6'b01????: begin
                e_bytes = 1'b1;
                if (ea[14]) begin e_bus = tp026; e_ba = 23'h300000 | {8'd0, ea[13:0], 1'b0}; end  // 600000
                else begin                                      // 210000 280000 200000
                    e_bus = !tp023 || ea[13:10] == 4'd0;
                    e_ba  = (tp023 ? 23'h100000 : tp026 ? 23'h140000 : 23'h108000) | {8'd0, ea[13:0], 1'b0};
                end
            end
            6'b1?????: e_bus = wram_64k || ea[14:13] == 2'b00;
            default: ;
        endcase
    end
    wire [12:0] e_ptr = in_hist ? {3'b110, ea[9:0]} : ea[12:0];

    // ---- bus cycles: the address two clocks ahead of AS, AS until DTACK, a
    // read's word a clock later. The sequence below asks for writes (qb_*).
    typedef enum logic [2:0] { B_IDLE, B_ADDR, B_ADD2, B_AS, B_HOLD, B_END } bst_t;
    bst_t        b_st;
    logic        b_more;
    logic [15:0] b_q;
    logic [7:0]  b_hi;
    logic        qb_go;
    logic [22:0] qb_a;
    logic [15:0] qb_d;
    assign ss_own = b_st != B_IDLE;
    always_ff @(posedge clk) begin
        case (b_st)
            B_ADDR: b_st <= B_ADD2;
            B_ADD2: begin ss_as <= 1'b1; b_st <= B_AS; end
            B_AS:   if (ss_dtack) b_st <= B_HOLD;
            B_HOLD: begin b_q <= ss_q; ss_as <= 1'b0; b_st <= B_END; end
            B_END:
                if (b_more) begin
                    b_more <= 1'b0;
                    b_hi   <= b_q[7:0];
                    ss_a   <= e_gp ? {e_ba[22:3], 3'b010} : {e_ba[22:1], 1'b1};
                    ss_rw  <= rd_busy;
                    ss_d   <= e_wd;
                    b_st   <= B_ADDR;
                end else b_st <= B_IDLE;
            default:
                if (qb_go) begin
                    ss_a <= qb_a; ss_d <= qb_d; ss_rw <= 1'b0; b_more <= 1'b0; b_st <= B_ADDR;
                end else if (e_go && e_bus) begin
                    ss_a   <= e_ba;
                    ss_rw  <= rd_busy && !e_gp;
                    ss_d   <= e_gp ? {3'd0, e_ptr} : e_bytes ? {8'd0, e_wd[15:8]} : e_wd;
                    b_more <= e_gp || e_bytes;
                    b_st   <= B_ADDR;
                end
        endcase
        if (rst) begin b_st <= B_IDLE; ss_as <= 1'b0; b_more <= 1'b0; end
    end

    // ================================================================ the stage
    (* ramstyle = "no_rw_check" *) logic [15:0] stage [0:1023];
    logic [15:0] sq;
    logic [9:0]  qa, s_a;
    logic [15:0] qd, s_d;
    logic        qwe, s_we;
    logic        f_we;
    always_comb begin
        s_a = qa; s_d = qd; s_we = qwe;
        if (ss_feed) begin
            // the vectors' SSP; the registers; the JMP's target
            s_a  = fx_a[22:2] == 21'd0 ? {9'h030, fx_a[0]} :
                   fx_a[8]             ? {5'h02, fx_a[4:0]} : {9'h031, ~fx_a[0]};
            s_d  = fx_dout;
            s_we = f_we;
        end else if (st == E_FROZEN || st == L_LOAD) begin
            s_a  = ea[9:0];
            s_d  = e_wd;
            s_we = st == L_LOAD && wr_busy && e_cnt == 6'd0 && in_stage;
        end
    end
    always_ff @(posedge clk) begin
        if (s_we) stage[s_a] <= s_d;
        sq <= stage[s_a];
    end

    // ---- the code fed to the 68000: word addresses 0-3 the reset vectors,
    // 0x80-0x92 the code, 0x100-0x11F the registers
    logic [15:0] f_word;
    always_comb begin
        f_word = 16'h0000;
        if (fx_a[22:2] == 21'd0)
            case (fx_a[1:0])
                2'd2:    f_word = 16'h0000;
                2'd3:    f_word = saving ? FEED_SAVE : FEED_LOAD;
                default: f_word = sq;                           // SSP
            endcase
        else if (fx_a[22:8] == 15'd1) f_word = sq;
        else if (fx_a[22:7] == 16'd1)
            case (fx_a[4:0])
                5'h00: f_word = 16'h48F9;   // MOVEM.L D0-D7/A0-A6,$200.L
                5'h01: f_word = 16'h7FFF;
                5'h02: f_word = 16'h0000;
                5'h03: f_word = 16'h0200;
                5'h04: f_word = 16'h4E68;   // MOVE USP,A0
                5'h05: f_word = 16'h23C8;   // MOVE.L A0,$23C.L
                5'h06: f_word = 16'h0000;
                5'h07: f_word = 16'h023C;
                5'h08: f_word = 16'h2079;   // MOVEA.L $23C.L,A0
                5'h09: f_word = 16'h0000;
                5'h0A: f_word = 16'h023C;
                5'h0B: f_word = 16'h4E60;   // MOVE A0,USP
                5'h0C: f_word = 16'h4CF9;   // MOVEM.L $200.L,D0-D7/A0-A6
                5'h0D: f_word = 16'h7FFF;
                5'h0E: f_word = 16'h0000;
                5'h0F: f_word = 16'h0200;
                5'h10: f_word = 16'h4EF9;   // JMP <the instruction>.L
                5'h11, 5'h12: f_word = sq;
                default: ;
            endcase
    end
    // a cycle: the word two clocks after AS, DTACK two later; a write is taken
    // once its strobes come
    logic [2:0] f_cnt;
    logic       f_last;                 // the JMP's last word read
    wire        f_take = f_cnt >= 3'd3 && !ss_feed_dtack && (fx_rw || fx_ds);
    assign f_we = ss_feed && fx_as && f_take && !fx_rw;
    always_ff @(posedge clk) begin
        ss_feed_d <= f_word;
        if (!ss_feed || !fx_as) begin
            f_cnt <= '0; ss_feed_dtack <= 1'b0;
        end else begin
            if (f_cnt != 3'd7) f_cnt <= f_cnt + 3'd1;
            if (f_take) ss_feed_dtack <= 1'b1;
        end
    end

    // ================================================================ the YM2151's shadow
    // A register's byte at its own address; at addresses the chip has nothing
    // at, what one register number holds more than once: 00 the PMD (19 with
    // bit 7), 02-07 09 0A the key-ons of channels 0-7, 0B the last address
    // written. Cleared after every reset of the sound board. The engine's own writes in
    // a load come the same way as the V25's.
    logic [7:0]  shadow [0:255];
    logic [7:0]  shq, sh_a, sh_d;
    logic        sh_we;
    logic [7:0]  ym_adr;
    logic [8:0]  sh_clr = '0;
    logic        ye_wr;                         // the engine's write, a clock
    wire         yv    = ss_ym_own ? ye_wr   : ym_wr;
    wire         yv_a0 = ss_ym_own ? ss_ym_a0 : ym_wr_a0;
    wire [7:0]   yv_d  = ss_ym_own ? ss_ym_d  : ym_wr_d;
    function automatic logic ym_real(input [7:0] a);
        ym_real = a[7:5] != 3'd0 || a == 8'h01 || a == 8'h0F || a == 8'h10 || a == 8'h11 ||
                  a == 8'h12 || a == 8'h14 || a == 8'h18 || a == 8'h19 || a == 8'h1B;
    endfunction
    function automatic logic [7:0] ym_kslot(input [2:0] c);
        ym_kslot = c < 3'd6 ? {5'd0, c} + 8'd2 : {5'd0, c} + 8'd3;
    endfunction
    always_comb begin
        sh_a = ym_adr; sh_d = yv_d; sh_we = 1'b0;
        if (!sh_clr[8]) begin sh_a = sh_clr[7:0]; sh_d = 8'h00; sh_we = 1'b1; end
        else if (yv) begin
            if (!yv_a0)                            begin sh_we = 1'b1; sh_a = 8'h0B; end
            else if (ym_adr == 8'h08)              begin sh_we = 1'b1; sh_a = ym_kslot(yv_d[2:0]);
                                                         sh_d = {1'b0, yv_d[6:3], 3'd0}; end
            else if (ym_adr == 8'h19 && yv_d[7])   begin sh_we = 1'b1; sh_a = 8'h00; sh_d = {1'b0, yv_d[6:0]}; end
            else if (ym_adr == 8'h14)              begin sh_we = 1'b1; sh_d = yv_d & 8'hCF; end    // (its flag resets act once)
            else                                   sh_we = ym_real(ym_adr);
        end
    end
    always_ff @(posedge clk) begin
        if (sh_we) shadow[sh_a] <= sh_d;
        shq <= shadow[k[7:0]];
        if (snd_rst) begin sh_clr <= '0; ym_adr <= 8'h00; end
        else begin
            if (!sh_clr[8]) sh_clr <= sh_clr + 9'd1;
            if (yv && !yv_a0) ym_adr <= yv_d;
        end
    end
    // a load's writes, in the shadow's order: the registers, then the PMD and
    // the key-ons, the last address alone at the end
    logic        y_more;                        // the second pass
    logic        y_dat;                         // the data half of a write
    wire  [7:0]  y_a    = k[7:0];
    wire         y_last = y_more && y_a == 8'h0B;
    wire         y_skip = y_more ? y_a == 8'h01 || y_a == 8'h08 : !ym_real(y_a);
    wire  [2:0]  y_ch   = y_a[2:0] - (y_a[3] ? 3'd3 : 3'd2);
    wire  [7:0]  y_reg  = !y_more ? y_a : y_a == 8'h00 ? 8'h19 : 8'h08;
    wire  [7:0]  y_val  = !y_more ? sq[7:0] : y_a == 8'h00 ? {1'b1, sq[6:0]} : {1'b0, sq[6:3], y_ch};

    // ================================================================ the header
    logic [15:0] hdr_word;
    always_comb
        case (ea[4:0])
            5'd0:  hdr_word = 16'h5450;                 // "TP2S"
            5'd1:  hdr_word = 16'h3253;
            5'd2:  hdr_word = 16'h0001;                 // the format's version
            5'd3:  hdr_word = {13'd0, board};
            5'd4:  hdr_word = 16'h0003;                 // its size
            5'd5:  hdr_word = 16'h0000;
            5'd6:  hdr_word = img_len[31:16];
            5'd7:  hdr_word = img_len[15:0];
            5'd8:  hdr_word = img_sum[31:16];
            5'd9:  hdr_word = img_sum[15:0];
            5'd12: hdr_word = CORE_VER_HI;              // the core's version: not checked
            5'd13: hdr_word = CORE_VER_LO;
            5'd14: hdr_word = {8'd0, frames[23:16]};    // the frame since power-on: not checked
            5'd15: hdr_word = frames[15:0];
            default: hdr_word = 16'h0000;
        endcase

    // ================================================================ the board's words
    // what the freeze reads by a wire, words 020-07f (the 68000's registers,
    // 040-05f, come after by the code)
    wire  [31:0] vec_pc = ss_pc - (ss_uaddr == SS_STOP_UA ? SS_STOP_PC : SS_START_PC);
    logic [15:0] cap;
    always_comb begin
        cap = 16'h0000;
        case (k[6:0])
            7'h20: cap = {7'd0, sv_v};
            7'h21: cap = {2'd0, sv_h, sv_div};
            7'h22: cap = ss_cen_q[24:9];
            7'h23: cap = {7'd0, ss_cen_q[8:0]};
            7'h24: cap = ss_din_q;
            7'h25: cap = {15'd0, irq4};
            7'h26: cap = {6'd0, ss_v25_on, ss_v25_run, coin_control};
            7'h27: cap = {8'd0, ss_v25_acc};
            7'h28: cap = {10'd0, ss_ym_acc};
            7'h29: cap = {4'd0, ss_oki_acc};
            7'h2A: cap = {9'd0, ss_ym_phase};
            7'h2B: cap = {15'd0, ss_ee_locked};
            7'h60: cap = ss_ssp[31:16];
            7'h61: cap = ss_ssp[15:0];
            7'h62: cap = vec_pc[31:16];
            7'h63: cap = vec_pc[15:0];
            7'h64: cap = ss_pc[15:0];
            7'h65: cap = ss_sr;
            7'h66: cap = ss_misc;
            7'h67: cap = ss_grpdisp;
            7'h68: cap = {5'd0, ss_misc[15:5]};
            7'h69: cap = ss_clk;
            7'h6A: cap = {6'd0, ss_uaddr};              // (to read, not loaded)
            default: ;
        endcase
    end

    // what goes back by a strobe, a word each: at the dispatch 0 and 1, at the
    // boundary 2 to 15 (R_SET). ap is the word, apl the one before it.
    logic [15:0] ap, apl;
    logic [6:0]  ap_a;
    always_comb
        case (k[3:0])
            4'd0:  ap_a = 7'h67;    // the exception latches the dispatch decided on
            4'd1:  ap_a = 7'h65;    // SR
            4'd2:  ap_a = 7'h65;
            4'd3:  ap_a = 7'h66;
            4'd4:  ap_a = 7'h68;
            4'd5:  ap_a = 7'h69;
            4'd6:  ap_a = 7'h22;
            4'd7:  ap_a = 7'h23;
            4'd8:  ap_a = 7'h24;
            4'd9:  ap_a = 7'h25;
            4'd10: ap_a = 7'h27;
            4'd11: ap_a = 7'h28;
            4'd12: ap_a = 7'h29;
            4'd13: ap_a = 7'h2B;
            4'd14: ap_a = 7'h20;
            default: ap_a = 7'h21;
        endcase
    assign ss_sr_d  = ap;
    assign ss_misc_d = ap;
    assign ss_grp_d = ap;
    assign ss_clk_d = ap;
    assign ss_din_d = ap;
    assign ss_cen_d = {apl, ap[8:0]};
    assign ss_irq_d = ap[0];
    assign ss_acc_d = ap[11:0];
    assign ss_ee_lock_d = ap[0];
    assign ss_ee_d  = ap;
    assign ss_v_d   = ap;
    assign ss_v_a   = {k[7:0], 1'b0};
    assign ss_ee_a  = k[5:0];
    assign ss_gp_a  = k[4:0];

    // ---- the chains: a word is 16 clocks' shifts, its first bit bit 0
    logic [15:0] dsh;
    logic [4:0]  c_b;
    wire  [3:0]  c_n    = c_b[3:0] - 4'd3;
    wire         c_in   = st == X_CHAIN && c_b >= 5'd3 && c_b <= 5'd18;
    wire         c_end  = oki_ch ? k[4:0] == 5'd31 : k[3:0] == 4'd10;
    wire         c_sh   = c_in && !(c_end && c_n >= (oki_ch ? 4'd9 : 4'd4));
    wire         c_so   = oki_ch ? ss_oki_so : ss_ym_so;
    assign ss_oki_scan = st == X_CHAIN && oki_ch;
    assign ss_oki_sh   = c_sh && oki_ch;
    assign ss_ym_sh    = c_sh && !oki_ch;
    assign ss_oki_si   = saving ? ss_oki_so : dsh[0];
    assign ss_ym_si    = saving ? ss_ym_so : dsh[0];

    // ================================================================ the raster's marks
    logic at239, at241, at_point;
    always_ff @(posedge clk) begin
        at239    <= vcnt == 9'd239 && hcnt == 10'd0;
        at241    <= vcnt == 9'd241 && hcnt == 10'd0;
        at_point <= vcnt == sv_v && hcnt == sv_h && div == sv_div;
    end
    wire parked  = ss_park && ss_atstart && ss_busidle && !fx_as;
    // parked in STOP with an interrupt waiting: a load would take it going
    // round STOP's loop, so let it run an instruction
    wire stopirq = ss_uaddr == SS_STOP_UA && (ss_misc[1] || (irq4 && ss_sr[10:8] < 3'd4));

    // ================================================================ the sequence
    logic [7:0]  fl;                            // a GP9001's flips
    logic [6:0]  ph_was;
    logic        dead_was;
    wire  [3:0]  gm = k[3:0];                   // a GP9001's writes: 0-7 the scrolls, 8 the select, 9 the pointer
    wire  [22:0] gp_base = k[4] ? 23'h280000 : 23'h180000;

    always_ff @(posedge clk) begin
        // pulses
        ss_sr_we <= 1'b0; ss_misc_we <= 1'b0; ss_grp_we <= 1'b0; ss_clk_we <= 1'b0;
        ss_cen_we <= 1'b0; ss_din_we <= 1'b0; ss_irq_we <= 1'b0; ss_kill <= 1'b0;
        ss_ee_we <= 1'b0; ss_ee_lock_we <= 1'b0; ss_acc_we <= 3'd0; ss_bank_go <= 1'b0;
        ss_snap <= 1'b0; qwe <= 1'b0; qb_go <= 1'b0; ye_wr <= 1'b0;

        // ---- a word at a time
        if (ss_rd && frozen_ok) begin
            rd_busy <= 1'b1; ea <= ss_addr; e_cnt <= '0;
            if (rd_busy || wr_busy) err <= 1'b1;
        end else if (ss_wr && (((st == E_RUN || st == E_WAITS || st == E_WAITN) && ss_addr < 17'd16) ||
                               st == L_LOAD)) begin
            wr_busy <= 1'b1; ea <= ss_addr; e_wd <= ss_di; e_cnt <= '0;
            if (rd_busy || wr_busy) err <= 1'b1;
        end else if (rd_busy | wr_busy) begin
            e_cnt <= e_cnt + 6'd1;
            if (e_cnt == 6'(SS_CLOCKS - 2)) begin
                rd_busy <= 1'b0; wr_busy <= 1'b0;
                if (b_st != B_IDLE) err <= 1'b1;                // a word too slow
                // the sprite lists are in the VRAM: the first snapshot takes them,
                // the second (P_SNAP) moves them on to where they are drawn from
                if (wr_busy && ea == 17'h00FFF) ss_snap <= 1'b1;
            end
        end
        if (rd_busy && e_cnt == 6'(SS_CLOCKS - 3))
            ss_do <= in_hdr ? hdr_word : in_stage ? sq :
                     in_hist ? (ea[10] ? (two_gp ? ss_hist1_q : 16'h0000) : ss_hist0_q) :
                     !e_bus ? 16'h0000 : e_bytes ? {b_hi, b_q[7:0]} : b_q;

        // ---- the code: fed until the JMP's last word has been read
        if (ss_feed && fx_as && ss_feed_dtack && fx_a == 23'h92) f_last <= 1'b1;
        if (ss_feed && f_last && !fx_as) begin
            ss_feed <= 1'b0; f_last <= 1'b0; ss_parkdisp <= 1'b1;
        end

        // ---- nothing here waits for ever
        st_was <= st;
        dead_was <= ss_oki_dead;
        wd     <= st != st_was ? '0 : wd + 22'd1;

        case (st)
        E_RUN:
            if (ss_save) begin
                err <= 1'b0; tries <= '0; st <= E_SEEK;
            end

        // ---------------------------------------------------------- the clean point
        E_SEEK:
            if (tries == 7'd120) begin err <= 1'b1; st <= E_RUN; end
            else if (at239) begin ss_park <= 1'b1; retry <= 1'b0; st <= E_PARK; end

        E_PARK: begin
            if (retry) begin
                if (!ss_atstart) begin retry <= 1'b0; ss_park <= 1'b1; end
            end else if (parked && stopirq) begin
                retry <= 1'b1; ss_park <= 1'b0;
            end
            if (vcnt != 9'd239) begin
                ss_park <= 1'b0; retry <= 1'b0; tries <= tries + 7'd1; st <= E_SEEK;
            end else if (parked && !stopirq && !retry) begin
                t <= '0; ret_r <= 1'b0; st <= E_HOLD;
            end
        end

        E_HOLD: begin
            // the enables held with enPhi1 the next one (the 68000 parked)
            t <= t + 17'd1;
            if (t == 17'd0) begin
                if (ss_cen_q[8]) t <= '0;
                else begin hold68 <= 1'b1; run68 <= 1'b0; end
            end
            if (t == 17'd4) begin
                t <= '0; k <= '0;
                if (ss_cen_q[8]) begin
                    if (ret_r) run68 <= 1'b1; else hold68 <= 1'b0;
                end else if (ret_r) begin k <= 9'd2; st <= R_SET; end
                else st <= E_WIN;
            end
        end

        E_WIN: if (vcnt == 9'd243) begin ss_want <= 1'b1; st <= E_POINT; end

        E_POINT:
            if (vcnt == 9'd260) begin
                ss_want <= 1'b0; hold68 <= 1'b0; ss_park <= 1'b0;
                tries <= tries + 7'd1; st <= E_SEEK;
            end else if (ss_frozen) begin
                sv_v <= vcnt; sv_h <= hcnt; sv_div <= div;
                saving <= 1'b1; k <= 9'h020; st <= C_BRD;
            end

        // ---------------------------------------------------------- the board into the stage
        C_BRD: begin
            qa <= {1'b0, k}; qd <= cap; qwe <= 1'b1;
            sv_v25on <= ss_v25_on;
            k <= k + 9'd1;
            if (k == 9'h07F) begin k <= '0; t <= '0; st <= ss_v25_on ? X_BANK : X_V25; end
        end

        X_BANK: begin
            // the V25's active bank through its own bank switch: from its registers
            // (a save's, whose queue is then as empty as a load's), or its RAM
            t <= t + 17'd1;
            if (t == 17'd0) begin ss_bank_go <= 1'b1; ss_bank_keep <= saving; end
            if (t >= 17'd4 && !ss_bank_busy) begin
                k <= '0; t <= '0; ss_bank_keep <= 1'b0;
                st <= saving ? X_V25 : P_EE;
            end
        end

        X_V25: begin
            // its internal space, word by word
            t <= t + 17'd1;
            if (!sv_v25on) begin
                qa <= {2'b10, k[7:0]}; qd <= 16'h0000; qwe <= saving;
                k <= k + 9'd1;
            end else case (t[2:0])
                3'd0: qa <= {2'b10, k[7:0]};
                3'd3: begin ap <= sq; ss_v_req <= 1'b1; ss_v_we <= !saving; end
                3'd4: if (ss_v_ack) begin ss_v_req <= 1'b0; qd <= ss_v_q; qwe <= saving; end
                      else t <= t;
                3'd5: if (!ss_v_ack) begin k <= k + 9'd1; t <= '0; end else t <= t;
                default: ;
            endcase
            if (k[8]) begin
                k <= '0; t <= '0; qwe <= 1'b0; ss_v_req <= 1'b0; ss_v_we <= 1'b0;
                oki_ch <= 1'b0; c_b <= '0;
                st <= saving ? X_CHAIN : sv_v25on ? X_BANK : P_EE;
            end
        end

        X_CHAIN: begin
            // a chip's chain, a word at a time: round once, or the file's in
            c_b <= c_b + 5'd1;
            if (c_b == 5'd0) qa <= oki_ch ? 10'h0D0 + {5'd0, k[4:0]} : {6'h0C, k[3:0]};
            if (c_b == 5'd2) dsh <= sq;
            if (c_in) dsh <= {c_sh & c_so, dsh[15:1]};
            if (c_b == 5'd19) begin
                qd <= dsh; qwe <= saving; c_b <= '0; k <= k + 9'd1;
                if (c_end) begin
                    k <= '0; t <= '0;
                    if (!oki_ch && saving && has_oki) oki_ch <= 1'b1;
                    else if (saving) st <= C_GP;
                    else if (!oki_ch) begin ss_ym_own <= 1'b0; st <= P_OKI; end
                    else st <= X_V25;
                end
            end
        end

        C_GP: begin
            t <= t + 17'd1;
            if (t[1:0] == 2'd2) begin
                t <= '0; k <= k + 9'd1;
                qa <= {5'h04, k[4:0]}; qwe <= 1'b1;
                qd <= (!k[3] && k[2:0] > 3'd2) || (k[4] && !two_gp) ? 16'h0000 : ss_gp_q;
                if (k[4:0] == 5'd31) begin k <= '0; ss_ee_own <= tp026; st <= C_EE; end
            end
        end

        C_EE: begin
            t <= t + 17'd1;
            if (t[1:0] == 2'd2) begin
                t <= '0; k <= k + 9'd1;
                qa <= {4'h4, k[5:0]}; qwe <= 1'b1;
                qd <= tp026 ? ss_ee_q : 16'h0000;
                if (k[5:0] == 6'd63) begin k <= '0; ss_ee_own <= 1'b0; st <= C_YM; end
            end
        end

        C_YM: begin
            t <= t + 17'd1;
            if (t[1:0] == 2'd2) begin
                t <= '0; k <= k + 9'd1;
                qa <= {2'b11, k[7:0]}; qwe <= 1'b1; qd <= {8'd0, shq};
                if (k[7:0] == 8'hFF) begin k <= '0; st <= R_RST; end
            end
        end

        // ---------------------------------------------------------- saved
        E_FROZEN:
            if (ss_go && !rd_busy) begin
                // (the read-out moved the GP9001s' pointers)
                k <= '0; t <= '0; st <= P_GP;
            end

        // ---------------------------------------------------------- a load
        L_STOP: begin
            t <= t + 17'd1;
            if (t == 17'd128) ss_sysrst <= 1'b0;
            if (t == 17'd130) st <= L_LOAD;
        end

        L_LOAD:
            if (ss_go && !wr_busy) begin t <= '0; k <= '0; st <= P_RUN; end

        P_RUN: begin
            // the V25's run bit, and with it the coin counters
            t <= t + 17'd1;
            if (t == 17'd0) qa <= 10'h026;
            if (t == 17'd3) begin
                qb_go <= 1'b1; sv_v25on <= sq[9];
                qb_a  <= tp023 ? 23'h10400E : 23'h10000E;       // 20801c 20001c
                qb_d  <= {8'd0, sq[7:0]};
            end
            if (t == 17'd30 && tp026) begin
                qb_go <= 1'b1; qb_a <= 23'h380000;              // 700000
                qb_d  <= {12'd0, sq[8], 3'd0};
            end
            if (t == 17'd60) st <= P_V25ON;
        end

        P_V25ON:
            // the chips' reset sequences done, and the V25 out of its own
            if (ss_snd_ready && ss_v25_on == sv_v25on) begin
                t <= '0; ss_ym_own <= 1'b1; ss_ym_rst <= 1'b1; st <= P_YRST;
            end

        P_YRST: begin
            // a millisecond of reset, then the registers
            t <= t + 17'd1;
            if (t == 17'd94500) ss_ym_rst <= 1'b0;
            if (t == 17'd98500) begin t <= '0; k <= '0; y_more <= 1'b0; y_dat <= 1'b0; st <= P_YREG; end
        end

        P_YREG: begin
            t <= t + 17'd1;
            if (t == 17'd0) begin
                qa <= {2'b11, k[7:0]};
                if (y_skip) begin
                    t <= '0; k <= k + 9'd1;
                    if (!y_more && k[7:0] == 8'hFF) begin k <= '0; y_more <= 1'b1; end
                end
            end
            if (t == 17'd3) begin
                ss_ym_a0 <= y_dat;
                ss_ym_d  <= y_dat ? y_val : y_last ? sq[7:0] : y_reg;
                ss_ym_wr <= 1'b1; ye_wr <= 1'b1;
                t <= '0; st <= P_YWR;
            end
        end

        P_YWR: begin
            // held through the chip's enable, then its busy flag seen out
            if (t < 17'd3) t <= t + 17'd1;
            else if (ss_ym_wr) begin if (ss_ym_p1) ss_ym_wr <= 1'b0; end
            else if (t < 17'd603) t <= t + 17'd1;
            else if (!ss_ym_busy) begin
                t <= '0; y_dat <= ~y_dat; st <= P_YREG;
                if (y_last) begin y_dat <= 1'b0; qa <= 10'h02A; ph_was <= ss_ym_phase; st <= P_YPH; end
                else if (y_dat) begin
                    k <= k + 9'd1;
                    if (!y_more && k[7:0] == 8'hFF) begin k <= '0; y_more <= 1'b1; end
                end
            end
        end

        P_YPH: begin
            // stopped as its timing generator comes to the saved phase
            t <= t + 17'd1;
            ph_was <= ss_ym_phase;
            if (t > 17'd4 && ss_ym_run && ss_ym_phase == sq[6:0] && ph_was != sq[6:0]) begin
                ss_ym_run <= 1'b0; t <= 17'd5;
            end
            if (!ss_ym_run && t == 17'd10) begin
                k <= '0; oki_ch <= 1'b0; c_b <= '0; st <= X_CHAIN;
            end
        end

        P_OKI: begin
            // run alone to the start of the dead part of a sample
            t <= t + 17'd1;
            if (!has_oki) begin ss_oki_run <= 1'b0; k <= '0; t <= '0; st <= X_V25; end
            else if (ss_oki_run) begin
                t <= '0;
                if (ss_oki_dead && !dead_was) ss_oki_run <= 1'b0;
            end else if (t == 17'd4) begin
                k <= '0; oki_ch <= 1'b1; c_b <= '0; st <= X_CHAIN;
            end
        end

        P_EE: begin
            ss_ee_own <= tp026;
            t <= t + 17'd1;
            if (!tp026) begin k <= '0; t <= '0; st <= P_GP; end
            else case (t[2:0])
                3'd0: qa <= {4'h4, k[5:0]};
                3'd3: begin ap <= sq; ss_ee_we <= 1'b1; end
                3'd6: begin
                    t <= '0; k <= k + 9'd1;
                    if (k[5:0] == 6'd63) begin k <= '0; ss_ee_own <= 1'b0; st <= P_GP; end
                end
                default: ;
            endcase
        end

        P_GP: begin
            // a GP9001's registers: each scroll by the select (its bit 7 the flip)
            // and its value, then the select and the pointer. The select never
            // stands at 0E or 0F for a value: that would clear the interrupt.
            t <= t + 17'd1;
            if (t == 17'd0) qa <= {5'h04, k[4], 4'd2};
            if (t == 17'd3 && gm == 4'd0) fl <= sq[7:0];
            if (t == 17'd4) qa <= {5'h04, k[4], gm == 4'd9 ? 4'd0 : gm == 4'd8 ? 4'd1 : {1'b1, gm[2:0]}};
            if (t == 17'd7) begin
                qb_go <= 1'b1;
                qb_a  <= gp_base | (gm == 4'd9 ? 23'd0 : 23'd4);
                qb_d  <= gm[3] ? sq : {8'd0, fl[gm[2:0]], 4'd0, gm[2:0]};
                st <= P_GPB;
            end
        end

        P_GPB: begin
            t <= t + 17'd1;
            if (t == 17'd30 && !gm[3]) begin
                qb_go <= 1'b1; qb_a <= gp_base | 23'd6; qb_d <= sq;
            end
            if (t == 17'd60) begin
                t <= '0; st <= P_GP; k <= k + 9'd1;
                if (gm == 4'd9) begin
                    k <= 9'd16;
                    if (k[4] || !two_gp) begin
                        k <= '0;
                        if (saving) st <= E_WAITS;
                        else begin ss_snap <= 1'b1; st <= P_SNAP; end
                    end
                end
            end
        end

        P_SNAP: begin
            // the display's copies of the video RAMs, the sprite lists one on
            t <= t + 17'd1;
            if (t == 17'd9000) begin t <= '0; st <= R_RST; end
        end

        // ---------------------------------------------------------- the 68000 put back
        R_RST: begin
            // in its reset at the boundary, its clock run a while: fx68k clears
            // its bus cycle's latches only on its enables
            t <= t + 17'd1;
            if (t == 17'd1)   begin ss_park <= 1'b0; ss_rst68 <= 1'b1; ss_kill <= 1'b1; end
            if (t == 17'd3)   run68 <= 1'b1;
            if (t == 17'd400) run68 <= 1'b0;
            if (t == 17'd403) begin t <= '0; st <= R_GO; end
        end

        R_GO: begin
            // out of its reset, through the code to the dispatch the state was saved after
            t <= t + 17'd1;
            if (t == 17'd0) run68 <= 1'b1;
            if (t == 17'd4) begin ss_rst68 <= 1'b0; ss_feed <= 1'b1; f_last <= 1'b0; end
            if (t[16]) t <= t;
            if (ss_atdisp && ss_parkdisp) begin run68 <= 1'b0; k <= '0; t <= '0; st <= R_DISP; end
        end

        R_DISP, R_SET: begin
            t <= t + 17'd1;
            if (t == 17'd0) qa <= {3'd0, ap_a};
            if (t == 17'd3) begin ap <= sq; apl <= ap; end
            if (t == 17'd4) case (k[3:0])
                4'd0, 4'd4: ss_grp_we  <= 1'b1;
                4'd1, 4'd2: ss_sr_we   <= 1'b1;
                4'd3:  ss_misc_we <= 1'b1;
                4'd5:  ss_clk_we  <= 1'b1;
                4'd7:  ss_cen_we  <= 1'b1;
                4'd8:  ss_din_we  <= 1'b1;
                4'd9:  ss_irq_we  <= 1'b1;
                4'd10: ss_acc_we[0] <= 1'b1;
                4'd11: ss_acc_we[1] <= 1'b1;
                4'd12: ss_acc_we[2] <= 1'b1;
                4'd13: ss_ee_lock_we <= 1'b1;
                4'd14: sv_v <= ap[8:0];
                4'd15: {sv_h, sv_div} <= ap[13:0];
                default: ;
            endcase
            if (t == 17'd6) begin
                t <= '0; k <= k + 9'd1;
                if (st == R_DISP && k[0]) begin
                    ss_parkdisp <= 1'b0; ss_park <= 1'b1; run68 <= 1'b1; retry <= 1'b0;
                    qa <= 10'h064; st <= R_BND;
                end
                if (st == R_SET && k[3:0] == 4'd15) st <= saving ? E_FROZEN : E_WAITS;
            end
        end

        R_BND: begin
            // (in STOP, round its loop until the PC is the saved one)
            if (t != 17'd4) t <= t + 17'd1;
            if (retry) begin
                if (!ss_atstart) begin retry <= 1'b0; ss_park <= 1'b1; end
            end else if (parked && t == 17'd4) begin
                if (ss_pc[15:0] == sq) begin t <= '0; ret_r <= 1'b1; st <= E_HOLD; end
                else begin retry <= 1'b1; ss_park <= 1'b0; end
            end
        end

        // ---------------------------------------------------------- going on
        E_WAITS:
            if (ss_save) begin
                // a save before the board has let go: read out again
                err <= 1'b0; saving <= 1'b1; k <= 9'h020; st <= C_BRD;
            end else if (at241) begin
                ss_settle <= 1'b1; st <= E_WAITN;
            end

        E_WAITN:
            if (ss_save) begin
                ss_settle <= 1'b0; saving <= 1'b1; k <= 9'h020; st <= C_BRD;
            end else if (at_point) begin
                // let go, all in one clock
                ss_want <= 1'b0; ss_force <= 1'b0; hold68 <= 1'b0; ss_park <= 1'b0;
                ss_settle <= 1'b0; loaded <= 1'b0; st <= E_RUN;
            end

        default: st <= E_RUN;
        endcase

        // a wait of 44 ms: what it waits for is lost
        if (&wd && st == st_was && st != E_RUN && st != E_SEEK && st != E_FROZEN &&
            st != L_LOAD && st != E_WAITS && st != E_WAITN) begin
            err <= 1'b1; hold68 <= 1'b1; run68 <= 1'b0; ss_feed <= 1'b0; ss_rst68 <= 1'b0; ss_parkdisp <= 1'b0;
            ss_ym_own <= 1'b0; ss_ym_run <= 1'b0; ss_ym_rst <= 1'b0; ss_ym_wr <= 1'b0; ss_oki_run <= 1'b0;
            ss_ee_own <= 1'b0; ss_v_req <= 1'b0;
            st <= E_WAITS;
        end

        // ---- the header, over a running board
        if (wr_busy && e_cnt == 6'd0 && in_hdr && st != L_LOAD) begin
            if (ea == 17'd0) begin ld_bad <= e_wd != hdr_word; ss_refused <= 1'b0; err <= 1'b0; end
            else if (ea < 17'd12) begin if (e_wd != hdr_word) ld_bad <= 1'b1; end
            else if (ea == 17'd15) begin
                if (!ld_bad) begin
                    // it fits: the board stops for the state
                    ss_force <= 1'b1; ss_want <= 1'b0; ss_settle <= 1'b0; ss_sysrst <= 1'b1;
                    hold68 <= 1'b1; run68 <= 1'b0; ss_rst68 <= 1'b1; ss_park <= 1'b0; ss_parkdisp <= 1'b0;
                    ss_ym_run <= 1'b1; ss_oki_run <= 1'b1;
                    saving <= 1'b0; loaded <= 1'b1;
                    t <= '0; st <= L_STOP;
                end else ss_refused <= 1'b1;
            end
        end

        if (rst) begin
            st <= E_RUN; err <= 1'b0; ld_bad <= 1'b1; ss_refused <= 1'b0; loaded <= 1'b0; saving <= 1'b0;
            rd_busy <= 1'b0; wr_busy <= 1'b0; tries <= '0; retry <= 1'b0; f_last <= 1'b0;
            ss_sysrst <= 1'b0; ss_want <= 1'b0; ss_force <= 1'b0; ss_settle <= 1'b0; ss_snap <= 1'b0;
            hold68 <= 1'b0; run68 <= 1'b0; ss_rst68 <= 1'b0; ss_park <= 1'b0; ss_parkdisp <= 1'b0;
            ss_feed <= 1'b0; ss_ee_own <= 1'b0; ss_v_req <= 1'b0; ss_v_we <= 1'b0; ss_bank_keep <= 1'b0;
            ss_ym_run <= 1'b0; ss_ym_rst <= 1'b0; ss_ym_own <= 1'b0; ss_ym_wr <= 1'b0; ss_oki_run <= 1'b0;
        end
    end

endmodule

`default_nettype wire
