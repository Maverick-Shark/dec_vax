// dz_cables.v - what the CPU bench has at the other end of the DZ11's lines
// 1-7 (vax_dz11.v): null modems between lines 1 and 2, 3 and 4, 5 and 6, and
// line 7's plugged into itself. What one line sends the other receives; one's
// DTR is the other's carrier, and its break bit the other's ring - which a
// null modem has not, but t107 looks at that input too - and a break, which
// arrives as one character 0 with a framing error (lr_ch<8>).
//
// A receiver that is behind has one character waiting, as vax_dzmb.v has;
// the next one takes its place (over is set: it should not happen between
// lines of one speed).
//
// SPDX-License-Identifier: BSD-2-Clause

`default_nettype none

module dz_cables (
	input  wire        clk,
	input  wire        rst,
	input  wire        lt_stb,
	input  wire  [2:0] lt_line,
	input  wire  [7:0] lt_ch,
	output reg   [7:1] lr_v,
	input  wire  [2:0] lr_line,
	output wire  [8:0] lr_ch,
	input  wire        lr_ack,
	output wire  [7:1] co,
	output wire  [7:1] ri,
	input  wire  [7:0] dtr,
	input  wire  [7:0] brk,
	output reg         over
);
	function [2:0] other;
		input [2:0] k;
		other = (k == 3'd7) ? 3'd7 : k[0] ? k + 3'd1 : k - 3'd1;
	endfunction

	assign co = {dtr[7], dtr[5], dtr[6], dtr[3], dtr[4], dtr[1], dtr[2]};
	assign ri = {brk[7], brk[5], brk[6], brk[3], brk[4], brk[1], brk[2]};

	reg [8:0] c [0:7];
	assign lr_ch = c[lr_line];
	reg [7:0] brk_q;
	integer k;

	initial begin lr_v = 7'd0; over = 1'b0; brk_q = 8'd0; end

	always @(posedge clk) begin
		brk_q <= brk;
		if (lr_ack) lr_v[lr_line] <= 1'b0;
		for (k = 1; k < 8; k = k + 1)
			if (brk[k] && !brk_q[k]) begin
				c[other(k[2:0])] <= 9'h100;
				lr_v[other(k[2:0])] <= 1'b1;
			end
		if (lt_stb) begin
			c[other(lt_line)] <= {1'b0, lt_ch};
			lr_v[other(lt_line)] <= 1'b1;
			if (lr_v[other(lt_line)] && !(lr_ack && lr_line == other(lt_line)))
				over <= 1'b1;
		end
		if (rst) begin lr_v <= 7'd0; over <= 1'b0; end
	end
endmodule

`default_nettype wire
