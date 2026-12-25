// net_top.v - the DEUNA (vax_deuna.v) and its mailbox (vax_ethmb.v) alone,
// for net_tb.cpp, which plays the VAX's Unibus on one side and the HPS on
// the other. Its times are short: a self-test of 2000 clocks, seconds of
// 20000, a system ID message every 9 of them, 50000 clocks until a full
// transmit ring says that nobody is there.

`default_nettype none

module net_top (
	input  wire         clk,
	input  wire         pwr,
	input  wire         rst,
	input  wire         en,
	input  wire   [1:0] net,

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
	output wire         dv_npr,
	input  wire         dv_npg,
	output wire  [17:0] dv_a,
	output wire   [1:0] dv_c,
	output wire  [15:0] dv_d,
	output wire         dv_msyn,
	input  wire         dv_ssyn,
	input  wire  [15:0] dv_rd,

	input  wire         ddr_busy,
	output wire  [28:0] ddr_addr,
	input  wire  [63:0] ddr_dout,
	input  wire         ddr_dout_ready,
	output wire         ddr_rd,
	output wire  [63:0] ddr_din,
	output wire   [7:0] ddr_be,
	output wire         ddr_we
);
	assign ddr_be = 8'hFF;
	wire [11:0] fb_ad, tx_len, rx_len;
	wire  [7:0] fb_wd, fb_rd;
	wire        fb_we, tx_req, tx_ack, rx_req, rx_ack, prom;
	wire [47:0] mac, phys;

	vax_deuna #(.CLK_HZ(50000000), .CLK_SEC(20000), .T_SELFTEST(32'd2000),
	            .T_SYSID(10'd9)) de (
		.clk(clk), .pwr(pwr), .rst(rst), .en(en),
		.ub_a(ub_a), .ub_c(ub_c), .ub_d(ub_d), .ub_msyn(ub_msyn),
		.ub_ssyn(ub_ssyn), .ub_rd(ub_rd), .ub_br(ub_br), .ub_bg(ub_bg),
		.ub_intr(ub_intr), .ub_vec(ub_vec), .ub_init(ub_init),
		.dv_npr(dv_npr), .dv_npg(dv_npg), .dv_a(dv_a), .dv_c(dv_c),
		.dv_d(dv_d), .dv_msyn(dv_msyn), .dv_ssyn(dv_ssyn), .dv_rd(dv_rd),
		.fb_ad(fb_ad), .fb_wd(fb_wd), .fb_we(fb_we), .fb_rd(fb_rd),
		.tx_req(tx_req), .tx_len(tx_len), .tx_ack(tx_ack), .tx_fail(1'b0),
		.rx_req(rx_req), .rx_len(rx_len), .rx_ack(rx_ack),
		.mac(mac), .phys(phys), .prom(prom)
	);

	vax_ethmb #(.T_POLL(16'd100), .T_FULL(24'd50000)) mb (
		.clk(clk), .rst(pwr), .en(en), .net(net),
		.mac(mac), .phys(phys), .prom(prom),
		.fb_ad(fb_ad), .fb_wd(fb_wd), .fb_we(fb_we), .fb_rd(fb_rd),
		.tx_req(tx_req), .tx_len(tx_len), .tx_ack(tx_ack),
		.rx_req(rx_req), .rx_len(rx_len), .rx_ack(rx_ack),
		.ddr_busy(ddr_busy), .ddr_addr(ddr_addr), .ddr_dout(ddr_dout),
		.ddr_dout_ready(ddr_dout_ready), .ddr_rd(ddr_rd), .ddr_din(ddr_din),
		.ddr_we(ddr_we)
	);
endmodule

`default_nettype wire
