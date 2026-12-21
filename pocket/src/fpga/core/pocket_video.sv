// SPDX-License-Identifier: GPL-3.0-or-later
// Toaplan V2 for Analogue Pocket — board video (94.5 MHz + ce_pix) to the
// APF video bus (6.75 MHz pixel clock)
//
// THREE PROBLEMS, KEPT APART
//
// 1. Getting each pixel from the 94.5 MHz domain into the 6.75 MHz one
//    exactly once.
//
//    Both clocks come from one PLL and one VCO (756 MHz, /8 and /112), so a
//    6.75 MHz rising edge always coincides with a 94.5 MHz rising edge. That
//    makes this a SYNCHRONOUS crossing, timed by the fitter like any other
//    path — there is no synchroniser here and none is wanted.
//
//    What the PLL cannot promise is WHICH of the fourteen 94.5 MHz edges in
//    a pixel the 6.75 MHz edge lands on: ce_pix is the board's own
//    divide-by-fourteen, and its counter starts wherever reset leaves it. So
//    the pixel is captured into `hold` on ce_pix and held for all fourteen
//    cycles, and the 6.75 MHz edge samples `hold` wherever it falls. Both run
//    at exactly one event per 148.1 ns, so every pixel is sampled once —
//    never dropped, never doubled — whatever the phase. The phase only moves
//    the latency, by up to one pixel. The one alignment that needs thought,
//    a 6.75 MHz edge on the same edge that reloads `hold`, sees the OLD
//    pixel, deterministically, because that is an ordinary hold-time check
//    the fitter closes.
//
// 2. Meeting the APF's rules for the bus (Analogue: Bus Communication, VIDEO).
//
//      - VS is a single-cycle pulse once per frame, HS a single-cycle pulse
//        once per line: the board's levels are turned into rising-edge pulses.
//      - "HS may not be immediately sent until 3 cycles after VS": the board
//        raises vsync at the start of a line (hcnt 0) and hsync in horizontal
//        blanking, hundreds of pixels apart, so this never binds on today's
//        timing; it is enforced anyway, by holding an HS back until the third
//        cycle after VS, because the timing is per board and may move.
//      - DE high for the whole active line and RGB zero whenever DE is low.
//      - One clear cycle between HS and DE either way: the board's hsync sits
//        inside a 64-pixel blanking window, so this holds by construction and
//        is not re-checked here.
//      - The scaler mode is chosen by the core: the first cycle after DE
//        falls carries the end-of-line word "Set Scaler Slot" (function 0 in
//        bits 2:0, the slot in bits 23:13), video.json's scaler_modes in
//        order. Slot 0 is ROT270, slot 1 ROT0 (Knuckle Bash, and the
//        vertical games in Tate (left)), slot 2 turned 180 (Tate (right)):
//        pocket_rotate. Slot 3 is the underscan frame, below.
//
// 3. Underscan, for CRTs (Core Settings, `underscan`, Knuckle Bash only).
//    Through the Analogue DAC the Pocket builds the CRT's raster itself and
//    fills it with the frame DE carries, so a 320 x 240 frame reaches every
//    edge of the tube, and a television's overscan hides the HUD, a few dots
//    from the frame's edges.
//
//    What the Pocket does with a larger frame was found on a CRT (Dec 2026,
//    on other cores of this set): up to 240 lines it takes the frame line for
//    line and doesn't shrink it, so extra width only runs further into the
//    overscan; past 240 lines it scales the frame down to fit, by steps: 241,
//    242 and 243 lines all come out the same, a little black left, right and
//    below, and more lines shrink it further, more black than the overscan
//    takes. So the one useful border is the Pocket's smallest step, and the
//    frame that asks for it is the smallest past 240 lines:
//
//      off   320 x 240, as the board draws it      pocket_rotate's slot
//      on    322 x 241: 1 black dot each side, 1 line at the top     slot 3
//
//    video.json gives slot 3 4:3, rotation 0. The dot each side keeps the
//    picture in the middle of the frame; the line goes at the top, where the
//    Pocket's shrink leaves none.
//
//    The board's frame is 262 lines with the picture on the first 240 and
//    vsync on 244-247: the top border is the frame's last line, 261.
//    Horizontally the picture is dots 0-319 of a 432-dot line: the border is
//    dots 320 and 431, and the board's own HS (340-375) stays clear of DE
//    either side, so the line's timing is the same on or off. Dots and lines
//    are counted from the picture's own first dot (hblank falling) and first
//    line (vblank falling), so the module needs nothing of the board's
//    counters. The setting is taken as vsync rises, where the Pocket's frame
//    starts (the top border line comes after it), and the slot with it, so a
//    frame never changes size part way. With the setting off, the bus is
//    the same every cycle as it was without it.

