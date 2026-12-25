//============================================================================
//  vax_ddrarb.v - the HPS's DDR3 for two: the DEUNA's mailbox (vax_ethmb.v,
//  port 0) and the terminals' (vax_dzmb.v, port 1).
//
//  A port asks with rd or we and keeps its address, data and byte enables
//  until its busy is low for a clock, as on MiSTer's DDRAM_* (an Avalon port
//  to the HPS's SDRAM controller); a read's quadword comes with its ready.
//  One reference at a time; when both ask, the one that did not have the
//  last. There is no reset: a read that has begun ends, and its data are not
//  taken for the next one's, whatever has become of who asked for them.
//
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_ddrarb (
	input  wire        clk,

	input  wire        rd0,
	input  wire        we0,
	input  wire [28:0] a0,
	input  wire [63:0] d0,
	output wire        busy0,
	output wire        ready0,

	input  wire        rd1,
	input  wire        we1,
	input  wire [28:0] a1,
	input  wire [63:0] d1,
	input  wire  [7:0] be1,
	output wire        busy1,
	output wire        ready1,

	input  wire        ddr_busy,
	output wire [28:0] ddr_addr,
	input  wire        ddr_dout_ready,     // (its data goes to both)
	output wire        ddr_rd,
	output wire [63:0] ddr_din,
	output wire  [7:0] ddr_be,
	output wire        ddr_we
);

	localparam [1:0] S_NONE = 2'd0, S_ASK = 2'd1, S_DATA = 2'd2;
	reg   [1:0] st;
	reg         g;                           // whose reference it is, or was
	initial begin st = S_NONE; g = 1'b0; end

	wire req0 = rd0 | we0, req1 = rd1 | we1;
	wire ask  = st == S_ASK;

	assign ddr_addr = g ? a1 : a0;
	assign ddr_din  = g ? d1 : d0;
	assign ddr_be   = g ? be1 : 8'hFF;
	assign ddr_rd   = ask && (g ? rd1 : rd0);
	assign ddr_we   = ask && (g ? we1 : we0);
	assign busy0    = !(ask && !g && !ddr_busy);
	assign busy1    = !(ask &&  g && !ddr_busy);
	assign ready0   = ddr_dout_ready && !g;
	assign ready1   = ddr_dout_ready &&  g;

	always @(posedge clk)
		case (st)
		S_NONE: if (req0 || req1) begin
			g  <= req1 && !(req0 && g);
			st <= S_ASK;
		end
		S_ASK: if (!ddr_busy)
			st <= ddr_rd ? S_DATA : S_NONE;
		S_DATA: if (ddr_dout_ready)
			st <= S_NONE;
		default: st <= S_NONE;
		endcase

endmodule

`default_nettype wire
