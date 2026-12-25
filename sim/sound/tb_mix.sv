// SPDX-License-Identifier: GPL-3.0-or-later
// The sound mixer's level (make mix): dogyuun_sound_mixer against the mixer
// as 1.0.2 had it (dogyuun_sound_mixer_ref, from git) at level 256, sample
// for sample, and against a model of the level at every other setting. Random
// YM and OKI words, full-scale runs to drive the clamp, the enables and
// oki_ready toggling, samples at an irregular pace.

`timescale 1ns/1ps

module tb_mix;

reg clk = 1'b0;
always #5 clk = ~clk;

reg               reset = 1'b1;
reg               sample = 1'b0;
reg signed [15:0] ym_left = 16'sd0, ym_right = 16'sd0;
reg signed [13:0] oki = 14'sd0;
reg               ym_enable = 1'b1, oki_enable = 1'b1, oki_ready = 1'b1;
reg        [8:0]  level = 9'd256;
wire signed [15:0] mono, mono_ref;

dogyuun_sound_mixer dut (
    .clk(clk), .reset(reset), .sample(sample),
    .ym_left(ym_left), .ym_right(ym_right), .oki(oki),
    .ym_enable(ym_enable), .oki_enable(oki_enable), .oki_ready(oki_ready),
    .level(level), .mono(mono));

dogyuun_sound_mixer_ref ref_mix (
    .clk(clk), .reset(reset), .sample(sample),
    .ym_left(ym_left), .ym_right(ym_right), .oki(oki),
    .ym_enable(ym_enable), .oki_enable(oki_enable), .oki_ready(oki_ready),
    .mono(mono_ref));

// The model: MAME's mix, times level / 256 rounded down, the two-sample
// average rounded down, clamped to 16 bits.
longint prev_model;
function automatic longint floor_div(longint a, longint b);
    floor_div = (a >= 0) ? a / b : -((-a + b - 1) / b);
endfunction
function automatic int clamp16(longint v);
    clamp16 = v > 32767 ? 32767 : v < -32768 ? -32768 : int'(v);
endfunction

int errors = 0, checks = 0, clipped = 0;

task automatic one_sample(input bit full_scale, input bit check_ref);
    longint mix, lv, expect_v;
    int gap;
    // new inputs
    if (full_scale) begin
        ym_left  = ($urandom_range(0, 1) != 0) ? 16'sh7fff : 16'sh8000;
        ym_right = ym_left;
        oki      = ym_left[15] ? 14'sh2000 : 14'sh1fff;
    end else begin
        ym_left  = 16'($urandom);
        ym_right = 16'($urandom);
        oki      = 14'($urandom);
    end
    if ($urandom_range(0, 15) == 0) ym_enable  = ~ym_enable;
    if ($urandom_range(0, 15) == 0) oki_enable = ~oki_enable;
    if ($urandom_range(0, 15) == 0) oki_ready  = ~oki_ready;
    @(negedge clk);
    sample = 1'b1;
    @(negedge clk);
    sample = 1'b0;
    // inputs may move between strobes, as the chips' outputs do
    gap = $urandom_range(4, 80);
    repeat (gap) begin
        @(negedge clk);
        if ($urandom_range(0, 7) == 0) begin
            ym_left = 16'($urandom); ym_right = 16'($urandom); oki = 14'($urandom);
        end
    end
    // what the strobe took
    mix = longint'(dut.mix_r);
    lv = floor_div(mix * longint'(level), 256);
    expect_v = longint'(clamp16(floor_div(prev_model + lv, 2)));
    prev_model = lv;
    checks++;
    if (expect_v == 32767 || expect_v == -32768) clipped++;
    if (mono !== 16'(expect_v)) begin
        if (errors < 10) $display("level %0d: mix %0d, model %0d, mixer %0d", level, mix, expect_v, mono);
        errors++;
    end
    if (check_ref && mono !== mono_ref) begin
        if (errors < 10) $display("level 256: mixer %0d, 1.0.2's %0d", mono, mono_ref);
        errors++;
    end
endtask

// mix_r is checked against the model's own mix once, here, so the model's
// level and filter are what is tested above
task automatic check_mix_r;
    longint m;
    m = (ym_enable ? longint'(ym_left) : 0) + (ym_enable ? longint'(ym_right) : 0) +
        ((oki_enable && oki_ready) ? longint'(oki) * 16 : 0);
    m = floor_div(m, 2);
    if (longint'(dut.mix_r) != m) begin
        if (errors < 10) $display("mix_r %0d, model %0d", dut.mix_r, m);
        errors++;
    end
endtask

initial begin
    repeat (4) @(negedge clk);
    reset = 1'b0;
    prev_model = 0;
    // level 256: the 1.0.2 mixer's output, sample for sample
    level = 9'd256;
    for (int i = 0; i < 200000; i++) one_sample(i % 50 >= 45, 1'b1);
    $display("level 256: %0d samples against 1.0.2's mixer, %0d clamped", checks, clipped);
    // every level: the model (the board's own five first)
    for (int l = -5; l < 512; l++) begin
        level = l == -5 ? 9'd181 : l == -4 ? 9'd105 : l == -3 ? 9'd94 : l == -2 ? 9'd106 : l == -1 ? 9'd322 : 9'(l);
        reset = 1'b1; repeat (3) @(negedge clk); reset = 1'b0;
        prev_model = 0;
        for (int i = 0; i < (l < 0 ? 100000 : 2000); i++) begin
            one_sample(i % 40 >= 36, 1'b0);
            if (i % 97 == 0) begin
                // hold the inputs still one strobe to read mix_r against them
                @(negedge clk); sample = 1'b1; @(negedge clk); sample = 1'b0;
                repeat (4) @(negedge clk);
                check_mix_r();
                prev_model = floor_div(longint'(dut.mix_r) * longint'(level), 256);
            end
        end
    end
    $display("every level 0-511: %0d samples checked in all, %0d clamped", checks, clipped);
    if (errors != 0) begin
        $display("mix: FAIL, %0d differences", errors);
        $fatal(1);
    end
    $display("mix: PASS");
    $finish;
end

endmodule
