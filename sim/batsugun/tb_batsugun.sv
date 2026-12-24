// SPDX-License-Identifier: GPL-3.0-or-later
// Toaplan V2 (Pocket) - the board-level Verilator harness's top.
//
// The two-GP9001 board (dogyuun_game) with the SDRAM controller the Pocket
// shell uses (jtframe_sdram64, set as upstream's MiSTer core sets it at
// 94.5 MHz: HF, not shifted, 64-bit bursts, bank 0 auto-precharge, a
// refresh burst every 1536 clocks), its pins out to tb_batsugun.cpp's SDRAM
// model. One clock, 94.5 MHz; the board's other clock inputs are unused.
//
// The taps below bring out the 68000's and the V25's buses for the traces
// compared against MAME.
//
// Built with ANALOGIZER (sim/batsugun/build.sh --anz), the shell's
// pocket_analogizer is on the board's raster as core_top has it (but before
// the overlay and the menu's black, which the harness has not got), on its
// own 27 MHz clock: analogizer.bin's word in as the bridge gives it, the
// Pocket's controls and the SNAC controllers' data lines in, the cartridge
// pins and the players' controls out.
module tb_batsugun (
    input              clk,
`ifdef ANALOGIZER
    input              clk_anz,     // 27 MHz, rising with clk every 56 VCO ticks
    input              anz_wr,      // a bridge write to 0xF7000000 (on clk)
    input      [31:0]  anz_data,
    input      [15:0]  anz_cont1, anz_cont2, anz_cont3,
    input      [7:4]   anz_bank0_in,    // driven onto bank0 while it is an input
    input              anz_pin31_in,    // and onto pin31
    output     [7:0]   anz_bank3, anz_bank2, anz_bank1,
    output     [7:4]   anz_bank0,
    output             anz_bank3_dir, anz_bank2_dir, anz_bank1_dir, anz_bank0_dir,
    output             anz_pin30, anz_pin30_dir, anz_pwroff, anz_pin31_dir,
    output     [15:0]  anz_key1, anz_key2, anz_key3,
    output             anz_p1_snac, anz_pocket_off,
    output     [31:0]  anz_cfg,         // the word as pocket_analogizer took it
`endif
    input              rst,         // the game (68000, V25, raster)
    input              cold_rst,    // the loader and the SDRAM controller

    input              ioctl_rom,
    input      [26:0]  ioctl_addr,
    input      [7:0]   ioctl_dout,
    input              ioctl_wr,
    output             dwnld_busy,

    input      [6:0]   joy1_n,      // {B3,B2,B1,U,D,L,R}, active low
    input      [6:0]   joy2_n,
    input      [6:0]   joy3_n,
    input      [3:0]   start_n,
    input      [3:0]   coin_n,
    input              service_n,
    input              test_n,
    input              pause_n,
    input      [31:0]  dipsw,
    input              snd_balanced,   // the Volume setting: 1 Balanced, 0 Original
    // the 93C46's words, as the Pocket's save slot reaches them
    input      [5:0]   nv_addr,
    input      [15:0]  nv_din,
    input              nv_we,
    output     [15:0]  nv_dout,

    output     [7:0]   red,
    output     [7:0]   green,
    output     [7:0]   blue,
    output             LHBL,
    output             LVBL,
    output             pxl_cen,
    output signed [15:0] snd,
    output             sample,

    // SDRAM pins
    output     [12:0]  sdram_a,
    output     [1:0]   sdram_ba,
    output             sdram_ncs,
    output             sdram_nras,
    output             sdram_ncas,
    output             sdram_nwe,
    output             sdram_cke,
    output     [1:0]   sdram_dqm,
    output     [15:0]  sdram_din,
    input      [15:0]  sdram_dq,
    output             sdram_init,

    // 68000 bus
    output     [23:0]  m68_addr,
    output             m68_as_n,
    output             m68_rw,
    output             m68_uds_n,
    output             m68_lds_n,
    output             m68_dtack_n,
    output     [15:0]  m68_din,
    output     [15:0]  m68_dout,
    output             m68_iack,
    // V25 bus and state
    output     [19:0]  v25_addr,
    output             v25_mem_active,
    output             v25_r_w,
    output     [7:0]   v25_dout,
    output     [7:0]   v25_din,
    output             v25_reset_n,
    output     [19:0]  v25_pc,
    output             v25_fault,
    output             v25_sfr_read,   // an internal read completes: SFR at v25_sfr_index
    output     [8:0]   v25_sfr_index,
    output     [7:0]   v25_sfr_data,
    // loader
    output             ld_cfg_valid,
    output             ld_prog_we,
    output             ld_range_error,
    output             ld_overflow_error,
    output     [3:0]   video_miss,
    output     [15:0]  m68_missing,
    output             vid_line_ready,
    output     [10:0]  vid_color,
    output     [15:0]  vid_palette,
    output     [3:0]   dbg_ba_rd,
    output     [3:0]   dbg_ba_ack,
    output     [3:0]   dbg_ba_rdy,
    output     [3:0]   dbg_engine_busy,
    output     [3:0]   dbg_line_valid,
    output     [63:0]  dbg_build_cycles,  // the four engines' last line builds

    // Save states: the board's controls (dogyuun_game's ss_*), taken on the
    // falling edge, and what it gives back. ss_scramble puts random bits into
    // what the V25 leaves behind between two instructions; ss_v25_rst holds
    // the V25 alone in its reset.
    input           ss_sysrst,
    input           ss_want,
    input           ss_force,
    input           ss_settle,
    input           ss_snap,
    input           ss_hold68,
    input           ss_rst68,
    input           ss_park,
    input           ss_parkdisp,
    input           ss_kill,
    input           ss_sr_we,
    input           ss_misc_we,
    input           ss_grp_we,
    input           ss_clk_we,
    input           ss_cen_we,
    input           ss_din_we,
    input           ss_irq_we,
    input  [15:0]   ss_sr_d,
    input  [15:0]   ss_misc_d,
    input  [15:0]   ss_grp_d,
    input  [15:0]   ss_clk_d,
    input  [24:0]   ss_cen_d,
    input  [15:0]   ss_din_d,
    input           ss_irq_d,
    input           ss_own,
    input           ss_as,
    input           ss_rw,
    input  [22:0]   ss_a,
    input  [15:0]   ss_d,
    input           ss_feed,
    input           ss_feed_dtack,
    input  [15:0]   ss_feed_d,
    input  [4:0]    ss_gp_a,
    input  [9:0]    ss_hist_a,
    input           ss_ee_own,
    input           ss_ee_we,
    input  [5:0]    ss_ee_a,
    input  [15:0]   ss_ee_d,
    input           ss_ee_lock_we,
    input           ss_ee_lock_d,
    input  [2:0]    ss_acc_we,
    input  [11:0]   ss_acc_d,
    input           ss_v_req,
    input           ss_v_we,
    input  [8:0]    ss_v_a,
    input  [15:0]   ss_v_d,
    input           ss_bank_go,
    input           ss_bank_keep,
    input           ss_ym_run,
    input           ss_ym_rst,
    input           ss_ym_own,
    input           ss_ym_wr,
    input           ss_ym_a0,
    input  [7:0]    ss_ym_d,
    input           ss_ym_sh,
    input           ss_ym_si,
    input           ss_oki_run,
    input           ss_oki_rst,
    input           ss_oki_scan,
    input           ss_oki_sh,
    input           ss_oki_si,
    input           ss_scramble,
    input           ss_v25_rst,
    output          ss_frozen,
    output          ss_snd_ready,
    output          ss_v25_on,
    output          ss_dtack,
    output [15:0]   ss_q,
    output [22:0]   fx_a,
    output [15:0]   fx_dout,
    output          fx_as,
    output          fx_ds,
    output          fx_rw,
    output          ss_atstart,
    output          ss_atdisp,
    output          ss_busidle,
    output [9:0]    ss_uaddr,
    output [31:0]   ss_ssp,
    output [31:0]   ss_pc,
    output [15:0]   ss_sr,
    output [15:0]   ss_misc,
    output [15:0]   ss_grpdisp,
    output [15:0]   ss_clk,
    output [24:0]   ss_cen_q,
    output [15:0]   ss_din_q,
    output          ss_v25_run,
    output [15:0]   ss_gp_q,
    output [15:0]   ss_hist0_q,
    output [15:0]   ss_hist1_q,
    output          ss_ee_idle,
    output [15:0]   ss_ee_q,
    output          ss_ee_locked,
    output [7:0]    ss_v25_acc,
    output [5:0]    ss_ym_acc,
    output [11:0]   ss_oki_acc,
    output [15:0]   ss_v_q,
    output          ss_v_ack,
    output          ss_bank_busy,
    output          ss_ym_p1,
    output          ss_ym_busy,
    output [6:0]    ss_ym_phase,
    output          ss_ym_so,
    output          ss_oki_dead,
    output          ss_oki_so,
    output [3:0]    ss_div,
    output [9:0]    ss_hcnt,
    output [8:0]    ss_vcnt,
    output          ss_v_idle,      // the sound board's say, a term at a time
    output          ss_ym_recent,
    output          ss_cen_due,
    output          opm_wr,         // the V25's writes to the YM2151
    output          opm_wr_a0,
    output [7:0]    opm_wr_d,
    output [13:0]   opm_op,         // its operators' output, one a phi1 cycle
    output [2:0]    ss_board,
    output          ss_v25_isr,     // the V25 inside its timer's interrupt
    output          ss_v25_pend,    // or with the request waiting behind a mask
    output [7:0]    ss_oki_status
);

