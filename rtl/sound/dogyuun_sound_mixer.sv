// SPDX-License-Identifier: BSD-3-Clause

module dogyuun_sound_mixer (
    input                       clk,
    input                       reset,
    input                       sample,
    input  signed [15:0]        ym_left,
    input  signed [15:0]        ym_right,
    input  signed [13:0]        oki,
    input                       ym_enable,
    input                       oki_enable,
    input                       oki_ready,
    // The game's output level in 256ths: 256 is MAME's mix exactly.
    input         [8:0]         level,
    output reg signed [15:0]    mono
);

wire signed [19:0] ym_left_ext = ym_enable ?
    {{4{ym_left[15]}}, ym_left} : 20'sd0;
wire signed [19:0] ym_right_ext = ym_enable ?
    {{4{ym_right[15]}}, ym_right} : 20'sd0;

// MAME routes both YM channels and the OKI output at 0.5. JT6295's numeric
// stream is eight times smaller, so the pre-mix shift restores that scale.
wire signed [19:0] oki_base = {{6{oki[13]}}, oki};
wire signed [19:0] oki_ext = oki_enable && oki_ready ?
    (oki_base <<< 4) : 20'sd0;
wire signed [19:0] mono_scaled =
    (ym_left_ext + ym_right_ext + oki_ext) >>> 1;

// MAME's mix leaves the games about 11 dB apart in play, and the loudest
// clips: the level brings each to one loudness before the clamp to 16 bits.
// Three registered steps after the sample strobe (the mix, the level, the
// filter and clamp), all done long before the next strobe; at 256 the
// output is the plain mix's, bit for bit.
reg signed [19:0] mix_r = 20'sd0;
reg signed [21:0] level_r = 22'sd0;
reg        [1:0]  stage = 2'd0;
wire signed [29:0] mix_level = mix_r * $signed({1'b0, level});

reg signed [21:0] previous_scaled = 22'sd0;
wire signed [22:0] filter_sum =
    {previous_scaled[21], previous_scaled} +
    {level_r[21], level_r};
wire signed [22:0] mono_filtered = filter_sum >>> 1;

function automatic signed [15:0] saturate16;
    input signed [22:0] value;
    begin
        if (value[22:15] == {8{value[15]}})
            saturate16 = value[15:0];
        else
            saturate16 = {value[22], {15{~value[22]}}};
    end
endfunction

always @(posedge clk) begin
    if (reset) begin
        stage <= 2'd0;
        mix_r <= 20'sd0;
        level_r <= 22'sd0;
        previous_scaled <= 22'sd0;
        mono <= 16'sd0;
    end else begin
        stage <= {stage[0], sample};
        if (sample)
            mix_r <= mono_scaled;
        if (stage[0])
            level_r <= mix_level[29:8];
        if (stage[1]) begin
            previous_scaled <= level_r;
            mono <= saturate16(mono_filtered);
        end
    end
end

endmodule
