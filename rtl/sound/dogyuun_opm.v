// SPDX-License-Identifier: BSD-3-Clause
//
// Dogyuun-facing adapter for the IKAOPM YM2151 implementation.

module dogyuun_opm (
    input                     rst,
    input                     clk,
    input                     cen,
    input                     cs_n,
    input                     wr_n,
    input                     a0,
    input              [7:0]  din,
    output             [7:0]  dout,
    output                    sample,
    output signed      [15:0] left,
    output signed      [15:0] right,

    // Save states (tools/patches/IKAOPM-state.patch): all that runs
    // beside the registers in a 164-bit chain (the timing generator, the timers,
    // the envelopes' clock, the LFO, the noise), a write still being taken, and
    // the timing generator's phase as it runs. With cen held.
    input                     ss_sh,
    input                     ss_si,
    output                    ss_so,
    input                     ss_srst,
    output                    ss_busy,
    output             [6:0]  ss_phase
);

wire sample_left;
wire read_n = cs_n | ~wr_n;

IKAOPM #(
    .FULLY_SYNCHRONOUS(1),
    .FAST_RESET(1),
    .USE_BRAM(1)
) u_opm (
    .i_EMUCLK        ( clk          ),
    .i_phiM_PCEN_n   ( ~cen         ),
    .i_IC_n          ( ~rst         ),
    .o_phi1          (              ),
    .i_CS_n          ( cs_n         ),
    .i_RD_n          ( read_n       ),
    .i_WR_n          ( wr_n         ),
    .i_A0            ( a0           ),
    .i_D             ( din          ),
    .o_D             ( dout         ),
    .o_D_OE          (              ),
    .o_CT2           (              ),
    .o_CT1           (              ),
    .o_IRQ_n         (              ),
    .o_SH1           (              ),
    .o_SH2           (              ),
    .o_SO            (              ),
    .o_EMU_R_SAMPLE  (              ),
    .o_EMU_R_EX      (              ),
    .o_EMU_R         ( right        ),
    .o_EMU_L_SAMPLE  ( sample_left  ),
    .o_EMU_L_EX      (              ),
    .o_EMU_L         ( left         ),
    .i_SS_SH         ( ss_sh        ),
    .i_SS_SI         ( ss_si        ),
    .o_SS_SO         ( ss_so        ),
    .i_SS_RST        ( ss_srst      ),
    .o_SS_BUSY       ( ss_busy      ),
    .o_SS_PHASE      ( ss_phase     )
);

// IKAOPM updates the other channel before the selected channel strobe.
assign sample = sample_left;

endmodule
