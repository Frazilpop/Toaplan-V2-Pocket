// The players' controls: pocket_inputs against two models, random keys,
// turned D-pads and vblanks, for all three players, on every clock.
//
//   - core_top's words before the Rapid Shot setting (1.0.2's code, copied
//     here as it stood): at R, the setting's default, they must be the same
//     on every clock from power-on.
//   - the setting as the menu gives it, a table of which key is rapid shot
//     and what X is: 0 R, 1 X, 2 R and X, 3 Off; on X, X is no longer
//     button 3. Each mode alone, then the mode changed now and again.
//
// Each pass also counts the rapid presses the board saw from each key, so
// that a pass where nothing fired is not taken for a pass.
//
//   make inputs
`timescale 1ns/1ps

module tb_inputs;
    reg clk = 1'b0;
    always #(1000.0/189.0) clk = ~clk;              // 94.5 MHz

    reg  [15:0] k1 = 16'd0, k2 = 16'd0, k3 = 16'd0;
    reg  [3:0]  d1 = 4'd0;
    reg  [1:0]  rapid = 2'd0;
    reg         vb = 1'b0;
    wire [6:0]  joy1_n, joy2_n, joy3_n;
    wire [3:0]  coin_n, start_n;

    pocket_inputs dut (
        .clk (clk), .k1 (k1), .k2 (k2), .k3 (k3), .d1 (d1), .rapid (rapid),
        .vb (vb),
        .joy1_n (joy1_n), .joy2_n (joy2_n), .joy3_n (joy3_n),
        .coin_n (coin_n), .start_n (start_n)
    );

    // ---------------------------------------------- core_top as it stood
    reg  [1:0] rapid1 = 2'd0, rapid2 = 2'd0, rapid3 = 2'd0;
    reg        vb_q = 1'b0;
    always @(posedge clk) begin
        vb_q <= vb;
        if (vb && !vb_q) begin
            rapid1 <= rapid1 + 2'd1;
            rapid2 <= rapid2 + 2'd1;
            rapid3 <= rapid3 + 2'd1;
        end
        if (!k1[9]) rapid1 <= 2'd0;
        if (!k2[9]) rapid2 <= 2'd0;
        if (!k3[9]) rapid3 <= 2'd0;
    end
    wire [2:0] rapid_b1 = {k3[9] && rapid3 == 2'd0, k2[9] && rapid2 == 2'd0,
                           k1[9] && rapid1 == 2'd0};
    wire [6:0] old1_n  = ~{k1[6:5], k1[4] | rapid_b1[0], d1[0], d1[1], d1[2], d1[3]};
    wire [6:0] old2_n  = ~{k2[6:5], k2[4] | rapid_b1[1], k2[0], k2[1], k2[2], k2[3]};
    wire [6:0] old3_n  = ~{k3[6:5], k3[4] | rapid_b1[2], k3[0], k3[1], k3[2], k3[3]};
    wire [3:0] oldc_n  = ~{1'b0, k3[14], k2[14], k1[14]};
    wire [3:0] olds_n  = ~{1'b0, k3[15], k2[15], k1[15]};

    // ---------------------------------------------- the setting, a table
    //                       mode:  0 R   1 X   2 R+X 3 Off
    localparam [3:0] R_FIRES  = 4'b0101;    // bit = mode
    localparam [3:0] X_FIRES  = 4'b0110;
    localparam [3:0] X_IS_B3  = 4'b1001;

    // frames each player's rapid key has been held, counted at vblank's start
    integer held_frames [0:2];
    reg     vb_m = 1'b0;

    function automatic [15:0] key_of(input integer p);
        key_of = (p == 0) ? k1 : (p == 1) ? k2 : k3;
    endfunction

    function automatic rkey(input [15:0] k);
        rkey = (R_FIRES[rapid] && k[9]) || (X_FIRES[rapid] && k[6]);
    endfunction

    always @(posedge clk) begin : model
        integer p;
        vb_m <= vb;
        for (p = 0; p < 3; p = p + 1)
            if (!rkey(key_of(p)))         held_frames[p] = 0;
            else if (vb && !vb_m)         held_frames[p] = held_frames[p] + 1;
    end

    // the board's word a player should see: {B3,B2,B1,up,down,left,right}, low
    function automatic [6:0] want_n(input integer p);
        reg [15:0] k;
        reg [3:0]  d;            // {right, left, down, up}
        reg        b1, b3;
        k  = key_of(p);
        d  = (p == 0) ? d1 : k[3:0];
        b1 = k[4] || (rkey(k) && (held_frames[p] % 4) == 0);
        b3 = k[6] && X_IS_B3[rapid];
        want_n = ~{b3, k[5], b1, d[0], d[1], d[2], d[3]};
    endfunction

    // ---------------------------------------------- the run
    integer errors = 0, checks = 0, clocks = 0;
    integer fired [0:2];                     // rapid presses seen (B1 rises with A up)
    integer fired_before;                    //   and before the Off pass
    reg     [2:0] b1_q = 3'd0;
    integer pass_r, pass_x;                  // presses from R, from X, this pass

    // random keys: each bit flips now and then, so a key is held over many
    // frames; vblank comes and goes every 20 to 200 clocks
    integer vb_left = 50;
    task automatic step;
        integer b;
        for (b = 0; b < 16; b = b + 1) begin
            if ($urandom_range(2999) == 0) k1[b] = ~k1[b];
            if ($urandom_range(2999) == 0) k2[b] = ~k2[b];
            if ($urandom_range(2999) == 0) k3[b] = ~k3[b];
        end
        if ($urandom_range(999) == 0) d1 = 4'($urandom_range(15));
        vb_left = vb_left - 1;
        if (vb_left == 0) begin
            vb = ~vb;
            vb_left = $urandom_range(200, 20);
        end
    endtask

    task automatic check(input bit vs_old);
        integer p;
        reg [6:0] got, w;
        for (p = 0; p < 3; p = p + 1) begin
            got = (p == 0) ? joy1_n : (p == 1) ? joy2_n : joy3_n;
            w   = want_n(p);
            checks = checks + 1;
            if (got !== w) begin
                errors = errors + 1;
                if (errors < 20)
                    $display("FAIL mode %0d clock %0d p%0d: %07b, the setting gives %07b (k %04h held %0d)",
                             rapid, clocks, p + 1, got, w, key_of(p), held_frames[p]);
            end
            // a rapid press: B1 down with A up
            if (!got[4] && !key_of(p)[4] && !b1_q[p]) begin
                fired[p] = fired[p] + 1;
                if (key_of(p)[9] && R_FIRES[rapid]) pass_r = pass_r + 1;
                if (key_of(p)[6] && X_FIRES[rapid]) pass_x = pass_x + 1;
            end
            b1_q[p] = !got[4] && !key_of(p)[4];
        end
        checks = checks + 2;
        if (coin_n !== ~{1'b0, k3[14], k2[14], k1[14]} ||
            start_n !== ~{1'b0, k3[15], k2[15], k1[15]}) begin
            errors = errors + 1;
            if (errors < 20) $display("FAIL clock %0d: coin %04b start %04b", clocks, coin_n, start_n);
        end
        if (vs_old) begin
            checks = checks + 1;
            if ({joy1_n, joy2_n, joy3_n, coin_n, start_n} !==
                {old1_n, old2_n, old3_n, oldc_n, olds_n}) begin
                errors = errors + 1;
                if (errors < 20)
                    $display("FAIL clock %0d: at R, %07b %07b %07b where 1.0.2 gave %07b %07b %07b",
                             clocks, joy1_n, joy2_n, joy3_n, old1_n, old2_n, old3_n);
            end
        end
    endtask

    task automatic run(input integer n, input integer mode, input bit vs_old,
                       input bit wander);
        integer i, e0;
        string  name, tail;
        e0 = errors; pass_r = 0; pass_x = 0;
        if (mode >= 0) rapid = mode[1:0];
        for (i = 0; i < n; i = i + 1) begin
            @(negedge clk);
            check(vs_old);
            step();
            if (wander && $urandom_range(4999) == 0) rapid = 2'($urandom_range(3));
            clocks = clocks + 1;
        end
        name = wander ? "the mode changed at random" :
               mode == 0 ? "R" : mode == 1 ? "X" : mode == 2 ? "R and X" : "Off";
        tail = "";
        if (vs_old) tail = ", the same as 1.0.2's words on every clock";
        $display("%s: %0d clocks, %0d rapid presses from R, %0d from X, %0d errors%s",
                 name, n, pass_r, pass_x, errors - e0, tail);
        if (!wander) begin
            if (R_FIRES[mode] && pass_r == 0) begin errors = errors + 1; $display("FAIL: R never fired"); end
            if (X_FIRES[mode] && pass_x == 0) begin errors = errors + 1; $display("FAIL: X never fired"); end
            if (mode == 3 && (fired[0] + fired[1] + fired[2]) != fired_before)
                begin errors = errors + 1; $display("FAIL: a rapid press at Off"); end
        end
    endtask

    initial begin
        fired[0] = 0; fired[1] = 0; fired[2] = 0;
        held_frames[0] = 0; held_frames[1] = 0; held_frames[2] = 0;
        fired_before = 0;
        run(400000, 0, 1'b1, 1'b0);
        run(400000, 1, 1'b0, 1'b0);
        run(400000, 2, 1'b0, 1'b0);
        fired_before = fired[0] + fired[1] + fired[2];
        run(400000, 3, 1'b0, 1'b0);
        run(400000, -1, 1'b0, 1'b1);
        if (errors == 0) $display("inputs: %0d checks, all pass", checks);
        else             $display("inputs: %0d of %0d checks FAIL", errors, checks);
        $finish;
    end
endmodule
