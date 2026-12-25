// dz_top.v - the DZ11 (vax_dz11.v), its terminals' mailbox (vax_dzmb.v) and
// the arbiter of the DDR3 (vax_ddrarb.v) alone, for dz_tb.cpp, which plays
// the VAX's Unibus on one side, the HPS on the other, and the DEUNA's mailbox
// as somebody else who wants the DDR3. For the DZ11 a second has 2 million
// clocks (9600 baud: 208 a bit, 19200: 112), and the mailbox looks every 200.

`default_nettype none

module dz_top (
	input  wire         clk,
	input  wire         rst,

	input  wire  [17:0] ub_a,
	input  wire   [1:0] ub_c,
	input  wire  [15:0] ub_d,
	input  wire         ub_msyn,
	output wire         ub_ssyn,
	output wire  [15:0] ub_rd,
	output wire   [3:0] ub_br,
	input  wire   [3:0] ub_bg,
	output wire         ub_intr,
	output wire  [15:0] ub_vec,
	input  wire         ub_init,

	input  wire         rd0,
	input  wire         we0,
	input  wire  [28:0] a0,
	input  wire  [63:0] d0,
	output wire         busy0,
	output wire         ready0,

	input  wire         ddr_busy,
	output wire  [28:0] ddr_addr,
	input  wire  [63:0] ddr_dout,
	input  wire         ddr_dout_ready,
	output wire         ddr_rd,
	output wire  [63:0] ddr_din,
	output wire   [7:0] ddr_be,
	output wire         ddr_we
);
	wire        lt_stb, lr_ack, rd1, we1, busy1, ready1, txd, dtr0;
	wire  [2:0] lt_line, lr_line;
	wire  [7:0] lt_ch, be1;
	wire  [8:0] lr_ch;
	wire  [7:1] lr_v, co, ri;
	wire [63:0] lines, d1;
	wire [28:0] a1;

	vax_dz11 #(.CLK_HZ(2000000)) dz (
		.clk(clk), .rst(rst),
		.ub_a(ub_a), .ub_c(ub_c), .ub_d(ub_d), .ub_msyn(ub_msyn),
		.ub_ssyn(ub_ssyn), .ub_rd(ub_rd), .ub_br(ub_br), .ub_bg(ub_bg),
		.ub_intr(ub_intr), .ub_vec(ub_vec), .ub_init(ub_init),
		.txd(txd), .rxd(txd), .dtr0(dtr0), .co0(dtr0),
		.lt_stb(lt_stb), .lt_line(lt_line), .lt_ch(lt_ch),
		.lr_v(lr_v), .lr_line(lr_line), .lr_ch(lr_ch), .lr_ack(lr_ack),
		.co(co), .ri(ri), .lines(lines)
	);

	vax_dzmb #(.T_POLL(16'd200)) mb (
		.clk(clk), .rst(rst),
		.lt_stb(lt_stb), .lt_line(lt_line), .lt_ch(lt_ch),
		.lr_v(lr_v), .lr_line(lr_line), .lr_ch(lr_ch), .lr_ack(lr_ack),
		.co(co), .ri(ri), .lines(lines),
		.ddr_busy(busy1), .ddr_addr(a1), .ddr_dout(ddr_dout),
		.ddr_dout_ready(ready1), .ddr_rd(rd1), .ddr_din(d1), .ddr_be(be1),
		.ddr_we(we1)
	);

	vax_ddrarb arb (
		.clk(clk),
		.rd0(rd0), .we0(we0), .a0(a0), .d0(d0), .busy0(busy0), .ready0(ready0),
		.rd1(rd1), .we1(we1), .a1(a1), .d1(d1), .be1(be1), .busy1(busy1),
		.ready1(ready1),
		.ddr_busy(ddr_busy), .ddr_addr(ddr_addr),
		.ddr_dout_ready(ddr_dout_ready), .ddr_rd(ddr_rd), .ddr_din(ddr_din),
		.ddr_be(ddr_be), .ddr_we(ddr_we)
	);
endmodule

`default_nettype wire
