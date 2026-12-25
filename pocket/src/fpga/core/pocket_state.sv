// SPDX-License-Identifier: GPL-3.0-or-later
// Toaplan V2 for Analogue Pocket — save states between the Pocket's bridge
// and the board's state window (rtl/board/toaplan2_state.sv)
//
// Saving: Savestate Start asks the board for its clean point; ok once it is
// frozen and the file's first pair of words is held here, an error if the
// board finds no point (it looks for 120 frames). The Pocket then reads the
// file from the 0x4 window. The bridge gives back what the read before it
// fetched (apf/io_bridge_peripheral.v) and can read a pair every 75 clocks of
// clk_74a, so reads are answered from a pair of words held ready: each read
// takes the pair fetched ahead and starts the next (a word is 38 clocks of
// clk, the board's window's pace; a pair 76 of the 95 there are). The same
// address read again, as the Pocket does, is answered from the pair it had,
// with no new word fetched. After the last pair, or when the reads stop (2 s;
// 5 s before the first), the game goes on.
//
// Loading: the file comes before Savestate Load. Every word goes to the
// board, which checks the first 16 against itself and its ROM and, if they
// match, stops for the rest (ss_loading). Savestate Load then lets it go. A
// file whose header does not match leaves the game running, the rest of its
// words going nowhere, and Savestate Load answers with an error. Once a header
// has matched, part of a state is in the board and it can't go on from that:
// if the file stops short of its last word, or a second file comes over it,
// or the board can't put it back, Savestate Load answers with an error and
// the game starts again (abort_rst: the board and its engine reset). So it does
// when the Pocket gives the file up and sends neither a word nor Savestate
// Load for 5 s.
//
// The board's reset (game_rst): the Pocket's and the menu's Reset Game, but
// for these. A load holds them off until it has let go and the Pocket's
// reset has ended: a wake's file comes while the Pocket still holds the core
// in reset. (A Reset Game under it is lost: the game that asked is gone.) A
// save holds them off from Savestate Start until the game goes on, and gives a reset
// asked for meanwhile then: one between the 68000's stop and the freeze would
// be saved over, and the game dead after it. A reset under way when the save is
// asked for runs its course first.
//
// Words are big-endian in the file. The bridge's words are as data_loader's
// with bridge_endian_little 0: {first word, second word}.

