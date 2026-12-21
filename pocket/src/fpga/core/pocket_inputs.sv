// SPDX-License-Identifier: GPL-3.0-or-later
// Toaplan V2 for Analogue Pocket — the players' controls as the board takes them
//
// The three players' controls (cont_key's order, already on clk) made into
// the board's input words, with rapid shot. One module, so that the
// simulation (sim/pocket's bench, sim/batsugun --keys) runs the same code
// the Pocket does.
//
// The board's joysticks are JTFrame's {B3,B2,B1,up,down,left,right}, active
// low (dogyuun_inputs), and key[6:0] is {X,B,A,right,left,down,up}, so the
// D-pad's four bits go in reversed: A is button 1 (shot), B button 2 (bomb),
// X button 3. Select (key[14]) is the coin, Start (key[15]) is start.
// Player 1's D-pad comes in already turned for Tate (pocket_rotate, d1);
// players 2 and 3 are never turned. Player 3 is the Dock's controller 3,
// FixEight's third player.
//
// Rapid shot is button 1 pressed for one frame in four, a 15 Hz tap.
// Batsugun reads its buttons once a frame, on line 257, and in MAME a press
// every fourth frame gives the steadiest stream of shots: on alternate
// frames it fires in bursts with gaps, and slower than one in four the
// stream thins again. The phase steps at the start of vblank, line 240, so
// the read comes after the step even when the game's interrupt runs late. A
// wins: button 1 is A or the rapid press, so A and the rapid key together
// are the button held. A player's phase rests at the press while that
// player's rapid key is up, so the key fires on the frame it is pressed.
//
// The Rapid Shot setting (rapid) says which key is rapid shot:
//   0  R (key[9], trig_r1), the default
//   1  X (key[6]); X is then no longer button 3
//   2  R and X, either; X is no longer button 3
//   3  Off: R does nothing, X is button 3
// Button 3 matters to Batsugun, Dogyuun and Knuckle Bash; FixEight, Grind
// Stormer and V-V have two buttons (dogyuun_inputs keeps FixEight's third
// off).

`default_nettype none

module pocket_inputs (
    input  wire        clk,
    /* verilator lint_off UNUSEDSIGNAL */   // the keys no game uses; player 1's D-pad comes turned, as d1
    input  wire [15:0] k1, k2, k3,    // the players' controls, on clk
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire [3:0]  d1,            // player 1's D-pad, turned: {right,left,down,up}
    input  wire [1:0]  rapid,         // the Rapid Shot setting, on clk
    input  wire        vb,            // the board's vblank, on clk
    output wire [6:0]  joy1_n, joy2_n, joy3_n,
    output wire [3:0]  coin_n, start_n
);
    wire on_r = (rapid == 2'd0 || rapid == 2'd2);
    wire on_x = (rapid == 2'd1 || rapid == 2'd2);

    //                    {p3, p2, p1}: each player's rapid key held
    wire [2:0] rk = {k3[9] & on_r | k3[6] & on_x,
                     k2[9] & on_r | k2[6] & on_x,
                     k1[9] & on_r | k1[6] & on_x};

    reg  [1:0] ph1 = 2'd0, ph2 = 2'd0, ph3 = 2'd0;   // the phase, 0 pressed
    reg        vb_q = 1'b0;
    always @(posedge clk) begin
        vb_q <= vb;
        if (vb && !vb_q) begin
            ph1 <= ph1 + 2'd1;
            ph2 <= ph2 + 2'd1;
            ph3 <= ph3 + 2'd1;
        end
        if (!rk[0]) ph1 <= 2'd0;
        if (!rk[1]) ph2 <= 2'd0;
        if (!rk[2]) ph3 <= 2'd0;
    end

    wire [2:0] b1 = rk & {ph3 == 2'd0, ph2 == 2'd0, ph1 == 2'd0};
    wire [2:0] b3 = {k3[6], k2[6], k1[6]} & {3{!on_x}};

    assign joy1_n  = ~{b3[0], k1[5], k1[4] | b1[0], d1[0], d1[1], d1[2], d1[3]};
    assign joy2_n  = ~{b3[1], k2[5], k2[4] | b1[1], k2[0], k2[1], k2[2], k2[3]};
    assign joy3_n  = ~{b3[2], k3[5], k3[4] | b1[2], k3[0], k3[1], k3[2], k3[3]};
    assign coin_n  = ~{1'b0, k3[14], k2[14], k1[14]};
    assign start_n = ~{1'b0, k3[15], k2[15], k1[15]};
endmodule

`default_nettype wire