`default_nettype none

module pocket_video (
    input  wire        clk,            // 94.5 MHz board clock
    input  wire        ce_pix,
    input  wire        hs, vs, hblank, vblank,
    input  wire [7:0]  r, g, b,
    input  wire [2:0]  scaler_slot,    // changes only on a load or a setting
    input  wire        underscan,      // a one-dot, one-line black frame round the picture (clk)

    input  wire        clk_vid,        // 6.75 MHz, same PLL as clk
    output reg  [23:0] video_rgb,
    output reg         video_de,
    output reg         video_hs,
    output reg         video_vs,
    output wire        video_skip
);

    // ---------------------------------------------------------- 94.5 MHz
    // hx: this dot's place in the line, 0 = the picture's first dot.
    // vy: this line's place in the frame, 0 = the picture's first line.
    reg [8:0]  hx = 9'd0, vy = 9'd0;     // hx runs 0-431, vy 0-261: the board's line and frame
    reg        hb_d = 1'b1, vb_d = 1'b1, vs_d = 1'b0;
    reg        on = 1'b0;                // underscan, for this frame

    localparam [8:0] R_END = 9'd321;     // right border: dot 320
    localparam [8:0] L_BEG = 9'd431;     // left border: dot 431, the line's last
    localparam [8:0] T_BEG = 9'd261;     // top border: line 261, the frame's last

    wire       line0 = hb_d & ~hblank;             // picture's first dot
    wire [8:0] hx_n  = line0 ? 9'd0 : hx + 9'd1;
    wire       frm0  = line0 & ~vblank & vb_d;     // ... of the first line
    wire [8:0] vy_n  = frm0 ? 9'd0 : line0 ? vy + 9'd1 : vy;
    wire       on_n  = (vs & ~vs_d) ? underscan : on;

    wire       pic   = ~(hblank | vblank);
    // the left border leads the next line's picture, so it belongs to that
    // line
    wire       b_h   = (hx_n < R_END) || (hx_n >= L_BEG);
    wire [8:0] vl    = (hx_n < L_BEG) ? vy_n : (vy_n == T_BEG) ? 9'd0 : vy_n + 9'd1;
    wire       b_v   = (vl < 9'd240) || (vl == T_BEG);
    wire       b_de  = b_h & b_v;

    reg [23:0] hold_rgb;
    reg        hold_de, hold_hs, hold_vs;
    reg        hold_on = 1'b0;

    always @(posedge clk) if (ce_pix) begin
        hb_d <= hblank;
        vb_d <= vblank;
        vs_d <= vs;
        hx   <= hx_n;
        vy   <= vy_n;
        on   <= on_n;

        hold_rgb <= pic ? {r, g, b} : 24'h000000;
        hold_de  <= on_n ? b_de : pic;
        hold_hs  <= hs;
        hold_vs  <= vs;
        hold_on  <= on_n;
    end

    // ---------------------------------------------------------- 6.75 MHz
    reg [23:0] s_rgb;
    reg        s_on;
    reg        s_de, s_hs, s_vs;
    reg        s_hs_d, s_vs_d;
    reg [1:0]  since_vs;               // saturates at 3
    reg        hs_pend;

    always @(posedge clk_vid) begin
        s_rgb  <= hold_rgb;
        s_on   <= hold_on;
        s_de   <= hold_de;
        s_hs   <= hold_hs;
        s_vs   <= hold_vs;
        s_hs_d <= s_hs;
        s_vs_d <= s_vs;

        video_vs <= s_vs & ~s_vs_d;
        if (s_vs & ~s_vs_d) since_vs <= 2'd0;
        else if (since_vs != 2'd3) since_vs <= since_vs + 2'd1;

        // An HS that would land inside the three cycles after VS waits for
        // the third. `since_vs` is the count as of the previous cycle, so
        // `since_vs >= 2` here means this HS goes out three cycles after the
        // VS pulse.
        video_hs <= 1'b0;
        if ((s_hs & ~s_hs_d) || hs_pend) begin
            if (since_vs >= 2'd2 && !(s_vs & ~s_vs_d)) begin
                video_hs <= 1'b1;
                hs_pend  <= 1'b0;
            end else begin
                hs_pend  <= 1'b1;
            end
        end

        video_de  <= s_de;
        video_rgb <= s_de ? s_rgb :
                     video_de ? {8'd0, s_on ? 3'd3 : scaler_slot, 10'd0, 3'b000} :
                     24'h000000;
    end

    assign video_skip = 1'b0;

    initial begin
        since_vs = 2'd3;
        hs_pend  = 1'b0;
        s_on     = 1'b0;
    end

endmodule

`default_nettype wire
