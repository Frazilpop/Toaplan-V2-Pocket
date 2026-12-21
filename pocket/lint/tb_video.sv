// SPDX-License-Identifier: GPL-3.0-or-later
// Toaplan V2 for Analogue Pocket — pocket_video's underscan, frame by frame.
//
// The board's timing as dogyuun_game has it (432 x 262 dots, picture
// 320 x 240 from dot 0 of line 0, hsync 340-375, vsync on lines 244-247, the
// strobes and the colour together), the 6.75 MHz clock at each of the
// fourteen phases of the 94.5 MHz one.
//
// With underscan held off, the video bus is compared every 6.75 MHz cycle
// with 1.0.3's pocket_video (pocket_video_ref, from git), for each scaler
// slot. With underscan switched off and on part way through frames, frames
// are checked whole: the DE lines and dots a line (320 x 240 and 322 x 241),
// each picture dot in place and in order, the border black, one HS a line
// and one VS a frame, HS never in DE nor next to it, HS at least 3 cycles
// after VS, the scaler-slot word on the first cycle after DE falls, the same
// slot on every line of a frame and the one the frame's size calls for (1
// off, 3 on), and RGB zero everywhere else outside DE. The frame keeps its
// size until the next VS, and that one takes the new setting.
//
// Run: pocket/lint/run_tb.sh.

`timescale 1ns/1ps
`default_nettype none