localparam AW = 22;

wire [AW-1:0] ba0_addr, ba1_addr, ba2_addr, ba3_addr;
wire [3:0]    ba_rd, ba_wr, ba_dst, ba_dok, ba_rdy, ba_ack;
wire [15:0]   ba0_din, ba1_din, ba2_din, ba3_din;
wire [1:0]    ba0_dsn, ba1_dsn, ba2_dsn, ba3_dsn;
wire [15:0]   data_read;
wire [1:0]    prog_ba, prog_mask;
wire          prog_rdy, prog_ack, prog_dok, prog_dst;
wire [15:0]   prog_data;
wire [AW-1:0] prog_addr;
wire          prog_rd, prog_we;
wire          dip_flip;
wire          HS, VS;

dogyuun_game #(.AW(AW)) u_game (
    .rst        (rst),
    .cold_rst   (cold_rst),
    .clk        (clk),
    .clk96      (clk),  .rst96 (rst),
    .clk48      (clk),  .rst48 (rst),
    .clk24      (clk),  .rst24 (rst),
    .pxl2_cen   (),
    .pxl_cen    (pxl_cen),
    .red        (red),
    .green      (green),
    .blue       (blue),
    .LHBL       (LHBL),
    .LVBL       (LVBL),
    .HS         (HS),
    .VS         (VS),
    .cab_1p     (start_n),
    .coin       (coin_n),
    .joystick1  (joy1_n),
    .joystick2  (joy2_n),
    .joystick3  (joy3_n),
    .joystick4  (7'h7f),
    .joyana_l1  (16'd0), .joyana_l2 (16'd0), .joyana_l3 (16'd0), .joyana_l4 (16'd0),
    .joyana_r1  (16'd0), .joyana_r2 (16'd0), .joyana_r3 (16'd0), .joyana_r4 (16'd0),
    .dial_x     (2'd0),
    .dial_y     (2'd0),
    .ioctl_addr (ioctl_addr),
    .ioctl_dout (ioctl_dout),
    .ioctl_cart (1'b0),
    .ioctl_wr   (ioctl_wr),
    .ioctl_ram  (1'b0),
    .ioctl_din  (),
    .ioctl_rom  (ioctl_rom),
    .dwnld_busy (dwnld_busy),
    .data_read  (data_read),
    .ba0_addr   (ba0_addr), .ba1_addr (ba1_addr), .ba2_addr (ba2_addr), .ba3_addr (ba3_addr),
    .ba_rd      (ba_rd),
    .ba_wr      (ba_wr),
    .ba_dst     (ba_dst),
    .ba_dok     (ba_dok),
    .ba_rdy     (ba_rdy),
    .ba_ack     (ba_ack),
    .ba0_din    (ba0_din), .ba0_dsn (ba0_dsn),
    .ba1_din    (ba1_din), .ba1_dsn (ba1_dsn),
    .ba2_din    (ba2_din), .ba2_dsn (ba2_dsn),
    .ba3_din    (ba3_din), .ba3_dsn (ba3_dsn),
    .prog_ba    (prog_ba),
    .prog_rdy   (prog_rdy),
    .prog_ack   (prog_ack),
    .prog_dok   (prog_dok),
    .prog_dst   (prog_dst),
    .prog_data  (prog_data),
    .prog_addr  (prog_addr),
    .prog_rd    (prog_rd),
    .prog_we    (prog_we),
    .prog_mask  (prog_mask),
    .status     (32'd0),
    .dip_pause  (pause_n),
    .dip_flip   (dip_flip),
    .dip_test   (test_n),
    .dip_fxlevel(2'd0),
    .service    (service_n),
    .tilt       (1'b1),
    .dipsw      (dipsw),
    .snd_left   (snd),
    .snd_right  (),
    .sample     (sample),
    .snd_en     (6'h3f),
    .snd_vol    (8'hff),
    .snd_balanced(snd_balanced),
    .snd_vu     (),
    .snd_peak   (),
    .gfx_en     (4'hf),
    .dbg_cfg_valid     (), .dbg_loader_error (), .dbg_v25_run (), .dbg_v25_fault (),
    .dbg_deadline_miss (), .dbg_oki_busy (), .dbg_v25_pc (), .cfg_rot0 (),
    .dbg_m68_pc (), .dbg_m68_rom_rd (), .dbg_m68_halted (),
    .cfg_eeprom        (),
    .nv_addr    (nv_addr),
    .nv_din     (nv_din),
    .nv_we      (nv_we),
    .nv_dout    (nv_dout),
    .nv_dirty   (),
    .nv_dirty_clr (1'b0),
    .ref_restart  (ref_restart)
);

// One refresh burst every 1536 clocks (upstream's JTFRAME_RFSH_N/M).
reg [10:0] rfsh_cnt = 11'd0;
wire       rfsh = rfsh_cnt == 11'd0;
wire       ref_restart;
always @(posedge clk) rfsh_cnt <= (ref_restart || rfsh_cnt == 11'd1535) ? 11'd0 : rfsh_cnt + 11'd1;

wire sdram_dqml, sdram_dqmh;
// jtframe_sdram64 only reads its inout DQ under Verilator; the model drives it.
wire [15:0] sdram_dq_w = sdram_dq;
assign sdram_dqm = {sdram_dqmh, sdram_dqml};

jtframe_sdram64 #(
    .AW           (AW),
    .HF           (1),
    .SHIFTED      (0),
    .BA0_LEN      (64),
    .BA1_LEN      (64),
    .BA2_LEN      (64),
    .BA3_LEN      (64),
    .PROG_LEN     (32),
    .BA0_AUTOPRECH(1),
    .MISTER       (0)
) u_sdram (
    .rst        (cold_rst),
    .clk        (clk),
    .init       (sdram_init),
    .ba0_addr   (ba0_addr), .ba1_addr (ba1_addr), .ba2_addr (ba2_addr), .ba3_addr (ba3_addr),
    .rd         (ba_rd),
    .wr         (ba_wr),
    .ba0_din    (ba0_din), .ba0_dsn (ba0_dsn),
    .ba1_din    (ba1_din), .ba1_dsn (ba1_dsn),
    .ba2_din    (ba2_din), .ba2_dsn (ba2_dsn),
    .ba3_din    (ba3_din), .ba3_dsn (ba3_dsn),
    .prog_en    (dwnld_busy),
    .prog_addr  (prog_addr),
    .prog_rd    (prog_rd),
    .prog_wr    (prog_we),
    .prog_din   (prog_data),
    .prog_dsn   (prog_mask),
    .prog_ba    (prog_ba),
    .prog_dst   (prog_dst),
    .prog_dok   (prog_dok),
    .prog_rdy   (prog_rdy),
    .prog_ack   (prog_ack),
    .rfsh       (rfsh),
    .ack        (ba_ack),
    .dst        (ba_dst),
    .dok        (ba_dok),
    .rdy        (ba_rdy),
    .dout       (data_read),
    .sdram_dq   (sdram_dq_w),
    .sdram_din  (sdram_din),
    .sdram_a    (sdram_a),
    .sdram_dqml (sdram_dqml),
    .sdram_dqmh (sdram_dqmh),
    .sdram_ba   (sdram_ba),
    .sdram_nwe  (sdram_nwe),
    .sdram_ncas (sdram_ncas),
    .sdram_nras (sdram_nras),
    .sdram_ncs  (sdram_ncs),
    .sdram_cke  (sdram_cke)
);

// Taps
assign m68_addr    = u_game.u_main.cpu_addr8;
assign m68_as_n    = u_game.u_main.cpu_as_n;
assign m68_rw      = u_game.u_main.cpu_rw;
assign m68_uds_n   = u_game.u_main.cpu_uds_n;
assign m68_lds_n   = u_game.u_main.cpu_lds_n;
assign m68_dtack_n = u_game.u_main.cpu_dtack_n;
assign m68_din     = u_game.u_main.cpu_din;
assign m68_dout    = u_game.u_main.cpu_dout;
assign m68_iack    = u_game.u_main.cpu_iack;

assign v25_addr       = u_game.u_sound.v25_bus_addr;
assign v25_mem_active = u_game.u_sound.v25_mem_active;
assign v25_r_w        = u_game.u_sound.v25_bus_r_w;
assign v25_dout       = u_game.u_sound.v25_bus_dout;
assign v25_din        = u_game.u_sound.v25_bus_din;
assign v25_reset_n    = u_game.u_sound.v25_reset_n;
assign v25_pc         = u_game.u_sound.debug_pc;
assign v25_fault      = u_game.u_sound.debug_fault;

wire [8:0] sfr_i = u_game.u_sound.u_v25.int_index0;
assign v25_sfr_read  = u_game.u_sound.u_v25.bus_state == 4'd1 &&
                       u_game.u_sound.u_v25.int_done &&
                       u_game.u_sound.u_v25.bus_phase_advance &&
                       !u_game.u_sound.u_v25.txn_write && sfr_i[8];
assign v25_sfr_index = sfr_i;
assign v25_sfr_data  = u_game.u_sound.u_v25.internal_read_byte(sfr_i, 8'h00);
assign ld_cfg_valid      = u_game.cfg_valid;
assign ld_prog_we        = u_game.prog_we;
assign ld_range_error    = u_game.loader_range_error;
assign ld_overflow_error = u_game.loader_overflow_error;
assign video_miss        = u_game.video_deadline_miss;
assign m68_missing       = u_game.u_main.u_cpu_cen.missing;
assign vid_line_ready    = u_game.video_line_ready;
assign dbg_ba_rd = ba_rd;
assign dbg_ba_ack = ba_ack;
assign dbg_ba_rdy = ba_rdy;
assign dbg_engine_busy = u_game.video_engine_busy;
assign dbg_line_valid = u_game.video_debug_line_valid;
assign dbg_build_cycles = {u_game.video_gp1_object_cycles, u_game.video_gp1_tile_cycles,
                           u_game.video_gp0_object_cycles, u_game.video_gp0_tile_cycles};
assign vid_color         = u_game.video_palette_addr;
assign vid_palette       = u_game.video_palette_data;

// Save states: the controls, on the falling edge (as a register of the
// engine's own would give them for the next rising one)
always @(negedge clk) begin
    u_game.ss_sysrst = ss_sysrst;
    u_game.ss_want = ss_want;
    u_game.ss_force = ss_force;
    u_game.ss_settle = ss_settle;
    u_game.ss_snap = ss_snap;
    u_game.ss_hold68 = ss_hold68;
    u_game.ss_rst68 = ss_rst68;
    u_game.ss_park = ss_park;
    u_game.ss_parkdisp = ss_parkdisp;
    u_game.ss_kill = ss_kill;
    u_game.ss_sr_we = ss_sr_we;
    u_game.ss_misc_we = ss_misc_we;
    u_game.ss_grp_we = ss_grp_we;
    u_game.ss_clk_we = ss_clk_we;
    u_game.ss_cen_we = ss_cen_we;
    u_game.ss_din_we = ss_din_we;
    u_game.ss_irq_we = ss_irq_we;
    u_game.ss_sr_d = ss_sr_d;
    u_game.ss_misc_d = ss_misc_d;
    u_game.ss_grp_d = ss_grp_d;
    u_game.ss_clk_d = ss_clk_d;
    u_game.ss_cen_d = ss_cen_d;
    u_game.ss_din_d = ss_din_d;
    u_game.ss_irq_d = ss_irq_d;
    u_game.ss_own = ss_own;
    u_game.ss_as = ss_as;
    u_game.ss_rw = ss_rw;
    u_game.ss_a = ss_a;
    u_game.ss_d = ss_d;
    u_game.ss_feed = ss_feed;
    u_game.ss_feed_dtack = ss_feed_dtack;
    u_game.ss_feed_d = ss_feed_d;
    u_game.ss_gp_a = ss_gp_a;
    u_game.ss_hist_a = ss_hist_a;
    u_game.ss_ee_own = ss_ee_own;
    u_game.ss_ee_we = ss_ee_we;
    u_game.ss_ee_a = ss_ee_a;
    u_game.ss_ee_d = ss_ee_d;
    u_game.ss_ee_lock_we = ss_ee_lock_we;
    u_game.ss_ee_lock_d = ss_ee_lock_d;
    u_game.ss_acc_we = ss_acc_we;
    u_game.ss_acc_d = ss_acc_d;
    u_game.ss_v_req = ss_v_req;
    u_game.ss_v_we = ss_v_we;
    u_game.ss_v_a = ss_v_a;
    u_game.ss_v_d = ss_v_d;
    u_game.ss_bank_go = ss_bank_go;
    u_game.ss_bank_keep = ss_bank_keep;
    u_game.ss_ym_run = ss_ym_run;
    u_game.ss_ym_rst = ss_ym_rst;
    u_game.ss_ym_own = ss_ym_own;
    u_game.ss_ym_wr = ss_ym_wr;
    u_game.ss_ym_a0 = ss_ym_a0;
    u_game.ss_ym_d = ss_ym_d;
    u_game.ss_ym_sh = ss_ym_sh;
    u_game.ss_ym_si = ss_ym_si;
    u_game.ss_oki_run = ss_oki_run;
    u_game.ss_oki_rst = ss_oki_rst;
    u_game.ss_oki_scan = ss_oki_scan;
    u_game.ss_oki_sh = ss_oki_sh;
    u_game.ss_oki_si = ss_oki_si;
    if (ss_v25_rst)
        u_game.u_sound.v25_started = 1'b0;
    if (ss_scramble) begin
        u_game.u_sound.u_v25.u_cpu.TMPA = $urandom;
        u_game.u_sound.u_v25.u_cpu.TMPB = $urandom;
        u_game.u_sound.u_v25.u_cpu.TMPC = $urandom;
        u_game.u_sound.u_v25.u_cpu.IND = $urandom;
        u_game.u_sound.u_v25.u_cpu.OPR = $urandom;
        u_game.u_sound.u_v25.u_cpu.CNT = $urandom;
        u_game.u_sound.u_v25.u_cpu.Z16 = $urandom;
        u_game.u_sound.u_v25.u_cpu.IR = $urandom;
        u_game.u_sound.u_v25.u_cpu.AR = $urandom;
        u_game.u_sound.u_v25.u_cpu.CR = $urandom;
        u_game.u_sound.u_v25.u_cpu.SR = $urandom;
        u_game.u_sound.u_v25.u_cpu.M = $urandom;
        u_game.u_sound.u_v25.u_cpu.N = $urandom;
        u_game.u_sound.u_v25.u_cpu.M_next = $urandom;
        u_game.u_sound.u_v25.u_cpu.N_next = $urandom;
        u_game.u_sound.u_v25.u_cpu.X = $urandom;
        u_game.u_sound.u_v25.u_cpu.uc = $urandom;
        u_game.u_sound.u_v25.u_cpu.uc_s_l = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_inout = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_modrm_not = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_grp345 = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_prefix = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_2br_not = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_alu_top = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_cond = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_axal = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_seg_reg_bits = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_d = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_1bl = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_w = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_forcebyte = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_len1 = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_carry = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_carry2 = $urandom;
        u_game.u_sound.u_v25.u_cpu.g_alu_in_opcode = $urandom;
        u_game.u_sound.u_v25.u_cpu.ea_uses_bp = $urandom;
        u_game.u_sound.u_v25.u_cpu.writes_memory = $urandom;
        u_game.u_sound.u_v25.u_cpu.MOD1 = $urandom;
        u_game.u_sound.u_v25.u_cpu.L8 = $urandom;
        u_game.u_sound.u_v25.u_cpu.L8_aux = $urandom;
        u_game.u_sound.u_v25.u_cpu.RNI_null = $urandom;
        u_game.u_sound.u_v25.u_cpu.ALUOPC = $urandom;
        u_game.u_sound.u_v25.u_cpu.alu_src = $urandom;
        u_game.u_sound.u_v25.u_cpu.escape_lead = $urandom;
        u_game.u_sound.u_v25.u_cpu.bus_seg = $urandom;
        u_game.u_sound.u_v25.u_cpu.bus_ind = $urandom;
        u_game.u_sound.u_v25.u_cpu.bus_wr = $urandom;
        u_game.u_sound.u_v25.u_cpu.bus_inta = $urandom;
        u_game.u_sound.u_v25.u_cpu.bus_io = $urandom;
        u_game.u_sound.u_v25.u_cpu.bus_word = $urandom;
        u_game.u_sound.u_v25.u_cpu.F1Z = $urandom;
        u_game.u_sound.u_v25.u_cpu.t_disp_not_r = $urandom;
        u_game.u_sound.u_v25.u_cpu.addr = $urandom;
        u_game.u_sound.u_v25.u_cpu.dout = $urandom;
        u_game.u_sound.u_v25.u_cpu.word = $urandom;
        u_game.u_sound.u_v25.u_cpu.q_word[0] = $urandom;
        u_game.u_sound.u_v25.u_cpu.q_word[1] = $urandom;
        u_game.u_sound.u_v25.u_cpu.q_word[2] = $urandom;
        u_game.u_sound.u_v25.txn_addr = $urandom;
        u_game.u_sound.u_v25.txn_dout = $urandom;
        u_game.u_sound.u_v25.txn_din = $urandom;
        u_game.u_sound.u_v25.txn_word = $urandom;
        u_game.u_sound.u_v25.txn_io = $urandom;
        u_game.u_sound.u_v25.txn_write = $urandom;
        u_game.u_sound.u_v25.txn_ext = $urandom;
        u_game.u_sound.u_v25.txn_phase = $urandom;
        u_game.u_sound.u_v25.cpu_din = $urandom;
        u_game.u_sound.u_v25.bus_wait_phase = $urandom;
        u_game.u_sound.u_v25.ext_addr = $urandom;
        u_game.u_sound.u_v25.ext_dout = $urandom;
        u_game.u_sound.u_v25.ext_word = $urandom;
        u_game.u_sound.u_v25.ext_write = $urandom;
        u_game.u_sound.u_v25.escape_opcode = $urandom;
        u_game.u_sound.u_v25.escape_modrm = $urandom;
        u_game.u_sound.u_v25.escape_disp = $urandom;
        u_game.u_sound.u_v25.escape_imm = $urandom;
        u_game.u_sound.u_v25.escape_bit = $urandom;
        u_game.u_sound.u_v25.escape_mem_value = $urandom;
        u_game.u_sound.u_v25.escape_timing_profile = $urandom;
        u_game.u_sound.u_v25.commit_flags = $urandom;
        u_game.u_sound.u_v25.load_ax = $urandom;
        u_game.u_sound.u_v25.load_cx = $urandom;
        u_game.u_sound.u_v25.load_dx = $urandom;
        u_game.u_sound.u_v25.load_bx = $urandom;
        u_game.u_sound.u_v25.load_sp = $urandom;
        u_game.u_sound.u_v25.load_bp = $urandom;
        u_game.u_sound.u_v25.load_si = $urandom;
        u_game.u_sound.u_v25.load_di = $urandom;
        u_game.u_sound.u_v25.load_cs = $urandom;
        u_game.u_sound.u_v25.load_ds = $urandom;
        u_game.u_sound.u_v25.load_es = $urandom;
        u_game.u_sound.u_v25.load_ss = $urandom;
        u_game.u_sound.u_v25.load_ip = $urandom;
        u_game.u_sound.u_v25.load_flags = $urandom;
        u_game.u_sound.u_v25.arch_stage_ax = $urandom;
        u_game.u_sound.u_v25.arch_stage_cx = $urandom;
        u_game.u_sound.u_v25.arch_stage_dx = $urandom;
        u_game.u_sound.u_v25.arch_stage_bx = $urandom;
        u_game.u_sound.u_v25.arch_stage_sp = $urandom;
        u_game.u_sound.u_v25.arch_stage_bp = $urandom;
        u_game.u_sound.u_v25.arch_stage_si = $urandom;
        u_game.u_sound.u_v25.arch_stage_di = $urandom;
        u_game.u_sound.u_v25.arch_stage_cs = $urandom;
        u_game.u_sound.u_v25.arch_stage_ds = $urandom;
        u_game.u_sound.u_v25.arch_stage_es = $urandom;
        u_game.u_sound.u_v25.arch_stage_ss = $urandom;
        u_game.u_sound.u_v25.load_prepare_value = $urandom;
        u_game.u_sound.u_v25.load_prepare_ip = $urandom;
        u_game.u_sound.u_v25.load_prepare_flags = $urandom;
        u_game.u_sound.u_v25.load_prepare_bank = $urandom;
        u_game.u_sound.u_v25.load_prepare_register = $urandom;
        u_game.u_sound.u_v25.load_prepare_word = $urandom;
        u_game.u_sound.u_v25.load_prepare_vector = $urandom;
        u_game.u_sound.u_v25.load_prepare_target_was_active = $urandom;
        u_game.u_sound.u_v25.bank_commit_source = $urandom;
        u_game.u_sound.u_v25.bank_commit_target = $urandom;
        u_game.u_sound.u_v25.bank_commit_psw = $urandom;
        u_game.u_sound.u_v25.bank_commit_ip = $urandom;
        u_game.u_sound.u_v25.target_bank = $urandom;
        u_game.u_sound.u_v25.saved_psw = $urandom;
        u_game.u_sound.u_v25.return_ip = $urandom;
        u_game.u_sound.u_v25.operation_value = $urandom;
        u_game.u_sound.u_v25.operation_result = $urandom;
        u_game.u_sound.u_v25.operation_count = $urandom;
        u_game.u_sound.u_v25.data_segment = $urandom;
        u_game.u_sound.u_v25.int_rd0 = $urandom;
        u_game.u_sound.u_v25.int_rd1 = $urandom;
    end
end
assign ss_frozen = u_game.ss_frozen;
assign ss_snd_ready = u_game.ss_snd_ready;
assign ss_v25_on = u_game.ss_v25_on;
assign ss_dtack = u_game.ss_dtack;
assign ss_q = u_game.ss_q;
assign fx_a = u_game.fx_a;
assign fx_dout = u_game.fx_dout;
assign fx_as = u_game.fx_as;
assign fx_ds = u_game.fx_ds;
assign fx_rw = u_game.fx_rw;
assign ss_atstart = u_game.ss_atstart;
assign ss_atdisp = u_game.ss_atdisp;
assign ss_busidle = u_game.ss_busidle;
assign ss_uaddr = u_game.ss_uaddr;
assign ss_ssp = u_game.ss_ssp;
assign ss_pc = u_game.ss_pc;
assign ss_sr = u_game.ss_sr;
assign ss_misc = u_game.ss_misc;
assign ss_grpdisp = u_game.ss_grpdisp;
assign ss_clk = u_game.ss_clk;
assign ss_cen_q = u_game.ss_cen_q;
assign ss_din_q = u_game.ss_din_q;
assign ss_v25_run = u_game.ss_v25_run;
assign ss_gp_q = u_game.ss_gp_q;
assign ss_hist0_q = u_game.ss_hist0_q;
assign ss_hist1_q = u_game.ss_hist1_q;
assign ss_ee_idle = u_game.ss_ee_idle;
assign ss_ee_q = u_game.ss_ee_q;
assign ss_ee_locked = u_game.ss_ee_locked;
assign ss_v25_acc = u_game.ss_v25_acc;
assign ss_ym_acc = u_game.ss_ym_acc;
assign ss_oki_acc = u_game.ss_oki_acc;
assign ss_v_q = u_game.ss_v_q;
assign ss_v_ack = u_game.ss_v_ack;
assign ss_bank_busy = u_game.ss_bank_busy;
assign ss_ym_p1 = u_game.ss_ym_p1;
assign ss_ym_busy = u_game.ss_ym_busy;
assign ss_ym_phase = u_game.ss_ym_phase;
assign ss_ym_so = u_game.ss_ym_so;
assign ss_oki_dead = u_game.ss_oki_dead;
assign ss_oki_so = u_game.ss_oki_so;
assign ss_div = u_game.clkdiv;
assign ss_hcnt = u_game.hcnt;
assign ss_vcnt = u_game.vcnt;
assign ss_v_idle = u_game.u_sound.state_idle || !u_game.u_sound.v25_reset_n;
assign ss_ym_recent = u_game.u_sound.ym_recent != 4'd0;
assign ss_cen_due = u_game.u_sound.v25_cen || u_game.u_sound.ym_cen ||
                    u_game.u_sound.ym_cen_p1 || u_game.u_sound.oki_cen;
assign opm_wr = u_game.sound_debug_ym_write;
assign opm_wr_a0 = u_game.sound_debug_ym_a0;
assign opm_wr_d = u_game.sound_debug_ym_data;
assign opm_op = u_game.u_sound.u_ym2151.u_opm.acc_opdata;
assign ss_board = u_game.cfg_board;
assign ss_v25_isr = u_game.u_sound.u_v25.ispr_reg != 8'd0;
assign ss_v25_pend = u_game.u_sound.u_v25.timer2_pending &&
                     !u_game.u_sound.u_v25.timer2_irq_request;
assign ss_oki_status = u_game.sound_debug_oki_status;

`ifdef ANALOGIZER
// core_top's raster: the board's, a dot behind, its syncs active high
reg       vid_hs = 1'b0, vid_vs = 1'b0, vid_hblank = 1'b1, vid_vblank = 1'b1;
reg [7:0] vid_r = 8'd0, vid_g = 8'd0, vid_b = 8'd0;
always @(posedge clk) if (pxl_cen) begin
    vid_hblank <= ~LHBL;
    vid_vblank <= ~LVBL;
    vid_hs     <= ~HS;
    vid_vs     <= ~VS;
    {vid_r, vid_g, vid_b} <= {red, green, blue};
end

wire [7:0] c_b3, c_b2, c_b1;
wire [7:4] c_b0;
wire       c_p30, c_p31;
assign c_b0  = anz_bank0_dir ? 4'hz : anz_bank0_in;
assign c_p31 = anz_pin31_dir ? 1'bz : anz_pin31_in;
pocket_analogizer u_anz (
    .clk_74a (clk), .bridge_wr (anz_wr), .bridge_addr (32'hF7000000), .bridge_wr_data (anz_data),
    .clk_sys (clk), .ce_pix (pxl_cen), .hs (vid_hs), .vs (vid_vs),
    .hblank (vid_hblank), .vblank (vid_vblank), .r (vid_r), .g (vid_g), .b (vid_b),
    .pocket_off (anz_pocket_off),
    .clk_anz (clk_anz),
    .cont1_key (anz_cont1), .cont2_key (anz_cont2), .cont3_key (anz_cont3),
    .key1 (anz_key1), .key2 (anz_key2), .key3 (anz_key3), .p1_snac (anz_p1_snac),
    .cart_tran_bank2 (c_b2), .cart_tran_bank2_dir (anz_bank2_dir),
    .cart_tran_bank3 (c_b3), .cart_tran_bank3_dir (anz_bank3_dir),
    .cart_tran_bank1 (c_b1), .cart_tran_bank1_dir (anz_bank1_dir),
    .cart_tran_bank0 (c_b0), .cart_tran_bank0_dir (anz_bank0_dir),
    .cart_tran_pin30 (c_p30), .cart_tran_pin30_dir (anz_pin30_dir),
    .cart_pin30_pwroff_reset (anz_pwroff),
    .cart_tran_pin31 (c_p31), .cart_tran_pin31_dir (anz_pin31_dir)
);
assign {anz_bank3, anz_bank2, anz_bank1, anz_bank0, anz_pin30} = {c_b3, c_b2, c_b1, c_b0, c_p30};
assign anz_cfg = u_anz.cfg_74;
`endif

endmodule
