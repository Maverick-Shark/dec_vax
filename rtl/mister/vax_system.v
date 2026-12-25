//============================================================================
//  vax_system.v - everything of the MiSTer core below the emu/hps_io layer.
//
//    vax_core     r-vax CPU + M10K cache + 32 MB SDRAM + SBI stubs
//    vax_selftest power-on SDRAM test and banner (owns memory, CPU in reset)
//    loader       HPS file download (OSD "Load Program") into SDRAM
//    autostart    types FR<addr><CR>G into the console monitor after a load;
//                 after a boot (OSD "Boot", VMB.EXE loaded at 200) it
//                 deposits the registers the 8600 console gives VMB first
//    vax_kbd      USB keyboard -> ASCII -> console receive line (TTI)
//    vt_term      console transmit line (TTO) -> on-screen terminal; its
//                 program runs on the UDA50's processor (vax_uda.v)
//    UART bridge  the same console on the MiSTer UART at 115200 baud, or
//                 (OSD) the DZ11's line 0 there instead
//    beeper       BEL -> short tone on the audio output
//
//  Console wiring: the r-vax console is a serial line inside the CPU
//  (constx/consrx on IPRs 20h-23h). Its bit rate is set by CLKPERBIT and is
//  deliberately fast here - it never leaves the FPGA, and a slow line would
//  only make the screen crawl. When the terminal falls behind it holds the
//  transmitter (tto_hold). The MiSTer UART, which does leave the FPGA,
//  gets its own pair of 115200 baud converters with FIFOs - or, with
//  uart_dz, it is the DZ11's line 0 (vax_dz11.v, on the Unibus): a second
//  terminal line at the speed and format the operating system gives it,
//  wired as a local line (its carrier always on, its DTR not passed on).
//  The DZ11's lines 1-7 go through a mailbox in the HPS's DDR3 (vax_dzmb.v)
//  to a program on MiSTer's Linux, which has the terminals: telnet sessions.
//
//  The DEUNA (vax_deuna.v, on the Unibus) is there when deuna is on (the
//  OSD); its frames go through a mailbox in the HPS's DDR3 (vax_ethmb.v,
//  the ddr_* ports, which vax_ddrarb.v shares out) to another, which takes
//  them to the network. With no such program they are gone once sent, as on
//  a segment where no other station answers.
//
//  Part of the MiSTer port of r-vax (VAX CPU in Verilog by Anders Magnusson).
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_system #(
	parameter CLK_HZ   = 50000000,
	parameter CPB      = 16,        // internal console bit period - 1
	parameter UART_CPB = 434,       // 115200 baud at 50 MHz
	parameter CACHEIDX = 10,
	parameter TSCALE   = 1,         // disk mechanical times / TSCALE (simulation)
	parameter CSL_HZ   = CLK_HZ     // the console module's clock (simulation)
) (
	input             clk,
	input             rst_mem,      // power-up reset (PLL not locked)
	input             rst_sys,      // user reset (OSD / button)

	// HPS download
	input             ioctl_download,
	input      [15:0] ioctl_index,
	input             ioctl_wr,
	input      [26:0] ioctl_addr,
	input       [7:0] ioctl_dout,
	output            ioctl_wait,

	// options
	input       [1:0] load_base,    // 0: 0x1000, 1: 0x0, 2: 0x200, 3: 0x10000
	input             start_200,    // start at 0x200 instead of the load address
	input             autostart,
	input       [1:0] boot_dev,     // OSD Boot: 0 DBA0, 1 DBA1 (the RP07
	                                // units), 2 CSA1 (the console RL02),
	                                // 3 DUA0 (the UDA50's unit 0)
	input      [31:0] boot_r5,      // OSD Boot: VMB's boot flags (R5)
	input       [1:0] color,
	input             kbd_es,
	input             term_7bit,    // the terminal takes 7 bits and parity
	input             uart_console,
	input             uart_dz,      // the MiSTer UART is the DZ11's line 0
	input             deuna,        // the DEUNA is on the Unibus
	input             ctrlp_halt,   // Ctrl+P halts the CPU instead of being typed
	input             halt_osd,     // one clock pulse: halt the CPU (OSD)
	input             selftest_en,
	input             selftest_go,  // one clock pulse: run the test again
	input       [2:0] rdphase_sel,  // 0 = calibrated, 1..4 = force phase 0..3
	input       [1:0] diag,         // fault finding: <0> cache off, <1> TB off
	input             cpu_8600,     // the CPU at a real VAX 8600's speed (OSD)
	input      [15:0] sdram_sz,
	input      [64:0] rtc,          // hps_io RTC: the time of day, local, BCD

	input      [10:0] ps2_key,
	input             uart_rxd,
	output            uart_txd,

	// SDRAM (split data bus)
	output     [12:0] sd_a,
	output      [1:0] sd_ba,
	output            sd_ncs,
	output            sd_nras,
	output            sd_ncas,
	output            sd_nwe,
	output            sd_dqml,
	output            sd_dqmh,
	output     [15:0] sd_dq_o,
	output            sd_dq_oe,
	input      [15:0] sd_dq_i,

	// disk images: hps_io block devices 0 and 1 (RP07 units 0 and 1)
	output     [31:0] dk_lba0,
	output     [31:0] dk_lba1,
	output      [1:0] dk_rd,
	output      [1:0] dk_wr,
	input       [1:0] dk_ack,
	input       [8:0] dk_buff_addr,
	input       [7:0] dk_buff_dout,
	input             dk_buff_wr,
	output      [7:0] dk_buff_din0,
	output      [7:0] dk_buff_din1,
	input       [1:0] img_mounted,
	input             img_readonly,
	input      [63:0] img_size,
	output            disk_active,

	// the console pack: hps_io block device 2, the console's RL02
	// (vax_stx.v)
	output     [31:0] dk_lba2,
	output            dk_rd2,
	output            dk_wr2,
	input             dk_ack2,
	output      [7:0] dk_buff_din2,
	input             img_mounted2,
	input             cs_wprot,      // its WRITE PROT button (OSD)
	// the console (OSD, taken at a reset): the monitor, or the 8600's own,
	// DEC's console program on the module's T-11 (vax_csl.v), and the front
	// panel's switches
	input             con_8600,
	input       [1:0] sw_restart,    // 0 Halt, 1 Boot, 2 Restart/Boot,
	                                 // 3 Restart/Halt
	input             sw_disable,    // Local/Disable instead of Local

	// the tapes: hps_io block devices 3 and 4, the TU78 transports
	// (vax_tm78.v); the other signals are the RP07s' as well
	output     [31:0] tp_lba,
	output      [1:0] tp_rd,
	output      [1:0] tp_wr,
	input       [1:0] tp_ack,
	output      [7:0] tp_buff_din,
	input       [1:0] tp_mounted,

	// the UDA50 (vax_uda.v): on, and its drives' mechanics take their time
	// (the OSD); its images, hps_io block devices 5 to 8, up to sixteen
	// blocks at a time; the other signals are the RP07s' as well
	input             uda,
	input             du_mech,
	output     [31:0] du_lba,
	output      [5:0] du_blk_cnt,
	output      [3:0] du_rd,
	output      [3:0] du_wr,
	input       [3:0] du_ack,
	input      [12:0] du_buff_addr,
	output      [7:0] du_buff_din,
	input       [3:0] du_mounted,

	// the network the DEUNA is on (the OSD), and the HPS's DDR3, where its
	// frames go (vax_ethmb.v) and the DZ11's lines 1-7 (vax_dzmb.v):
	// MiSTer's DDRAM_*
	input       [1:0] net,
	input             ddr_busy,
	output     [28:0] ddr_addr,
	input      [63:0] ddr_dout,
	input             ddr_dout_ready,
	output            ddr_rd,
	output     [63:0] ddr_din,
	output      [7:0] ddr_be,
	output            ddr_we,

	// video
	output            ce_pix,
	output            hs,
	output            vs,
	output            hblank,
	output            vblank,
	output      [7:0] r,
	output      [7:0] g,
	output      [7:0] b,

	output     [15:0] audio,
	output            led_user,
	output            led_disk
);

	wire mem_ready;
	wire cpu_halted;
	reg  halt_req;      // Ctrl+P / OSD halt, one clock (see the console input)
	reg  con_boot;      // a boot begins: the console's COLD flag, one clock

	// ------------------------------------------------------------ time of year
	// TODR at power-up from MiSTer's real-time clock, as the 8600's
	// battery-backed TOY clock would have kept it (vax_toy.v)
	wire        todr_ld;
	wire [31:0] todr_val;
	vax_toy toy(
		.clk (clk),
		.rtc (rtc),
		.ld  (todr_ld),
		.val (todr_val)
	);

	// ------------------------------------------------------------ loader
	// ioctl_index 1: OSD Load Program, at the OSD's load address;
	// ioctl_index 2: OSD Boot - VMB.EXE, at 200 as the 8600 console loads it
	// (EK-V8600-OG chapter 3), then started as the console starts it.
	wire        ldr_boot = (ioctl_index[5:0] == 6'd2);
	wire        ldr_go = ioctl_download && (ioctl_index[5:0] == 6'd1 || ldr_boot);
	reg         ldr_stb, ldr_busy;
	reg  [22:0] ldr_adr;
	reg   [3:0] ldr_sel;
	reg  [31:0] ldr_dat;
	reg  [24:0] base;

	always @* begin
		if (ldr_boot)
			base = 25'h0000200;
		else case (load_base)
		2'd0: base = 25'h0001000;
		2'd1: base = 25'h0000000;
		2'd2: base = 25'h0000200;
		default: base = 25'h0010000;
		endcase
	end

	wire [24:0] ldr_byte_addr = base + ioctl_addr[24:0];

	initial begin
		ldr_stb  = 1'b0;
		ldr_busy = 1'b0;
	end

	assign ioctl_wait = ldr_busy;

	// ------------------------------------------------------------ self test
	wire        st_busy, st_fail;
	wire  [1:0] st_phase, st_best;
	wire        st_req, st_we;
	wire [22:0] st_adr;
	wire [31:0] st_dat;
	wire  [3:0] st_sel;
	wire  [7:0] st_char;
	wire        st_stb;
	wire        term_ready;

	// ------------------------------------------------- memory port arbitration
	wire        dma_en = ldr_go | ldr_busy | st_busy | st_pending;
	wire        dma_done;
	wire [31:0] dma_rdat;
	wire  [1:0] dma_ridx;
	wire        dma_rstb;

	wire        dma_req = st_busy ? st_req : ldr_stb;
	wire        dma_we  = st_busy ? st_we  : 1'b1;
	wire [22:0] dma_adr = st_busy ? st_adr : ldr_adr;
	wire [31:0] dma_dat = st_busy ? st_dat : ldr_dat;
	wire  [3:0] dma_sel = st_busy ? st_sel : ldr_sel;

	always @(posedge clk) begin
		if (ldr_stb && dma_done) begin
			ldr_stb  <= 1'b0;
			ldr_busy <= 1'b0;
		end
		// accept on the completion cycle too: ldr_busy still reads 1 there
		if (ldr_go && ioctl_wr && (!ldr_busy || (ldr_stb && dma_done))) begin
			ldr_adr  <= ldr_byte_addr[24:2];
			ldr_sel  <= 4'b0001 << ldr_byte_addr[1:0];
			ldr_dat  <= {4{ioctl_dout}};
			ldr_stb  <= 1'b1;
			ldr_busy <= 1'b1;
		end
	end

	// ------------------------------------------------------------ resets
	reg  rst_cpu;
	initial rst_cpu = 1'b1;
	always @(posedge clk)
		rst_cpu <= rst_mem | rst_sys | ~mem_ready | dma_en;

	reg  rst_term;
	initial rst_term = 1'b1;
	always @(posedge clk)
		rst_term <= rst_mem | rst_sys;

	// When to run the power-on test. MiSTer Main, when it starts the core,
	// sends the SDRAM module size and a few microseconds later sets status[0]
	// (our rst_sys) and holds it while it loads the saved OSD settings. The
	// terminal is reset with rst_sys, so a banner printed in that window is
	// wiped - that is what cut the first line short. So the test waits until
	// the size is known (or has not come for 2 s) AND rst_sys has then been
	// low for 50 ms. That also means the saved "Power-on Memory Test" setting
	// is in place before the test looks at it.
	localparam [26:0] SZ_TIMEOUT = 2 * CLK_HZ;    // 2 s
	/* verilator lint_off WIDTHTRUNC */
	localparam [22:0] RST_QUIET  = CLK_HZ / 20;   // 50 ms
	/* verilator lint_on WIDTHTRUNC */

	reg  [26:0] sz_wait;
	reg  [22:0] quiet;
	reg         st_armed, st_start;
	initial begin
		sz_wait = 27'd0; quiet = 23'd0; st_armed = 1'b1; st_start = 1'b0;
	end

	wire sz_known = sdram_sz[15] || (sz_wait == SZ_TIMEOUT);

	always @(posedge clk) begin
		if (rst_mem || !mem_ready)
			sz_wait <= 27'd0;
		else if (sz_wait != SZ_TIMEOUT)
			sz_wait <= sz_wait + 27'd1;

		// counts only while the size is known and the core is out of reset
		if (rst_mem || rst_sys || !sz_known)
			quiet <= 23'd0;
		else if (quiet != RST_QUIET)
			quiet <= quiet + 23'd1;
	end

	// A program download before the power-on test has started (not something
	// MiSTer does on its own; boot.rom files come with ioctl_index 0, which
	// the loader ignores) cancels the test, which would overwrite it.
	reg st_cancel;
	initial st_cancel = 1'b0;

	always @(posedge clk) begin
		st_start  <= 1'b0;
		st_cancel <= 1'b0;
		if (rst_mem)
			st_armed <= 1'b1;
		else if (st_armed) begin
			if (ldr_go) begin
				st_cancel <= 1'b1;
				st_armed  <= 1'b0;
			end else if (mem_ready && quiet == RST_QUIET) begin
				st_start <= 1'b1;
				st_armed <= 1'b0;
			end
		end else if (selftest_go && !ldr_go && !ldr_busy)
			st_start <= 1'b1;
	end

	// The test must own the bus from the moment it is asked for, not from the
	// moment it reports busy, or the CPU gets two clocks of bus access in
	// between. st_pending closes that window. It is set from power-up, so the
	// CPU stays in reset until the power-on test has run (or been cancelled).
	reg st_pending;
	initial st_pending = 1'b1;
	always @(posedge clk)
		if (rst_mem)        st_pending <= 1'b1;
		else if (st_start)  st_pending <= 1'b1;
		else if (st_busy)   st_pending <= 1'b0;
		else if (st_cancel) st_pending <= 1'b0;

	vax_selftest selftest (
		.clk      (clk),
		.rst      (rst_mem),
		.start    (st_start),
		.enable   (selftest_en),
		.sdram_sz (sdram_sz),

		.busy     (st_busy),
		.fail     (st_fail),
		.phase    (st_phase),
		.best_phase (st_best),

		.req      (st_req),
		.req_we   (st_we),
		.req_adr  (st_adr),
		.req_dat  (st_dat),
		.req_sel  (st_sel),
		.req_done (dma_done),
		.rd_dat   (dma_rdat),
		.rd_idx   (dma_ridx),
		.rd_stb   (dma_rstb),

		.tx_data  (st_char),
		.tx_stb   (st_stb),
		.tx_ready (term_ready)
	);

	// ------------------------------------------------------------ VAX
	// While the test is sweeping, it owns the phase; afterwards the core uses
	// the calibrated one unless the OSD forces a particular setting.
	wire [2:0] sel_m1  = rdphase_sel - 3'd1;
	wire [1:0] rdphase = st_busy      ? st_phase
	                   : |rdphase_sel ? sel_m1[1:0]
	                                  : st_best;

	wire tti_rx, tto_tx;

	wire       dz_txd;           // the DZ11's line 0 (the MiSTer UART, OSD)

	// its lines 1-7 (to vax_dzmb.v)
	wire        tt_tstb, tt_rack;
	wire  [2:0] tt_tline, tt_rline;
	wire  [7:0] tt_tch;
	wire  [8:0] tt_rch;
	wire  [7:1] tt_rv, tt_co, tt_ri;
	wire [63:0] tt_lines;

	// the 8600's own console: chosen at a reset; it starts when the memory
	// test is over
	reg         csl_on;
	initial csl_on = 1'b0;
	always @(posedge clk)
		if (rst_mem || rst_sys)
			csl_on <= con_8600;
	reg         rst_csl;
	initial rst_csl = 1'b1;
	always @(posedge clk)
		rst_csl <= rst_mem | rst_sys | ~mem_ready | st_busy | st_pending;
	wire  [7:0] csl_panel = { sw_restart == 2'd0, sw_restart == 2'd1,
	                          sw_restart == 2'd3, sw_restart == 2'd2,
	                          ~sw_disable, sw_disable, 2'b11 };
	wire  [3:0] csl_leds;
	wire        csl_rxwait;

	// the I/O page of the terminal's program
	wire [14:1] tm_adr;
	wire        tm_wr, tm_rd;
	wire [15:0] tm_wdat, tm_rdat;

	// the DEUNA's frame port and addresses (to vax_ethmb.v)
	wire [11:0] eth_fb_ad, eth_tx_len, eth_rx_len;
	wire  [7:0] eth_fb_wd, eth_fb_rd;
	wire        eth_fb_we, eth_tx_req, eth_tx_ack, eth_rx_req, eth_rx_ack;
	wire        eth_prom;
	wire [47:0] eth_mac, eth_phys;

	// the DDR3 port of each of the two mailboxes (to vax_ddrarb.v)
	wire        en_busy, en_ready, en_rd, en_we;
	wire        tn_busy, tn_ready, tn_rd, tn_we;
	wire [28:0] en_addr, tn_addr;
	wire [63:0] en_din, tn_din;
	wire  [7:0] tn_be;

	vax_core #(.CLK_HZ(CLK_HZ), .CACHEIDX(CACHEIDX), .TSCALE(TSCALE),
	           .CSL_HZ(CSL_HZ)) core (
		.clk        (clk),
		.rst_mem    (rst_mem),
		.rst_cpu    (rst_cpu),
		.mem_ready  (mem_ready),
		.rdphase    (rdphase),

		.dma_en     (dma_en),
		.dma_req    (dma_req),
		.dma_we     (dma_we),
		.dma_adr    (dma_adr),
		.dma_dat    (dma_dat),
		.dma_sel    (dma_sel),
		.dma_done   (dma_done),
		.dma_rdat   (dma_rdat),
		.dma_ridx   (dma_ridx),
		.dma_rstb   (dma_rstb),

		.tti_rx     (tti_rx),
		.tto_tx     (tto_tx),
		.tto_hold   (!term_ready),
		.halt_req   (halt_req),
		.con_boot   (con_boot),
		.todr_ld    (todr_ld),
		.todr_val   (todr_val),
		.cpu_8600   (cpu_8600),
		.diag       (diag),

		.stat_hit   (),
		.stat_miss  (),
		.cpu_halted (cpu_halted),
		.cpu_reboot (),          // the CPU halts (code 11): boot from the OSD

		.sd_a       (sd_a),
		.sd_ba      (sd_ba),
		.sd_ncs     (sd_ncs),
		.sd_nras    (sd_nras),
		.sd_ncas    (sd_ncas),
		.sd_nwe     (sd_nwe),
		.sd_dqml    (sd_dqml),
		.sd_dqmh    (sd_dqmh),
		.sd_dq_o    (sd_dq_o),
		.sd_dq_oe   (sd_dq_oe),
		.sd_dq_i    (sd_dq_i),

		.dk_lba0      (dk_lba0),
		.dk_lba1      (dk_lba1),
		.dk_rd        (dk_rd),
		.dk_wr        (dk_wr),
		.dk_ack       (dk_ack),
		.dk_buff_addr (dk_buff_addr),
		.dk_buff_dout (dk_buff_dout),
		.dk_buff_wr   (dk_buff_wr),
		.dk_buff_din0 (dk_buff_din0),
		.dk_buff_din1 (dk_buff_din1),
		.img_mounted  (img_mounted),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.disk_active  (disk_active),
		.dk_lba2      (dk_lba2),
		.dk_rd2       (dk_rd2),
		.dk_wr2       (dk_wr2),
		.dk_ack2      (dk_ack2),
		.dk_buff_din2 (dk_buff_din2),
		.img_mounted2 (img_mounted2),
		.cs_wprot     (cs_wprot),
		.csl_on       (csl_on),
		.rst_csl      (rst_csl),
		.csl_panel    (csl_panel),
		.csl_leds     (csl_leds),
		.csl_rxwait   (csl_rxwait),
		.tp_lba       (tp_lba),
		.tp_rd        (tp_rd),
		.tp_wr        (tp_wr),
		.tp_ack       (tp_ack),
		.tp_buff_din  (tp_buff_din),
		.tp_mounted   (tp_mounted),
		// the UDA50, and the terminal's program on its processor
		.du_en        (uda),
		.du_mech      (du_mech),
		.du_lba       (du_lba),
		.du_blk_cnt   (du_blk_cnt),
		.du_rd        (du_rd),
		.du_wr        (du_wr),
		.du_ack       (du_ack),
		.du_buff_addr (du_buff_addr),
		.du_buff_din  (du_buff_din),
		.du_mounted   (du_mounted),
		.tm_adr       (tm_adr),
		.tm_wr        (tm_wr),
		.tm_rd        (tm_rd),
		.tm_wdat      (tm_wdat),
		.tm_rdat      (tm_rdat),
		// the DZ11's line 0 on the MiSTer UART, a local line: carrier on
		.dz_txd       (dz_txd),
		.dz_rxd       (uart_dz ? uart_rxd : 1'b1),
		.dz_dtr       (),
		.dz_co        (uart_dz),
		// its lines 1-7
		.tt_tstb      (tt_tstb),
		.tt_tline     (tt_tline),
		.tt_tch       (tt_tch),
		.tt_rv        (tt_rv),
		.tt_rline     (tt_rline),
		.tt_rch       (tt_rch),
		.tt_rack      (tt_rack),
		.tt_co        (tt_co),
		.tt_ri        (tt_ri),
		.tt_lines     (tt_lines),
		// the DEUNA
		.de_en        (deuna),
		.eth_fb_ad    (eth_fb_ad),
		.eth_fb_wd    (eth_fb_wd),
		.eth_fb_we    (eth_fb_we),
		.eth_fb_rd    (eth_fb_rd),
		.eth_tx_req   (eth_tx_req),
		.eth_tx_len   (eth_tx_len),
		.eth_tx_ack   (eth_tx_ack),
		.eth_tx_fail  (1'b0),
		.eth_rx_req   (eth_rx_req),
		.eth_rx_len   (eth_rx_len),
		.eth_rx_ack   (eth_rx_ack),
		.eth_mac      (eth_mac),
		.eth_phys     (eth_phys),
		.eth_prom     (eth_prom)
	);

	/* the DEUNA's network, by way of the HPS */
	vax_ethmb ethmb (
		.clk            (clk),
		.rst            (rst_mem),
		.en             (deuna),
		.net            (net),
		.mac            (eth_mac),
		.phys           (eth_phys),
		.prom           (eth_prom),
		.fb_ad          (eth_fb_ad),
		.fb_wd          (eth_fb_wd),
		.fb_we          (eth_fb_we),
		.fb_rd          (eth_fb_rd),
		.tx_req         (eth_tx_req),
		.tx_len         (eth_tx_len),
		.tx_ack         (eth_tx_ack),
		.rx_req         (eth_rx_req),
		.rx_len         (eth_rx_len),
		.rx_ack         (eth_rx_ack),
		.ddr_busy       (en_busy),
		.ddr_addr       (en_addr),
		.ddr_dout       (ddr_dout),
		.ddr_dout_ready (en_ready),
		.ddr_rd         (en_rd),
		.ddr_din        (en_din),
		.ddr_we         (en_we)
	);

	/* the terminals on the DZ11's lines 1-7, the same way; set to 7 bits
	   when the console's is (see tto_char) */
	vax_dzmb dzmb (
		.clk            (clk),
		.rst            (rst_mem),
		.lt_stb         (tt_tstb),
		.lt_line        (tt_tline),
		.lt_ch          ({tt_tch[7] & ~term_7bit, tt_tch[6:0]}),
		.lr_v           (tt_rv),
		.lr_line        (tt_rline),
		.lr_ch          (tt_rch),
		.lr_ack         (tt_rack),
		.co             (tt_co),
		.ri             (tt_ri),
		.lines          (tt_lines),
		.ddr_busy       (tn_busy),
		.ddr_addr       (tn_addr),
		.ddr_dout       (ddr_dout),
		.ddr_dout_ready (tn_ready),
		.ddr_rd         (tn_rd),
		.ddr_din        (tn_din),
		.ddr_be         (tn_be),
		.ddr_we         (tn_we)
	);

	/* the DDR3 for both */
	vax_ddrarb ddrarb (
		.clk            (clk),
		.rd0            (en_rd),
		.we0            (en_we),
		.a0             (en_addr),
		.d0             (en_din),
		.busy0          (en_busy),
		.ready0         (en_ready),
		.rd1            (tn_rd),
		.we1            (tn_we),
		.a1             (tn_addr),
		.d1             (tn_din),
		.be1            (tn_be),
		.busy1          (tn_busy),
		.ready1         (tn_ready),
		.ddr_busy       (ddr_busy),
		.ddr_addr       (ddr_addr),
		.ddr_dout_ready (ddr_dout_ready),
		.ddr_rd         (ddr_rd),
		.ddr_din        (ddr_din),
		.ddr_be         (ddr_be),
		.ddr_we         (ddr_we)
	);

	// --------------------------------------------- console output (TTO)
	wire [7:0] rx_data;
	wire       rx_valid;
	wire       bell;

	vax_uart_rx #(.CLKS(CPB + 1)) tto_rx (
		.clk   (clk),
		.rst   (rst_mem),
		.rxd   (tto_tx),
		.data  (rx_data),
		.valid (rx_valid)
	);

	// the terminal's reports (device attributes, cursor position) go back
	// on the console line like typed characters (see the input FIFO) -
	// unless the MiSTer UART is a console too: the terminal on its other
	// end answers then, and two answers would reach the computer
	wire [7:0] ans_data;
	wire       ans_valid;
	wire       ans_take;

	// A terminal set to 7 bits, as a VT100 can be, takes the eighth bit of
	// each character for parity and leaves it out. 4.3BSD needs that: its
	// console driver sends every character it prints for a program with
	// even parity in bit 7 (cnstart, partab), so on 8 bits half of them
	// would come out as other, Latin-1, characters; its getty does it on
	// the DZ11's lines. The MiSTer UART gets the same 7 bits, and so do the
	// terminals of the DZ11 (vax_dzmb).
	wire [7:0] tto_char = term_7bit ? {1'b0, rx_data[6:0]} : rx_data;

	// the terminal's cursor key and keypad modes, for the keyboard
	wire       term_ckm, term_kpam;

	// the self test writes to the screen before the CPU is released
	wire [7:0] term_data  = st_busy ? st_char : tto_char;
	wire       term_valid = st_busy ? st_stb  : rx_valid;

	vt_term term (
		.clk      (clk),
		.rst      (rst_term),
		.rx_data  (term_data),
		.rx_valid (term_valid),
		.rx_ready (term_ready),
		.color    (color),
		.bell     (bell),
		.ans_data (ans_data),
		.ans_valid(ans_valid),
		.ans_take (ans_take),
		.cur_app  (term_ckm),
		.kp_app   (term_kpam),
		.io_adr   (tm_adr),
		.io_wr    (tm_wr),
		.io_rd    (tm_rd),
		.io_wdat  (tm_wdat),
		.io_rdat  (tm_rdat),
		.ce_pix   (ce_pix),
		.hs       (hs),
		.vs       (vs),
		.hblank   (hblank),
		.vblank   (vblank),
		.r        (r),
		.g        (g),
		.b        (b)
	);

	// --------------------------------------------- MiSTer UART, 115200 8N1
	// console output -> host. The CPU can send much faster than 115200 baud
	// (the internal line takes 3.4 us per character, the UART 87 us), and
	// nothing slows it down, so this FIFO has to absorb whole bursts: 2 KB
	// covers a full screen and EVKAA's banner many times over. A longer
	// non-stop burst loses characters on the UART copy only; the screen
	// always gets everything.
	reg  [7:0]  ufo [0:2047];
	reg  [10:0] ufo_wp, ufo_rp;
	wire        ufo_empty = (ufo_wp == ufo_rp);
	wire        ufo_full  = (ufo_wp + 11'd1 == ufo_rp);
	wire        utx_busy;
	reg         utx_start;
	reg  [7:0]  utx_byte;

	initial begin
		ufo_wp = 11'd0;
		ufo_rp = 11'd0;
		utx_start = 1'b0;
	end

	always @(posedge clk) begin
		if (rst_mem)
			ufo_wp <= 11'd0;
		else if (term_valid && !ufo_full) begin
			ufo[ufo_wp] <= term_data;
			ufo_wp <= ufo_wp + 11'd1;
		end
	end

	always @(posedge clk) begin
		utx_start <= 1'b0;
		if (rst_mem)
			ufo_rp <= 11'd0;
		else if (!ufo_empty && !utx_busy && !utx_start) begin
			utx_byte  <= ufo[ufo_rp];
			utx_start <= 1'b1;
			ufo_rp    <= ufo_rp + 11'd1;
		end
	end

	wire       host_txd;

	vax_uart_tx #(.CLKS(UART_CPB + 1)) host_tx (
		.clk   (clk),
		.rst   (rst_mem),
		.data  (utx_byte),
		.start (utx_start),
		.busy  (utx_busy),
		.txd   (host_txd)
	);

	// the MiSTer UART: the console's copy, or the DZ11's line 0
	assign uart_txd = uart_dz ? dz_txd : host_txd;

	// the console takes input from the UART (OSD) only when the UART is
	// the console's
	wire       ucon = uart_console && !uart_dz;

	// host -> console input
	wire [7:0] urx_data;
	wire       urx_valid;

	vax_uart_rx #(.CLKS(UART_CPB + 1)) host_rx (
		.clk   (clk),
		.rst   (rst_mem),
		.rxd   (uart_dz ? 1'b1 : uart_rxd),
		.data  (urx_data),
		.valid (urx_valid)
	);

	// --------------------------------------------- console input (TTI)
	wire [7:0] kbd_data;
	wire       kbd_valid;

	vax_kbd kbd (
		.clk       (clk),
		.rst       (rst_mem),
		.ps2_key   (ps2_key),
		.layout_es (kbd_es),
		.ckm       (term_ckm),
		.kpam      (term_kpam),
		.data      (kbd_data),
		.valid     (kbd_valid)
	);

	// autostart: after a download, type "FR" <8 hex digits> CR "G" into the
	// console monitor, which deposits the PC and starts the program.
	//
	// After a boot (ioctl_index 2) it gives VMB what the 8600 console's boot
	// command procedures give it for a Massbus disk (EK-V8600-OG chapter 3,
	// DBnBOO.COM): R0 = 0, the device type; R1 = 8, the TR of the RH780,
	// SBIA 0 in <7:4>; R2 = R3 = the drive's unit; R4 = 0; R5 = the boot
	// flags; SP = 200; then PC = 200 and "G", as "nR" <8 digits> CR deposits.
	localparam [31:0] AS_DELAY = CLK_HZ / 20;     // 50 ms before the first key
	localparam [31:0] AS_GAP   = CLK_HZ / 2000;   // 0.5 ms between keys
	localparam [31:0] AS_CSL   = CSL_HZ * 2;      // 2 s: the 8600's console
	                                              // finds the CPU halted and
	                                              // comes to its prompt

	reg        as_run;
	reg        as_boot;          // the download was a boot
	reg  [2:0] as_dep;           // the deposit being typed
	reg  [3:0] as_pos;           // its character: register, R, 8 digits, CR
	reg [31:0] as_tmr;
	reg        as_valid;
	reg  [7:0] as_data;
	reg        ldr_go_d;
	reg        ldr_boot_q;       // ldr_boot of the download that ran

	initial begin
		as_run = 1'b0;
		as_boot = 1'b0;
		as_valid = 1'b0;
		ldr_go_d = 1'b0;
		ldr_boot_q = 1'b0;
	end

	function [7:0] hexd;
		input [3:0] v;
		hexd = (v < 4'd10) ? (8'h30 + {4'd0, v}) : (8'h37 + {4'd0, v});
	endfunction

	wire [31:0] start_addr = start_200 ? 32'h00000200 : {7'd0, base};

	// the deposits: a boot types all eight, a program load only the last
	wire boot_cs = (boot_dev == 2'd2);
	wire boot_du = (boot_dev == 2'd3);
	wire boot_u1 = (boot_dev == 2'd1);
	reg  [3:0] dep_reg;
	reg [31:0] dep_val;
	always @* begin
		case (as_dep)
		// R0 the device type, R1 the adapter's TR, R2 and R3 the unit:
		// a Massbus disk on TR 8 (DB0BOO.COM), or the console block
		// storage device, type 40, the rest 0 (CS1BOO.COM), or the UDA50's
		// disks, type 11, on the Unibus adapter of TR 3, R2 its registers'
		// Unibus address and which controller it is (DU0BOO.COM)
		3'd0: begin dep_reg = 4'h0; dep_val = boot_cs ? 32'h40 : boot_du ? 32'h11 : 32'd0; end
		3'd1: begin dep_reg = 4'h1; dep_val = boot_cs ? 32'd0 : boot_du ? 32'd3 : 32'd8; end
		3'd2: begin dep_reg = 4'h2; dep_val = boot_du ? 32'h0103F468 : {31'd0, boot_u1}; end
		3'd3: begin dep_reg = 4'h3; dep_val = {31'd0, boot_u1}; end
		3'd4: begin dep_reg = 4'h4; dep_val = 32'd0; end
		3'd5: begin dep_reg = 4'h5; dep_val = boot_r5; end
		3'd6: begin dep_reg = 4'hE; dep_val = 32'h00000200; end
		default: begin dep_reg = 4'hF; dep_val = as_boot ? 32'h00000200 : start_addr; end
		endcase
	end

	// The console sets its COLD flag when it begins a bootstrap (VAX
	// 8600/8650 Console Software Specification, the BOOT command): the CPU
	// reads it through the logical console and clears it once booted
	// (rtl/cons86.v).
	initial con_boot = 1'b0;
	always @(posedge clk)
		con_boot <= ldr_go_d && !ldr_go && ldr_boot_q;

	always @(posedge clk) begin
		ldr_go_d <= ldr_go;
		if (ldr_go)
			ldr_boot_q <= ldr_boot;
		as_valid <= 1'b0;
		if (rst_mem || rst_sys) begin
			as_run <= 1'b0;
		end else if (ldr_go_d && !ldr_go) begin  // download finished
			// a boot always starts; the 8600's console boots its own VMB
			as_run  <= csl_on ? autostart & ~ldr_boot_q
			                  : autostart | ldr_boot_q;
			as_boot <= ldr_boot_q;
			as_dep  <= ldr_boot_q ? 3'd0 : 3'd7;
			as_pos  <= 4'd0;
			as_tmr  <= csl_on ? AS_CSL : AS_DELAY;
		end else if (as_run && !rst_cpu) begin
			if (as_tmr != 32'd0)
				as_tmr <= as_tmr - 32'd1;
			else begin
				as_valid <= 1'b1;
				as_tmr   <= AS_GAP;
				as_pos   <= as_pos + 4'd1;
				case (as_pos)
				// (to the 8600's console: "S " and the address)
				4'd0:  as_data <= csl_on ? "S" : hexd(dep_reg);
				4'd1:  as_data <= csl_on ? " " : "R";
				4'd2:  as_data <= hexd(dep_val[31:28]);
				4'd3:  as_data <= hexd(dep_val[27:24]);
				4'd4:  as_data <= hexd(dep_val[23:20]);
				4'd5:  as_data <= hexd(dep_val[19:16]);
				4'd6:  as_data <= hexd(dep_val[15:12]);
				4'd7:  as_data <= hexd(dep_val[11:8]);
				4'd8:  as_data <= hexd(dep_val[7:4]);
				4'd9:  as_data <= hexd(dep_val[3:0]);
				4'd10: begin
					as_data <= 8'h0D;
					if (csl_on)
						as_run <= 1'b0;
					if (as_dep != 3'd7) begin   // the next deposit
						as_dep <= as_dep + 3'd1;
						as_pos <= 4'd0;
					end
				end
				default: begin
					as_data <= "G";
					as_run  <= 1'b0;
				end
				endcase
			end
		end
	end

	// transmit FIFO (keyboard + host UART + autostart) -> console line
	//
	// Characters are handed to the CPU no faster than one every 200 us. The
	// internal line itself runs at 3.4 us per character, and the r-vax
	// receiver holds a single character: without the gap, the three bytes of
	// a cursor or PF key would arrive faster than any VAX program can read
	// them, and the second would overwrite the first. 200 us is still 5000
	// characters a second - a real VAX console line ran at 9600 baud (960) -
	// and the FIFO is deep enough to take a paste from the 115200 baud UART.
	// The 8600's own console (csl_on) can take longer than that for one; the
	// next waits until it has taken the last.
	/* verilator lint_off WIDTHTRUNC */
	localparam [15:0] TTI_GAP = CLK_HZ / 5000;      // 200 us
	/* verilator lint_on WIDTHTRUNC */

	reg  [7:0] txf [0:255];
	reg  [7:0] txf_wp, txf_rp;
	wire       txf_empty = (txf_wp == txf_rp);
	wire       txf_full  = (txf_wp + 8'd1 == txf_rp);
	wire       tx_busy;
	wire       kbd_line;
	reg        tx_start;
	reg  [7:0] tx_byte;
	reg [15:0] tti_gap;

	initial begin
		txf_wp = 8'd0;
		txf_rp = 8'd0;
		tx_start = 1'b0;
		tti_gap = 16'd0;
	end

	// One-entry holding slot per source, so two characters arriving in the
	// same clock are both delivered instead of one being dropped.
	reg       kbd_p, urx_p;
	reg [7:0] kbd_h, urx_h;
	initial begin kbd_p = 1'b0; urx_p = 1'b0; end

	// Ctrl+P (10h) from the keyboard or the MiSTer UART is the VAX 8600
	// console's halt key: it halts the CPU at the end of the current
	// instruction and never reaches the program, unless the OSD says it
	// is a character. The OSD "Halt" entry does the same.
	// (The 8600's own console takes it as it comes: with the terminal
	// switch at Local it answers with its prompt, and HALT halts. The OSD
	// entry types it there.)
	wire ctrlp_on  = ctrlp_halt && !csl_on;
	wire kbd_ctrlp = kbd_valid && ctrlp_on && kbd_data == 8'h10;
	wire urx_ctrlp = urx_valid && ucon && ctrlp_on && urx_data == 8'h10;
	wire osd_ctrlp = halt_osd && csl_on;
	initial halt_req = 1'b0;
	always @(posedge clk)
		halt_req <= kbd_ctrlp | urx_ctrlp | (halt_osd & ~csl_on);

	// a report is taken when the autostart is not typing (the UART's own
	// terminal answers when the UART is a console: these are dropped)
	assign ans_take = ans_valid && !rst_mem && !as_valid && (ucon || !txf_full);

	always @(posedge clk) begin
		if (rst_mem) begin
			txf_wp <= 8'd0;
			kbd_p  <= 1'b0;
			urx_p  <= 1'b0;
		end else begin
			if (kbd_valid && !kbd_ctrlp) begin kbd_h <= kbd_data; kbd_p <= 1'b1; end
			else if (osd_ctrlp) begin kbd_h <= 8'h10; kbd_p <= 1'b1; end
			if (urx_valid && ucon && !urx_ctrlp) begin urx_h <= urx_data; urx_p <= 1'b1; end

			if (as_valid && !txf_full) begin
				txf[txf_wp] <= as_data;
				txf_wp <= txf_wp + 8'd1;
			end else if (ans_take && !ucon) begin
				txf[txf_wp] <= ans_data;
				txf_wp <= txf_wp + 8'd1;
			end else if (kbd_p && !txf_full) begin
				txf[txf_wp] <= kbd_h;
				txf_wp <= txf_wp + 8'd1;
				if (!(kbd_valid && !kbd_ctrlp) && !osd_ctrlp) kbd_p <= 1'b0;
			end else if (urx_p && !txf_full) begin
				txf[txf_wp] <= urx_h;
				txf_wp <= txf_wp + 8'd1;
				if (!(urx_valid && ucon && !urx_ctrlp)) urx_p <= 1'b0;
			end
		end
	end

	always @(posedge clk) begin
		tx_start <= 1'b0;
		if (rst_mem) begin
			txf_rp  <= 8'd0;
			tti_gap <= 16'd0;
		end else if (tti_gap != 16'd0)
			tti_gap <= tti_gap - 16'd1;
		else if (!txf_empty && !tx_busy && !tx_start && !csl_rxwait) begin
			tx_byte  <= txf[txf_rp];
			tx_start <= 1'b1;
			txf_rp   <= txf_rp + 8'd1;
			tti_gap  <= TTI_GAP;
		end
	end

	vax_uart_tx #(.CLKS(CPB + 1)) tti_tx (
		.clk   (clk),
		.rst   (rst_mem),
		.data  (tx_byte),
		.start (tx_start),
		.busy  (tx_busy),
		.txd   (kbd_line)
	);

	assign tti_rx = kbd_line;

	// ------------------------------------------------------------ beeper
	/* verilator lint_off WIDTHTRUNC */
	localparam [22:0] BEEP_LEN = CLK_HZ / 8;           // 125 ms
	localparam [15:0] BEEP_DIV = (CLK_HZ / 1760) - 1;  // 880 Hz
	/* verilator lint_on WIDTHTRUNC */

	reg [22:0] beep_len;
	reg [15:0] beep_div;
	reg        beep_sq;

	initial begin
		beep_len = 23'd0;
		beep_div = 16'd0;
		beep_sq  = 1'b0;
	end

	always @(posedge clk) begin
		if (bell)
			beep_len <= BEEP_LEN;
		else if (beep_len != 23'd0)
			beep_len <= beep_len - 23'd1;
		if (beep_div == BEEP_DIV) begin
			beep_div <= 16'd0;
			beep_sq  <= ~beep_sq;
		end else
			beep_div <= beep_div + 16'd1;
	end

	assign audio = (beep_len == 23'd0) ? 16'd0 : (beep_sq ? 16'h1800 : 16'hE800);

	// --------------------------------------------------------------- LEDs
	// USER: console activity.  DISK: CPU running (off while halted); with
	// the 8600's own console its front panel's VAX STATE light, which the
	// console flashes while the CPU runs.
	reg [21:0] led_tmr;
	initial led_tmr = 22'd0;
	always @(posedge clk)
		if (ldr_go || term_valid || kbd_valid)
			led_tmr <= 22'h3FFFFF;
		else if (led_tmr != 22'd0)
			led_tmr <= led_tmr - 22'd1;

	assign led_user = (led_tmr != 22'd0);
	assign led_disk = csl_on ? ~csl_leds[3] : ~cpu_halted & ~rst_cpu;

endmodule

`default_nettype wire
