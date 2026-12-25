// unit_top.v - unit test top: on-screen terminal, with the processor that runs
// its program (vax_uda.v, its disk controller idle), and keyboard translator.
`default_nettype none
module unit_top (
	input         clk,
	input         rst,
	input   [7:0] rx_data,
	input         rx_valid,
	input  [10:0] ps2_key,
	input         kbd_es,
	output  [7:0] kbd_data,
	output        kbd_valid,
	output        bell,
	output  [7:0] ans_data,
	output        ans_valid,
	output        rx_ready
);
	wire ce, hs, vs, hb, vb;
	wire ckm, kpam;               // the terminal's modes, to the keyboard
	wire [7:0] r, g, b;

	vt_term term (
		.clk(clk), .rst(rst), .rx_data(rx_data), .rx_valid(rx_valid),
		.color(2'd0), .rx_ready(rx_ready), .bell(bell), .ans_data(ans_data), .ans_valid(ans_valid),
		.ans_take(1'b1), .cur_app(ckm), .kp_app(kpam),
		.io_adr(io_adr), .io_wr(io_wr), .io_rd(io_rd), .io_wdat(io_wdat),
		.io_rdat(io_rdat), .ce_pix(ce), .hs(hs), .vs(vs),
		.hblank(hb), .vblank(vb), .r(r), .g(g), .b(b)
	);

	wire [14:1] io_adr;
	wire        io_wr, io_rd;
	wire [15:0] io_wdat, io_rdat;

	vax_uda uda (
		.clk(clk), .pwr(rst), .rst(1'b0), .en(1'b0), .mech(1'b0),
		.ub_a(18'd0), .ub_c(2'd0), .ub_d(16'd0), .ub_msyn(1'b0), .ub_ssyn(),
		.ub_rd(), .ub_br(), .ub_bg(4'd0), .ub_intr(), .ub_vec(), .ub_init(1'b0),
		.dv_npr(), .dv_npg(1'b0), .dv_a(), .dv_c(), .dv_d(), .dv_msyn(),
		.dv_ssyn(1'b0), .dv_rd(16'd0),
		.sd_lba(), .sd_blk_cnt(), .sd_rd(), .sd_wr(), .sd_ack(4'd0),
		.sd_buff_addr(13'd0), .sd_buff_dout(8'd0), .sd_buff_wr(1'b0),
		.sd_buff_din(), .img_mounted(4'd0), .img_readonly(1'b0),
		.img_size(64'd0), .active(),
		.io_adr(io_adr), .io_wr(io_wr), .io_rd(io_rd), .io_wdat(io_wdat),
		.io_rdat(io_rdat)
	);

	vax_kbd kbd (
		.clk(clk), .rst(rst), .ps2_key(ps2_key), .layout_es(kbd_es),
		.ckm(ckm), .kpam(kpam), .data(kbd_data), .valid(kbd_valid)
	);
endmodule
`default_nettype wire