module tb_video;
    reg clk = 0;
    always #(1000.0/189.0) clk = ~clk;           // 94.5 MHz

    integer phase = 0;
    reg     clk_vid = 0;
    integer div = 0;
    always @(posedge clk) begin
        div <= (div + 1) % 14;
        if (div == phase)            clk_vid <= 1;
        if (div == (phase + 7) % 14) clk_vid <= 0;
    end

    reg  [3:0] ce_div = 0;
    wire       ce_pix = (ce_div == 0);
    always @(posedge clk) ce_div <= (ce_div == 13) ? 4'd0 : ce_div + 4'd1;

    reg  [9:0] hc = 0, vc = 0;
    reg        hblank = 1, vblank = 1, hs = 0, vs = 0;
    reg  [7:0] pr = 0, pg = 0, pb = 0;
    // registered, as core_top's vid_* are; a picture with no black in it:
    // r = dot / 2, g = line, b = 0x5a
    always @(posedge clk) if (ce_pix) begin
        hblank <= hc >= 320;
        vblank <= vc >= 240;
        hs     <= (hc >= 340) && (hc < 376);
        vs     <= (vc >= 244) && (vc < 248);
        pr     <= (hc < 320 && vc < 240) ? hc[8:1] : 8'd0;
        pg     <= (hc < 320 && vc < 240) ? vc[7:0] : 8'd0;
        pb     <= (hc < 320 && vc < 240) ? 8'h5a   : 8'd0;
        if (hc == 431) begin hc <= 0; vc <= (vc == 261) ? 10'd0 : vc + 10'd1; end
        else hc <= hc + 1;
    end

    reg        underscan = 0;
    reg  [2:0] slot = 3'd1;
    wire [23:0] v_rgb, o_rgb, f_rgb;
    wire v_de, v_hs, v_vs, v_skip, o_de, o_hs, o_vs, o_skip, f_de, f_hs, f_vs, f_skip;

    pocket_video dut (.clk(clk), .ce_pix(ce_pix), .hs(hs), .vs(vs), .hblank(hblank),
        .vblank(vblank), .r(pr), .g(pg), .b(pb), .scaler_slot(slot), .underscan(underscan),
        .clk_vid(clk_vid),
        .video_rgb(v_rgb), .video_de(v_de), .video_hs(v_hs), .video_vs(v_vs), .video_skip(v_skip));

    // underscan held off, beside 1.0.3's module
    pocket_video dut_off (.clk(clk), .ce_pix(ce_pix), .hs(hs), .vs(vs), .hblank(hblank),
        .vblank(vblank), .r(pr), .g(pg), .b(pb), .scaler_slot(slot), .underscan(1'b0),
        .clk_vid(clk_vid),
        .video_rgb(f_rgb), .video_de(f_de), .video_hs(f_hs), .video_vs(f_vs), .video_skip(f_skip));
    pocket_video_ref ref_old (.clk(clk), .ce_pix(ce_pix), .hs(hs), .vs(vs), .hblank(hblank),
        .vblank(vblank), .r(pr), .g(pg), .b(pb), .scaler_slot(slot),
        .clk_vid(clk_vid),
        .video_rgb(o_rgb), .video_de(o_de), .video_hs(o_hs), .video_vs(o_vs), .video_skip(o_skip));

    integer errors = 0;
    longint same_cycles = 0, diff_cycles = 0;
    always @(posedge clk_vid) begin
        if ({f_rgb, f_de, f_hs, f_vs, f_skip} === {o_rgb, o_de, o_hs, o_vs, o_skip}) same_cycles++;
        else begin
            if (diff_cycles < 5) $display("ERROR: off differs from 1.0.3: %h %b%b%b / %h %b%b%b",
                                          f_rgb, f_de, f_hs, f_vs, o_rgb, o_de, o_hs, o_vs);
            diff_cycles++; errors++;
        end
    end

    // ---- per-cycle checks, per-line and per-frame counts
    integer since_vs = 99, since_hs = 99;
    integer de_run = 0, lines = 0, pic_dots = 0;
    integer first_pic = -1, pic_lines = 0, top_black = 0, seen_pic = 0, hs_lines = 0;
    integer f_lines[$], f_w[$], f_top[$], f_pic[$], f_slot[$], fr_hs[$];
    integer slot_mix = 0;
    integer w_first = -1;
    reg     de_q = 0;
    reg [2:0] slot_q = 7;
    integer frames = 0;
    reg     run = 0;

    always @(posedge clk_vid) if (run) begin
        since_vs++; since_hs++;
        if (v_vs) begin
            // close the frame
            f_lines.push_back(lines); f_w.push_back(w_first); f_top.push_back(top_black);
            f_pic.push_back(pic_lines); f_slot.push_back(slot_mix ? -1 : slot_q);
            fr_hs.push_back(hs_lines);
            slot_mix = 0; slot_q = 7;
            frames++; lines = 0; w_first = -1; top_black = 0; pic_lines = 0; seen_pic = 0;
            hs_lines = 0;
            since_vs = 0;
        end
        if (v_hs) begin
            if (since_vs < 3) begin $display("ERROR: HS %0d cycles after VS", since_vs); errors++; end
            if (v_de || de_q) begin $display("ERROR: HS in or right after DE"); errors++; end
            if (since_hs < 400) begin $display("ERROR: HS %0d cycles after the last", since_hs); errors++; end
            hs_lines++;
            since_hs = 0;
        end
        if (v_de && since_hs == 1) begin $display("ERROR: DE right after HS"); errors++; end
        if (v_de) begin
            if (v_rgb != 0) begin
                // the k-th picture dot of the n-th picture line
                if (v_rgb != {8'(pic_dots / 2), 8'(pic_lines), 8'h5a}) begin
                    $display("ERROR: picture dot %0d of line %0d is %h", pic_dots, pic_lines, v_rgb);
                    errors++;
                end
                if (first_pic < 0) first_pic = de_run;
                pic_dots++;
            end
            de_run++;
        end else if (de_q) begin
            // the first cycle after DE: the slot word
            if (v_rgb[23:16] != 0 || v_rgb[12:0] != 0) begin $display("ERROR: slot word %h", v_rgb); errors++; end
            if (slot_q != 7 && slot_q != v_rgb[15:13]) slot_mix = 1;
            slot_q = v_rgb[15:13];
            // a line ends
            if (w_first < 0) w_first = de_run;
            else if (de_run != w_first) begin
                $display("ERROR: line of %0d DE cycles in a frame of %0d", de_run, w_first); errors++;
            end
            if (pic_dots > 0) begin
                pic_lines++;
                seen_pic = 1;
                if (pic_dots != 320) begin $display("ERROR: %0d picture dots in a line", pic_dots); errors++; end
                if (first_pic != (de_run - 320) / 2) begin
                    $display("ERROR: picture from DE cycle %0d of %0d", first_pic, de_run); errors++;
                end
            end else if (!seen_pic) top_black++;
            else begin $display("ERROR: a black line below the picture"); errors++; end
            lines++;
            de_run = 0; pic_dots = 0; first_pic = -1;
        end else if (v_rgb != 0) begin
            $display("ERROR: RGB %h outside DE", v_rgb); errors++;
        end
        de_q <= v_de;
    end

    task automatic expect_frame(input integer i, input integer on);
        integer h = on ? 241 : 240, w = on ? 322 : 320, top = on ? 1 : 0, sl = on ? 3 : 1;
        if (f_slot[i] != sl) begin
            $display("ERROR: frame %0d sent slot %0d, wanted %0d", i, f_slot[i], sl); errors++;
        end
        if (f_lines[i] != h || f_w[i] != w || f_top[i] != top || f_pic[i] != 240 || fr_hs[i] != 262) begin
            $display("ERROR: frame %0d is %0d x %0d, %0d black lines above, %0d picture lines, %0d HS; wanted %0d x %0d, %0d above",
                     i, f_w[i], f_lines[i], f_top[i], f_pic[i], fr_hs[i], w, h, top);
            errors++;
        end
    endtask

    localparam integer FRAME = 432 * 262 * 14;  // 94.5 MHz cycles

    initial begin
        for (int ph = 0; ph < 14; ph++) begin
            phase = ph;
            underscan = 0;
            slot = 3'd1;
            run = 0;
            f_lines.delete(); f_w.delete(); f_top.delete(); f_pic.delete(); f_slot.delete(); fr_hs.delete();
            // let the module see a whole frame before counting
            wait (vc == 250); wait (vc == 251);
            run = 1;
            // frames as the VS pulses close them: the first is partial;
            // the setting changed mid-frame, on, off, on, off, two frames
            // each, at a line further down each time
            repeat (2 * FRAME) @(posedge clk);
            for (int k = 1; k <= 4; k++) begin
                wait (vc == 10'(30 * k + ph)); underscan = k[0];
                repeat (2 * FRAME) @(posedge clk);
            end
            wait (vc == 252);
            run = 0;
            // f[k] is the frame closed by the k-th VS after run went up
            if (f_lines.size() < 10) begin $display("ERROR: %0d frames", f_lines.size()); errors++; end
            else begin
                for (int k = 0; k <= 4; k++) begin
                    // the frame the switch fell in keeps the old size, the
                    // next takes the new one
                    if (k > 0) expect_frame(2 * k, (k - 1) % 2);
                    expect_frame(2 * k + 1, k % 2);
                end
            end
            $display("phase %2d: %0d frames; sizes %0dx%0d %0dx%0d %0dx%0d %0dx%0d %0dx%0d, slots %0d %0d %0d %0d %0d",
                     ph, f_lines.size(), f_w[1], f_lines[1], f_w[3], f_lines[3], f_w[5], f_lines[5],
                     f_w[7], f_lines[7], f_w[9], f_lines[9],
                     f_slot[1], f_slot[3], f_slot[5], f_slot[7], f_slot[9]);
        end
        // the other slots, off against 1.0.3's
        phase = 5;
        for (int s = 0; s < 3; s++) begin
            slot = 3'(s);
            repeat (FRAME) @(posedge clk);
        end
        $display("underscan off: %0d video cycles the same as 1.0.3's module, %0d not",
                 same_cycles, diff_cycles);
        if (errors == 0) $display("tb_video: PASS");
        else             $display("tb_video: FAIL, %0d errors", errors);
        $finish;
    end
endmodule

`default_nettype wire
