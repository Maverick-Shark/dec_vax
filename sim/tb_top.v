// tb_top.v - Verilator top for the MiSTer port: vax_system + SDRAM model.
// The C++ driver (tb.cpp) plays the role of hps_io: clock, resets,
// ioctl download, ps2_key events; it also captures the video output.

`default_nettype none

module tb_top #(
	parameter integer CL_SKEW = 0,
	parameter integer TSCALE  = 16,   // disk mechanical times / 16
	parameter integer CSL_HZ  = 5000000 // the console module's time ten times
	                                    // as fast
) (
	input         clk,
	input         rst_mem,
	input         rst_sys,

	input         ioctl_download,
	input  [15:0] ioctl_index,
	input         ioctl_wr,
	input  [26:0] ioctl_addr,
	input   [7:0] ioctl_dout,
	output        ioctl_wait,

	input   [1:0] load_base,
	input         start_200,
	input         autostart,
	input   [1:0] boot_dev,         // OSD Boot Device: DBA0, DBA1, CSA1, DUA0
	input  [31:0] boot_r5,
	input   [1:0] color,
	input         kbd_es,
	input         term_7bit,
	input         uart_dz,          // the MiSTer UART is the DZ11's line 0
	input         deuna,            // the DEUNA is on the Unibus
	input         uda,              // the UDA50 too
	input         du_mech,          // its drives' mechanics take their time
	input         selftest_en,
	input         selftest_go,
	input   [2:0] rdphase_sel,
	input   [1:0] diag,
	input         cpu_8600,
	input  [15:0] sdram_sz,
	input  [64:0] rtc,
	input  [10:0] ps2_key,
	input         uart_rxd,

	output        ce_pix,
	output        hs,
	output        vs,
	output        hblank,
	output        vblank,
	output  [7:0] r,
	output  [7:0] g,
	output  [7:0] b,
	output [15:0] audio,
	output        led,
	output        led_disk,
	output        uart_txd,

	// disk images, served by tb.cpp as the HPS would
	output [31:0] dk_lba0,
	output [31:0] dk_lba1,
	output [31:0] dk_lba2,          // the console pack (vax_stx.v)
	output [31:0] dk_lba3,          // the TU78s' tapes (vax_tm78.v)
	output [31:0] dk_lba4,
	output [31:0] dk_lba5,          // the UDA50's four (vax_uda.v)
	output  [5:0] dk_blk_cnt5,
	output  [8:0] dk_rd,
	output  [8:0] dk_wr,
	input   [8:0] dk_ack,
	input  [12:0] dk_buff_addr,
	input   [7:0] dk_buff_dout,
	input         dk_buff_wr,
	output  [7:0] dk_buff_din0,
	output  [7:0] dk_buff_din1,
	output  [7:0] dk_buff_din2,
	output  [7:0] dk_buff_din3,
	output  [7:0] dk_buff_din4,
	output  [7:0] dk_buff_din5,
	input   [8:0] img_mounted,
	input         cs_wprot,         // the console RL02's WRITE PROT button
	input         con_8600,         // the 8600's own console, its switches
	input   [1:0] sw_restart,
	input         sw_disable,
	input         img_readonly,
	input  [63:0] img_size,
	output        disk_active,

	// the HPS's DDR3, with the DEUNA's mailbox: tb.cpp's (hpsddr.h)
	input   [1:0] net,
	input         ddr_busy,
	output [28:0] ddr_addr,
	input  [63:0] ddr_dout,
	input         ddr_dout_ready,
	output        ddr_rd,
	output [63:0] ddr_din,
	output  [7:0] ddr_be,
	output        ddr_we
);

	wire [12:0] sd_a;
	wire  [1:0] sd_ba;
	wire        sd_ncs, sd_nras, sd_ncas, sd_nwe, sd_dqml, sd_dqmh;
	wire [15:0] sd_dq_o, m_dq;
	wire        sd_dq_oe, m_drive;

	wire [15:0] dq_bus = m_drive ? m_dq : sd_dq_oe ? sd_dq_o : 16'h0000;

	vax_system #(.CLK_HZ(50000000), .CPB(`CLKPERBIT), .UART_CPB(434),
	             .CACHEIDX(`CACHEIDX), .TSCALE(TSCALE), .CSL_HZ(CSL_HZ)) sys (
		.clk(clk), .rst_mem(rst_mem), .rst_sys(rst_sys),
		.ioctl_download(ioctl_download), .ioctl_index(ioctl_index),
		.ioctl_wr(ioctl_wr), .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
		.ioctl_wait(ioctl_wait),
		.load_base(load_base), .start_200(start_200), .autostart(autostart),
		.boot_dev(boot_dev), .boot_r5(boot_r5),
		.color(color), .kbd_es(kbd_es), .term_7bit(term_7bit), .uart_console(1'b1),
		.uart_dz(uart_dz), .deuna(deuna),
		.ctrlp_halt(1'b1), .halt_osd(1'b0),
		.selftest_en(selftest_en), .selftest_go(selftest_go),
		.rdphase_sel(rdphase_sel), .diag(diag), .cpu_8600(cpu_8600), .sdram_sz(sdram_sz), .rtc(rtc),
		.ps2_key(ps2_key), .uart_rxd(uart_rxd), .uart_txd(uart_txd),
		.sd_a(sd_a), .sd_ba(sd_ba), .sd_ncs(sd_ncs), .sd_nras(sd_nras),
		.sd_ncas(sd_ncas), .sd_nwe(sd_nwe), .sd_dqml(sd_dqml), .sd_dqmh(sd_dqmh),
		.sd_dq_o(sd_dq_o), .sd_dq_oe(sd_dq_oe), .sd_dq_i(dq_bus),
		.ce_pix(ce_pix), .hs(hs), .vs(vs), .hblank(hblank), .vblank(vblank),
		.r(r), .g(g), .b(b), .audio(audio),
		.led_user(led), .led_disk(led_disk),
		.dk_lba0(dk_lba0), .dk_lba1(dk_lba1), .dk_rd(dk_rd[1:0]),
		.dk_wr(dk_wr[1:0]), .dk_ack(dk_ack[1:0]), .dk_buff_addr(dk_buff_addr[8:0]),
		.dk_buff_dout(dk_buff_dout), .dk_buff_wr(dk_buff_wr),
		.dk_buff_din0(dk_buff_din0), .dk_buff_din1(dk_buff_din1),
		.img_mounted(img_mounted[1:0]), .img_readonly(img_readonly),
		.img_size(img_size), .disk_active(disk_active),
		.dk_lba2(dk_lba2), .dk_rd2(dk_rd[2]), .dk_wr2(dk_wr[2]),
		.dk_ack2(dk_ack[2]), .dk_buff_din2(dk_buff_din2),
		.img_mounted2(img_mounted[2]), .cs_wprot(cs_wprot),
		.con_8600(con_8600), .sw_restart(sw_restart), .sw_disable(sw_disable),
		.tp_lba(dk_lba3), .tp_rd(dk_rd[4:3]), .tp_wr(dk_wr[4:3]),
		.tp_ack(dk_ack[4:3]), .tp_buff_din(dk_buff_din3),
		.tp_mounted(img_mounted[4:3]),
		.uda(uda), .du_mech(du_mech), .du_lba(dk_lba5),
		.du_blk_cnt(dk_blk_cnt5), .du_rd(dk_rd[8:5]), .du_wr(dk_wr[8:5]),
		.du_ack(dk_ack[8:5]), .du_buff_addr(dk_buff_addr),
		.du_buff_din(dk_buff_din5), .du_mounted(img_mounted[8:5]),
		.net(net), .ddr_busy(ddr_busy), .ddr_addr(ddr_addr),
		.ddr_dout(ddr_dout), .ddr_dout_ready(ddr_dout_ready),
		.ddr_rd(ddr_rd), .ddr_din(ddr_din), .ddr_be(ddr_be), .ddr_we(ddr_we)
	);

	// DQM_ON_A models the modules (128 MB among them) whose chips take their
	// byte masks from A11/A12 instead of the DQML/DQMH pins
`ifdef DQM_ON_A
	wire m_dqml = sd_a[11], m_dqmh = sd_a[12];
`else
	wire m_dqml = sd_dqml, m_dqmh = sd_dqmh;
`endif
	sdram_model #(.CL_SKEW(CL_SKEW)) sdram (
		.clk(clk), .a(sd_a), .ba(sd_ba), .ncs(sd_ncs), .nras(sd_nras),
		.ncas(sd_ncas), .nwe(sd_nwe), .dqml(m_dqml), .dqmh(m_dqmh),
		.dq_in(sd_dq_o), .dq_oe(sd_dq_oe), .dq_out(m_dq), .dq_drive(m_drive)
	);

	// bus contention check
	always @(negedge clk)
		if (m_drive && sd_dq_oe)
			$display("tb_top: SDRAM DQ bus contention");

	assign dk_lba4 = dk_lba3;       // both transports have the same lines
	assign dk_buff_din4 = dk_buff_din3;

endmodule

`default_nettype wire