`default_nettype none

module pocket_state #(
    parameter [31:0] SIZE = 32'h0003_0000,  // the file, bytes
    parameter [16:0] MS   = 17'd94_500      // clocks of clk in a millisecond
) (
    input  wire        clk_74a,
    input  wire        clk,                 // clk_sys, 94.5 MHz: the board's window

    input  wire        bridge_endian_little,
    input  wire [31:0] bridge_addr,
    input  wire        bridge_rd,
    output reg  [31:0] bridge_rd_data,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_wr_data,

    input  wire        savestate_start,
    output wire        savestate_start_ack,
    output wire        savestate_start_busy,
    output wire        savestate_start_ok,
    output wire        savestate_start_err,

    input  wire        savestate_load,
    output wire        savestate_load_ack,
    output wire        savestate_load_busy,
    output wire        savestate_load_ok,
    output wire        savestate_load_err,

    // (all from here on clk)
    input  wire        reset_n,             // the Pocket's reset of the core
    input  wire        host_rst,            // Reset Game, and Test Mode's
    input  wire        board_loaded,        // the ROM is in and the board took it

    // the board's state window
    output reg         ss_save,
    output reg         ss_go,
    input  wire  [1:0] ss_status,
    input  wire        ss_loading,
    output reg  [16:0] ss_addr,
    output reg         ss_rd,
    input  wire [15:0] ss_do,
    output reg         ss_wr,
    output reg  [15:0] ss_di,

    output reg         game_rst,            // the board's reset
    output reg         abort_rst,           // the engine's, with it
    output wire        pause_lift,          // a save or a load under way: the menu's pause lifted
    output wire        load_blank           // the board filling, from the header's match until the load lets go
);

    localparam [15:0] PAIRS = SIZE[17:2];           // the file in the bridge's words
    localparam [17:0] LAST  = SIZE[18:1] - 18'd1;   // its last word
    localparam [5:0]  WORD  = 6'd37;                // a word every 38 clocks
    localparam [12:0] MS_2S = 13'd2000;
    localparam [12:0] MS_5S = 13'd5000;

    // ---------------------------------------------- the commands, from clk_74a
    reg ack_start, ack_load;
    reg start_busy, start_ok, start_err;
    reg load_busy, load_ok, load_err;

    wire start_s, load_s;
    synch_3 #(.WIDTH(2)) cmd_s (.i({savestate_start, savestate_load}), .o({start_s, load_s}),
        .clk(clk), .rise(), .fall());
    synch_3 #(.WIDTH(8)) flags_s (
        .i({ack_start, start_busy, start_ok, start_err, ack_load, load_busy, load_ok, load_err}),
        .o({savestate_start_ack, savestate_start_busy, savestate_start_ok, savestate_start_err,
            savestate_load_ack, savestate_load_busy, savestate_load_ok, savestate_load_err}),
        .clk(clk_74a), .rise(), .fall());

    // ------------------------------------------------- the reads, from clk_74a
    reg        rd_d, kick_t;
    reg [15:0] kick_a;
    reg        kick_in;
    always @(posedge clk_74a) begin
        rd_d <= bridge_rd;
        if (bridge_rd && !rd_d && bridge_addr[31:28] == 4'h4) begin
            kick_a  <= bridge_addr[17:2];
            kick_in <= bridge_addr[27:18] == 10'd0 && bridge_addr[17:2] < PAIRS;
            kick_t  <= ~kick_t;
        end
    end

    // the pair on the bus: steady from bus_t's change until the next read
    reg  [31:0] bus_d;
    reg         bus_t, bus_t_d;
    wire        bus_t_s;
    synch_3 bus_s (.i(bus_t), .o(bus_t_s), .clk(clk_74a), .rise(), .fall());
    always @(posedge clk_74a) begin
        bus_t_d <= bus_t_s;
        if (bus_t_s != bus_t_d)
            bridge_rd_data <= bridge_endian_little ?
                {bus_d[7:0], bus_d[15:8], bus_d[23:16], bus_d[31:24]} : bus_d;
    end

    wire kick_s;
    reg  kick_d;
    synch_3 kick_sync (.i(kick_t), .o(kick_s), .clk(clk), .rise(), .fall());
    wire kick = kick_s != kick_d;

    // -------------------------------------------------------------- the writes
    wire        ld_we;
    wire [18:0] ld_addr;
    wire [15:0] ld_data;

    data_loader #(
        .ADDRESS_MASK_UPPER_4 (4'h4),
        .ADDRESS_SIZE         (19),
        .WRITE_MEM_CLOCK_DELAY(38),         // the window's pace
        .OUTPUT_WORD_SIZE     (2)
    ) state_loader (
        .clk_74a             (clk_74a),
        .clk_memory          (clk),
        .bridge_wr           (bridge_wr),
        .bridge_endian_little(bridge_endian_little),
        .bridge_addr         (bridge_addr),
        .bridge_wr_data      (bridge_wr_data),
        .write_en            (ld_we),
        .write_addr          (ld_addr),
        .write_data          (ld_data)
    );

    wire [17:0] ld_w = ld_addr[18:1];
    wire [15:0] ld_d = {ld_data[7:0], ld_data[15:8]};   // the file's first byte is data_loader's [7:0]

    // ------------------------------------------------------------- the machine
    localparam [2:0] B_IDLE = 3'd0, B_SEEK = 3'd1, B_FIRST = 3'd2, B_READ = 3'd3, B_UNWIND = 3'd4,
                     B_LOADING = 3'd5, B_LGO = 3'd6, B_LRUN = 3'd7;
    reg   [2:0] st;
    reg         start_d, load_d;
    reg   [2:0] ack_dly_s, ack_dly_l;
    reg   [2:0] settle;                     // clocks since the board was asked for something
    reg  [16:0] tick;
    reg  [12:0] ms;                         // since the last word, or the ok
    reg         rd_any, all_read;

    // the words: a pair being fetched, the pair fetched ahead, the pair on the bus
    reg         eng_busy, eng_half;
    reg   [5:0] eng_cnt;
    reg  [15:0] eng_a;
    reg  [15:0] eng_w0;
    reg         nxt_ok, cur_ok, want;
    reg  [15:0] nxt_a, cur_a, want_a;
    reg  [31:0] nxt_d, cur_d;

    wire [15:0] fetch_a = cur_ok ? cur_a + 16'd1 : 16'd0;
    wire        reading = st == B_READ || st == B_UNWIND;

    // the load's file
    reg         ld_last, ld_twice, load_pend, fail;
    reg   [5:0] ld_quiet;

    // the reset
    reg         hold_load, hold_save, give;
    reg  [16:0] rst_cnt;
    wire        rst_ask = !reset_n || host_rst || rst_cnt != 17'd0;

    wire        idle_ok = ss_status == 2'd0 || ss_status == 2'd3;   // the game running
    wire        settled = settle == 3'd4;

    assign pause_lift = st != B_IDLE;
    assign load_blank = st == B_LOADING || st == B_LGO || st == B_LRUN;

    initial begin
        {bridge_rd_data, bus_d, bus_t, bus_t_d, rd_d, kick_t, kick_a, kick_in, kick_d} = '0;
        {ack_start, ack_load, start_busy, start_ok, start_err, load_busy, load_ok, load_err} = '0;
        {ss_save, ss_go, ss_addr, ss_rd, ss_wr, ss_di} = '0;
        {st, start_d, load_d, ack_dly_s, ack_dly_l, settle, tick, ms, rd_any, all_read} = '0;
        {eng_busy, eng_half, eng_cnt, eng_a, eng_w0, nxt_ok, cur_ok, want} = '0;
        {nxt_a, cur_a, want_a, nxt_d, cur_d} = '0;
        {ld_last, ld_twice, load_pend, fail, ld_quiet, hold_load, hold_save, give, rst_cnt, abort_rst} = '0;
        game_rst = 1'b1;
    end

    always @(posedge clk) begin
        ss_save <= 1'b0; ss_go <= 1'b0; ss_rd <= 1'b0; ss_wr <= 1'b0;
        fail <= 1'b0;
        start_d <= start_s; load_d <= load_s; kick_d <= kick_s;

        // an ack a few clocks after busy and the old answers are gone, so the
        // command's own result code is the new one; it goes when the command does
        if (ack_dly_s != 3'd0) ack_dly_s <= ack_dly_s - 3'd1;
        if (ack_dly_s == 3'd1) ack_start <= 1'b1;
        if (!start_s) ack_start <= 1'b0;
        if (ack_dly_l != 3'd0) ack_dly_l <= ack_dly_l - 3'd1;
        if (ack_dly_l == 3'd1) ack_load <= 1'b1;
        if (!load_s) ack_load <= 1'b0;

        if (!settled) settle <= settle + 3'd1;
        if (tick == MS - 17'd1) begin tick <= '0; if (!(&ms)) ms <= ms + 13'd1; end
        else tick <= tick + 17'd1;

        // ---- the words going out
        if (kick) begin
            tick <= '0; ms <= '0;
            if (reading) begin
                rd_any <= 1'b1;
                if (kick_in) begin want <= 1'b1; want_a <= kick_a; end
            end
        end

        if (eng_busy) begin
            eng_cnt <= eng_cnt + 6'd1;
            if (eng_cnt == WORD) begin
                eng_cnt <= '0;
                if (!eng_half) begin
                    eng_w0 <= ss_do;
                    eng_half <= 1'b1;
                    ss_addr <= ss_addr + 17'd1;
                    ss_rd <= 1'b1;
                end
                else begin
                    nxt_d <= {eng_w0, ss_do};
                    nxt_a <= eng_a;
                    nxt_ok <= 1'b1;
                    eng_busy <= 1'b0;
                end
            end
        end

        if (want && reading) begin
            if (cur_ok && want_a == cur_a) begin
                bus_d <= cur_d;
                bus_t <= ~bus_t;
                want <= 1'b0;
            end
            else if (nxt_ok && want_a == nxt_a) begin
                cur_a <= nxt_a;
                cur_d <= nxt_d;
                cur_ok <= 1'b1;
                nxt_ok <= 1'b0;
                bus_d <= nxt_d;
                bus_t <= ~bus_t;
                want <= 1'b0;
                if (nxt_a == PAIRS - 16'd1) all_read <= 1'b1;
            end
            else if (!eng_busy && st == B_READ) begin
                // not the pair expected: read from where it asks
                nxt_ok <= 1'b0;
                eng_a <= want_a; eng_half <= 1'b0; eng_cnt <= '0; eng_busy <= 1'b1;
                ss_addr <= {want_a, 1'b0};
                ss_rd <= 1'b1;
            end
        end
        else if ((st == B_FIRST || st == B_READ) && !eng_busy && !nxt_ok && fetch_a != PAIRS) begin
            eng_a <= fetch_a; eng_half <= 1'b0; eng_cnt <= '0; eng_busy <= 1'b1;
            ss_addr <= {fetch_a, 1'b0};
            ss_rd <= 1'b1;
        end

        // ---- where it is
        if (st == B_IDLE) begin
            hold_save <= 1'b0;
            if (reset_n) hold_load <= 1'b0;
        end
        case (st)
        B_SEEK:
            if (settled) begin
                if (ss_status == 2'd2) st <= B_FIRST;
                else if (ss_status == 2'd3) begin
                    start_busy <= 1'b0; start_err <= 1'b1;
                    st <= B_IDLE;
                end
            end

        B_FIRST:
            // frozen: ok once the first read can be answered
            if (nxt_ok) begin
                start_busy <= 1'b0; start_ok <= 1'b1;
                tick <= '0; ms <= '0;
                st <= B_READ;
            end

        B_READ:
            // the last word read, or the reads stopped: the game goes on
            if (!eng_busy && !want && (all_read || ms >= (rd_any ? MS_2S : MS_5S))) begin
                ss_go <= 1'b1;
                settle <= '0;
                st <= B_UNWIND;
            end

        B_UNWIND:
            if (settled && idle_ok) st <= B_IDLE;

        B_LOADING:
            if (load_pend && &ld_quiet) begin
                load_pend <= 1'b0;
                settle <= '0;
                if (ld_last && !ld_twice) begin
                    ss_go <= 1'b1;
                    st <= B_LGO;
                end
                else fail <= 1'b1;
            end
            else if (!load_pend && ms >= MS_5S) fail <= 1'b1;

        B_LGO:
            if (settled) begin
                if (ss_status == 2'd3) fail <= 1'b1;
                else if (ss_status == 2'd2) begin
                    load_busy <= 1'b0; load_ok <= 1'b1;
                    st <= B_LRUN;
                end
            end

        B_LRUN:
            if (idle_ok) st <= B_IDLE;

        default:
            // the header fitted: the board has stopped for the state
            if (ss_loading && !abort_rst) begin
                hold_load <= 1'b1;
                tick <= '0; ms <= '0;
                st <= B_LOADING;
            end
        endcase

        // ---- the file coming in: every word to the board, which checks the header
        if (!(&ld_quiet)) ld_quiet <= ld_quiet + 6'd1;
        if (ld_we) begin
            ld_quiet <= '0;
            tick <= '0; ms <= '0;
            if (st == B_LOADING) begin
                // (a second file over it would go in with its header unchecked)
                if (ld_w == 18'd0) ld_twice <= 1'b1;
            end
            else if (ld_w == 18'd0) begin ld_last <= 1'b0; ld_twice <= 1'b0; end
            if (st == B_LOADING ? ld_w <= LAST && ld_w != 18'd0 && !ld_twice :
                                  st == B_IDLE && ld_w < 18'd16 && idle_ok && !abort_rst) begin
                ss_addr <= ld_w[16:0];
                ss_di <= ld_d;
                ss_wr <= 1'b1;
                if (ld_w == LAST) ld_last <= 1'b1;
            end
        end

        // ---- Savestate Start
        if (start_s && !start_d) begin
            ack_dly_s <= 3'd4;
            start_ok <= 1'b0; start_err <= 1'b0; load_ok <= 1'b0; load_err <= 1'b0;
            if (reset_n && board_loaded && !abort_rst &&
                (st == B_IDLE ? idle_ok && !ss_loading : st == B_LRUN)) begin
                start_busy <= 1'b1;
                ss_save <= 1'b1;
                settle <= '0;
                rd_any <= 1'b0; all_read <= 1'b0; want <= 1'b0; nxt_ok <= 1'b0; cur_ok <= 1'b0;
                hold_save <= 1'b1;
                st <= B_SEEK;
            end
            else start_err <= 1'b1;
        end

        // ---- Savestate Load
        if (load_s && !load_d) begin
            ack_dly_l <= 3'd4;
            start_ok <= 1'b0; start_err <= 1'b0; load_ok <= 1'b0; load_err <= 1'b0;
            if (st == B_LOADING && !fail) begin
                load_busy <= 1'b1;
                load_pend <= 1'b1;
            end
            else load_err <= 1'b1;
        end

        // ---- a load that can't be finished: the game starts again
        if (fail) begin
            if (load_busy) begin load_busy <= 1'b0; load_err <= 1'b1; end
            fail <= 1'b0;
            load_pend <= 1'b0;
            hold_load <= 1'b0;
            abort_rst <= 1'b1;
            rst_cnt <= MS;
            st <= B_IDLE;
        end

        // ---- the board's reset
        if (rst_cnt != 17'd0) rst_cnt <= rst_cnt - 17'd1;
        if (rst_cnt == 17'd1) abort_rst <= 1'b0;
        if (hold_save && !game_rst && (host_rst || !reset_n)) give <= 1'b1;
        if (give && !hold_save && !hold_load) begin give <= 1'b0; rst_cnt <= MS; end
        game_rst <= rst_ask && !hold_load && (!hold_save || game_rst);

        // ---- the ROM loading: back to the start
        if (!board_loaded) begin
            st <= B_IDLE;
            {hold_load, hold_save, give, abort_rst, rst_cnt, fail} <= '0;
            {ld_last, ld_twice, load_pend, want, eng_busy, nxt_ok, cur_ok, start_busy, load_busy} <= '0;
        end
    end

endmodule

`default_nettype wire
