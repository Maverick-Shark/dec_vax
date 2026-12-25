// tb_cpu.v - CPU-level test bench for r-vax: cpu -> vcache -> mmu -> memory.
//
// No SDRAM, video or console terminal: the C++ driver (tb_cpu.cpp) loads a
// program straight into the memory array, starts the CPU at a given PC and
// dumps registers and memory when it halts. Used to compare the RTL with
// a VAX 8600 reference simulator on small test programs (tests/mmu).
//
// Disks: the RH780 at TR 8 with two RP07 drives; the C++ driver serves
// their images (DISK0, DISK1) the way the HPS does on the board.
//
// Unibus: the DW780 at TR 3 with a test device on its Unibus (ubdev.v,
// registers at 777400): device registers, interrupts and device DMA; and
// the core's DZ11 (vax_dz11.v, 760100, vector 300), nearer the adapter on
// the grant chain, its line 0 looped back outside (TXD to RXD, DTR to
// carrier: a null modem); and the core's DEUNA (vax_deuna.v, 774510,
// vector 120), between the two on the grant chain, its frame port on a
// station that sends every frame back with the addresses swapped (below).
// And the core's UDA50 (vax_uda.v, 772150), after the DEUNA, its four images
// served as the others. The DEUNA, the UDA50 and the test device share the
// adapter's DMA port (an NPR arbiter, below; the DEUNA first).
//
// Memory: 32 MB at physical 0. Every access takes MEMLAT clocks; addresses
// beyond the memory and I/O space are never acknowledged, so they end in the
// CPU's bus-timeout machine check like on the real board.

`default_nettype none

module tb_cpu #(
	parameter MEMLAT = 2,
	parameter TSCALE = 16,          // the disks' mechanical times / 16
	parameter [27:0] CRBT_CLKS = 28'd1200000 // a console reboot: 24 ms, not 2 s
) (
	input         clk,
	input         rst,
	output        halted,
	input         tb_off,           // the MMU's translation buffer off (taken at reset)
	input         cpu_8600,         // a VAX 8600's speed (taken at reset)

	// the disk images, played by the C++ driver as the HPS would
	output [31:0] sd_lba0,
	output [31:0] sd_lba1,
	output [31:0] sd_lba2,          // the console pack (vax_stx.v)
	output [31:0] sd_lba3,          // the TU78s' tapes (vax_tm78.v)
	output [31:0] sd_lba4,
	output [31:0] sd_lba5,          // the UDA50's four (vax_uda.v)
	output  [5:0] sd_blk_cnt5,
	output  [8:0] sd_rd,
	output  [8:0] sd_wr,
	input   [8:0] sd_ack,
	input  [12:0] sd_buff_addr,
	input   [7:0] sd_buff_dout,
	input         sd_buff_wr,
	output  [7:0] sd_buff_din0,
	output  [7:0] sd_buff_din1,
	output  [7:0] sd_buff_din2,
	output  [7:0] sd_buff_din3,
	output  [7:0] sd_buff_din4,
	output  [7:0] sd_buff_din5,
	input   [8:0] img_mounted,
	input         img_readonly,
	input  [63:0] img_size
);

	wire        mcheck;
	wire [31:0] cpu_addr, cpu_wdata, cpu_rdata;
	wire        cpu_write, cpu_stb, cpu_ack;
	wire        cpu_pmem;
	wire  [1:0] cpu_size;
	wire        tto_tx;
	wire        cpu_wint, cpu_probe, cpu_con;
	wire  [1:0] cpu_mode;
	wire        mmu_flt, mmu_tnv, mmu_prog;
	wire [31:0] mmu_va;
	wire  [2:0] mmu_par;
	wire        ipr_we;
	wire  [6:0] ipr_adr;
	wire [31:0] ipr_dat;

	wire        io_err;
	wire  [4:0] io_ipl, pamm_rd;
	wire [31:0] io_mstat2, io_mear;

	cpu #(
		.CRBT_CLKS  (CRBT_CLKS)
	) cpu (
		.clk        (clk),
		.rst        (rst),
		.CPU_ADR_O  (cpu_addr),
		.CPU_DAT_O  (cpu_wdata),
		.CPU_WE_O   (cpu_write),
		.CPU_STB_O  (cpu_stb),
		.CPU_DAT_I  (cpu_rdata),
		.CPU_ACK_I  (cpu_ack),
		.CPU_SIZE_O (cpu_size),
		.CPU_PMEM_O (cpu_pmem),
		.CPU_WINT_O (cpu_wint),
		.CPU_PROBE_O(cpu_probe),
		.CPU_MODE_O (cpu_mode),
		.CPU_CON_O  (cpu_con),
		.CPU_MMF_I  (mmu_flt),
		.MMU_VA_I   (mmu_va),
		.MMU_PAR_I  (mmu_par),
		.MMU_TNV_I  (mmu_tnv),
		.MMU_PROG_I (mmu_prog),
		.IPR_WE_O   (ipr_we),
		.IPR_ADR_O  (ipr_adr),
		.IPR_DAT_O  (ipr_dat),
		.tto_tx     (tto_tx),
		.tto_hold   (1'b0),
		.tti_rx     (1'b1),
		.halt_req   (1'b0),
		.con_boot   (1'b0),
		.TODR_LD_I  (1'b0),
		.TODR_I     (32'd0),
		.SPEED_I    (cpu_8600),
		.CSL_ON     (1'b0),             // the console monitor
		.cpu_halted (halted),
		.cpu_reboot (),
		.cpu_mcheck (mcheck),
		.IO_ERR_I   (io_err),
		.IO_MSTAT2_I(io_mstat2),
		.IO_MEAR_I  (io_mear),
		.IO_IPL_I   (io_ipl),
		.PAMM_I     (pamm_rd),
		.STX_CS_I   (stx_cs),
		.STX_DB_I   (stx_db),
		.STX_INT_I  (stx_int),
		.STX_IACK_O (stx_iack)
	);

	/* the console block storage and the console pack (block device 2) */
	wire [31:0] stx_cs, stx_db;
	wire        stx_int, stx_iack;
	vax_stx stx (
		.clk          (clk),
		.rst          (rst),
		.ipr_we       (ipr_we),
		.ipr_adr      (ipr_adr),
		.ipr_dat      (ipr_dat),
		.stxcs        (stx_cs),
		.stxdb        (stx_db),
		.intreq       (stx_int),
		.intack       (stx_iack),
		.sd_lba       (sd_lba2),
		.sd_rd        (sd_rd[2]),
		.sd_wr        (sd_wr[2]),
		.sd_ack       (sd_ack[2]),
		.sd_buff_addr (sd_buff_addr[8:0]),
		.sd_buff_dout (sd_buff_dout),
		.sd_buff_wr   (sd_buff_wr),
		.sd_buff_din  (sd_buff_din2),
		.img_mounted  (img_mounted[2]),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.wprot        (1'b0),
		.active       (),
		.csl          (1'b0),           // no 8600's console here
		.csl_ev       (),
		.csl_blk      (),
		.csl_fn       (),
		.csl_dbi      (),
		.csl_ans      (8'd0),
		.csl_set      (1'b0),
		.csl_dbo      (16'd0),
		.csl_dset     (1'b0)
	);

	wire        va_write, va_stb, va_ack;
	wire [31:0] va_addr, va_wdata, va_rdata;
	wire  [3:0] va_sel;

	vcache vcache (
		.clk        (clk),
		.rst        (rst),
		.IN_STB_I   (cpu_stb),
		.IN_ADR_I   (cpu_addr),
		.IN_DAT_I   (cpu_wdata),
		.IN_WE_I    (cpu_write),
		.IN_DAT_O   (cpu_rdata),
		.IN_ACK_O   (cpu_ack),
		.in_passthru(cpu_pmem),
		.in_sz      (cpu_size),
		.in_mcheck  (mcheck),
		.in_flt     (mmu_flt),
		.UT_STB_O   (va_stb),
		.UT_ADR_O   (va_addr),
		.UT_DAT_O   (va_wdata),
		.UT_SEL_O   (va_sel),
		.UT_WE_O    (va_write),
		.UT_DAT_I   (va_rdata),
		.UT_ACK_I   (va_ack)
	);

	wire        bus_write, bus_stb, bus_ack, bus_rmod;
	wire [31:0] bus_addr, bus_wdata, bus_rdata;
	wire  [3:0] bus_sel;

	mmu mmu (
		.clk        (clk),
		.rst        (rst),
		.IN_STB_I   (va_stb),
		.IN_WE_I    (va_write),
		.IN_ADR_I   (va_addr),
		.IN_DAT_I   (va_wdata),
		.IN_SEL_I   (va_sel),
		.IN_DAT_O   (va_rdata),
		.IN_ACK_O   (va_ack),
		.cpu_stb    (cpu_stb),
		.in_pmem    (cpu_pmem),
		.in_wint    (cpu_wint),
		.in_probe   (cpu_probe),
		.in_mode    (cpu_mode),
		.in_con     (cpu_con),
		.in_mcheck  (mcheck),
		.tb_off     (tb_off),
		.ipr_we     (ipr_we),
		.ipr_adr    (ipr_adr),
		.ipr_dat    (ipr_dat),
		.flt        (mmu_flt),
		.flt_va     (mmu_va),
		.flt_par    (mmu_par),
		.flt_tnv    (mmu_tnv),
		.progress   (mmu_prog),
		.mapen_o    (),
		.UT_STB_O   (bus_stb),
		.UT_WE_O    (bus_write),
		.UT_ADR_O   (bus_addr),
		.UT_DAT_O   (bus_wdata),
		.UT_SEL_O   (bus_sel),
		.UT_RMOD_O  (bus_rmod),
		.UT_DAT_I   (bus_rdata),
		.UT_ACK_I   (bus_ack)
	);

	// ---------------------------------------------- I/O side (vax_io.v)
	wire        mem_stb, mem_we;
	wire [31:0] mem_adr, mem_wdat, mem_rdat;
	wire  [3:0] mem_sel;
	wire        mem_ack;
	// the Unibus (the DW780's) and the test device on it
	wire [17:0] ub_a, dv_a;
	wire  [1:0] ub_c, dv_c;
	wire [15:0] ub_d, ub_rd, dv_d, dv_rd, ub_vec;
	wire        ub_msyn, ub_ssyn, dv_npr, dv_npg, dv_msyn, dv_ssyn;
	wire  [3:0] ub_br, ub_bg;
	wire        ub_intr, ub_init;
	// the four devices' sides of it
	wire        dz_ssyn, dz_intr, ud_ssyn, ud_intr, de_ssyn, de_intr, du_ssyn, du_intr;
	wire [15:0] dz_rd, dz_vec, ud_rd, ud_vec, de_rd, de_vec, du_rdat, du_vec;
	wire  [3:0] dz_br, ud_br, de_br, du_br;
	wire        dz_txd, dz_dtr0;
	assign ub_ssyn = dz_ssyn | ud_ssyn | de_ssyn | du_ssyn;
	assign ub_rd   = dz_ssyn ? dz_rd : de_ssyn ? de_rd : du_ssyn ? du_rdat : ud_rd;
	assign ub_br   = dz_br | ud_br | de_br | du_br;
	/* the grant chain as vax_core.v's: a device below the DZ11 takes BR5's
	   grant only in its first clock, if no device above it asks then */
	reg   [3:0] ub_bg_q;
	initial ub_bg_q = 4'd0;
	always @(posedge clk)
		ub_bg_q <= ub_bg;
	wire  [3:0] de_bg = ub_bg & ~ub_bg_q & ~dz_br;
	wire  [3:0] du_bg = de_bg & ~de_br;
	wire  [3:0] ud_bg = du_bg & ~du_br;
	assign ub_intr = dz_intr | ud_intr | de_intr | du_intr;
	assign ub_vec  = dz_intr ? dz_vec : de_intr ? de_vec : du_intr ? du_vec : ud_vec;

	// NPR: the adapter's one DMA port for the DEUNA, the UDA50 and the test
	// device. Free, it sees anybody's request; when it grants, the DEUNA
	// takes the bus if it asks, else the UDA50, else the test device; the
	// owner keeps it until it lets go of NPR and the adapter takes the grant
	// back.
	wire [17:0] de_a, ud_a, du_a;
	wire  [1:0] de_c, ud_c, du_c;
	wire [15:0] de_d, ud_d, du_d;
	wire        de_npr, ud_npr, de_msyn, ud_msyn, du_npr, du_msyn;
	reg   [1:0] npr_own;              // 0 none, 1 the DEUNA, 2 the test device,
	                                  // 3 the UDA50
	always @(posedge clk)
		if (rst || !dv_npg) npr_own <= 2'd0;
		else if (npr_own == 2'd0)
			npr_own <= de_npr ? 2'd1 : du_npr ? 2'd3 : ud_npr ? 2'd2 : 2'd0;
	assign dv_npr  = (npr_own == 2'd1) ? de_npr : (npr_own == 2'd2) ? ud_npr :
	                 (npr_own == 2'd3) ? du_npr : (de_npr | ud_npr | du_npr);
	assign dv_a    = (npr_own == 2'd1) ? de_a : (npr_own == 2'd3) ? du_a : ud_a;
	assign dv_c    = (npr_own == 2'd1) ? de_c : (npr_own == 2'd3) ? du_c : ud_c;
	assign dv_d    = (npr_own == 2'd1) ? de_d : (npr_own == 2'd3) ? du_d : ud_d;
	assign dv_msyn = (npr_own == 2'd1) ? de_msyn : (npr_own == 2'd2) ? ud_msyn :
	                 (npr_own == 2'd3) ? du_msyn : 1'b0;

	assign sd_lba4 = sd_lba3;
	assign sd_buff_din4 = sd_buff_din3;

	vax_io #(.CLK_HZ(50000000), .MEMMB(32), .TSCALE(TSCALE)) io (
		.clk      (clk),
		.rst      (rst),
		.stb      (bus_stb),
		.we       (bus_write),
		.adr      (bus_addr),
		.wdat     (bus_wdata),
		.sel      (bus_sel),
		.rmod     (bus_rmod),
		.rdat     (bus_rdata),
		.ack      (bus_ack),
		.ipr_we   (ipr_we),
		.ipr_adr  (ipr_adr),
		.ipr_dat  (ipr_dat),
		.pamm_rd  (pamm_rd),
		.m_stb    (mem_stb),
		.m_we     (mem_we),
		.m_adr    (mem_adr),
		.m_pre    (),
		.m_wdat   (mem_wdat),
		.m_sel    (mem_sel),
		.m_rdat   (mem_rdat),
		.m_ack    (mem_ack),
		.io_err   (io_err),
		.io_mstat2(io_mstat2),
		.io_mear  (io_mear),
		.io_ipl   (io_ipl),
		.sd_lba0  (sd_lba0),
		.sd_lba1  (sd_lba1),
		.sd_rd    (sd_rd[1:0]),
		.sd_wr    (sd_wr[1:0]),
		.sd_ack   (sd_ack[1:0]),
		.sd_buff_addr(sd_buff_addr[8:0]),
		.sd_buff_dout(sd_buff_dout),
		.sd_buff_wr  (sd_buff_wr),
		.sd_buff_din0(sd_buff_din0),
		.sd_buff_din1(sd_buff_din1),
		.img_mounted (img_mounted[1:0]),
		.img_readonly(img_readonly),
		.img_size    (img_size),
		.disk_active (),
		.tp_lba      (sd_lba3),
		.tp_rd       (sd_rd[4:3]),
		.tp_wr       (sd_wr[4:3]),
		.tp_ack      (sd_ack[4:3]),
		.tp_buff_din (sd_buff_din3),
		.tp_mounted  (img_mounted[4:3]),
		.ub_a     (ub_a),
		.ub_c     (ub_c),
		.ub_d     (ub_d),
		.ub_msyn  (ub_msyn),
		.ub_ssyn  (ub_ssyn),
		.ub_rd    (ub_rd),
		.dv_npr   (dv_npr),
		.dv_npg   (dv_npg),
		.dv_a     (dv_a),
		.dv_c     (dv_c),
		.dv_d     (dv_d),
		.dv_msyn  (dv_msyn),
		.dv_ssyn  (dv_ssyn),
		.dv_rd    (dv_rd),
		.ub_br    (ub_br),
		.ub_bg    (ub_bg),
		.ub_intr  (ub_intr),
		.ub_vec   (ub_vec),
		.ub_init  (ub_init)
	);

	// the DZ11, first on the grant chain; its line 0 with a null modem to
	// itself, the others with dz_cables.v's
	wire        lt_stb, lr_ack;
	wire  [2:0] lt_line, lr_line;
	wire  [7:0] lt_ch;
	wire  [8:0] lr_ch;
	wire  [7:1] lr_v, dz_co, dz_ri;
	wire [63:0] dz_lines;
	dz_cables cables (
		.clk     (clk),
		.rst     (rst),
		.lt_stb  (lt_stb),
		.lt_line (lt_line),
		.lt_ch   (lt_ch),
		.lr_v    (lr_v),
		.lr_line (lr_line),
		.lr_ch   (lr_ch),
		.lr_ack  (lr_ack),
		.co      (dz_co),
		.ri      (dz_ri),
		.dtr     (dz_lines[7:0]),
		.brk     (dz_lines[15:8]),
		.over    ()
	);
	vax_dz11 #(.CLK_HZ(50000000)) dz (
		.clk     (clk),
		.rst     (rst),
		.ub_a    (ub_a),
		.ub_c    (ub_c),
		.ub_d    (ub_d),
		.ub_msyn (ub_msyn),
		.ub_ssyn (dz_ssyn),
		.ub_rd   (dz_rd),
		.ub_br   (dz_br),
		.ub_bg   (ub_bg),
		.ub_intr (dz_intr),
		.ub_vec  (dz_vec),
		.ub_init (ub_init),
		.txd     (dz_txd),
		.rxd     (dz_txd),
		.dtr0    (dz_dtr0),
		.co0     (dz_dtr0),
		.lt_stb  (lt_stb),
		.lt_line (lt_line),
		.lt_ch   (lt_ch),
		.lr_v    (lr_v),
		.lr_line (lr_line),
		.lr_ch   (lr_ch),
		.lr_ack  (lr_ack),
		.co      (dz_co),
		.ri      (dz_ri),
		.lines   (dz_lines)
	);

	// the DEUNA, after the DZ11 on the grant chain
	wire [11:0] fb_ad, tx_len;
	wire  [7:0] fb_wd, fb_rd;
	wire        fb_we, tx_req, tx_ack, tx_fail, rx_req, rx_ack;
	wire [11:0] rx_len;
	// (its self-test takes 1 ms here instead of seven seconds)
	vax_deuna #(.CLK_HZ(50000000), .T_SELFTEST(32'd50000)) de (
		.clk      (clk),
		.pwr      (rst),
		.rst      (rst),
		.en       (1'b1),
		.ub_a     (ub_a),
		.ub_c     (ub_c),
		.ub_d     (ub_d),
		.ub_msyn  (ub_msyn),
		.ub_ssyn  (de_ssyn),
		.ub_rd    (de_rd),
		.ub_br    (de_br),
		.ub_bg    (de_bg),               // as vax_core.v: the DZ11 first
		.ub_intr  (de_intr),
		.ub_vec   (de_vec),
		.ub_init  (ub_init),
		.dv_npr   (de_npr),
		.dv_npg   (dv_npg && npr_own == 2'd1),
		.dv_a     (de_a),
		.dv_c     (de_c),
		.dv_d     (de_d),
		.dv_msyn  (de_msyn),
		.dv_ssyn  (dv_ssyn && npr_own == 2'd1),
		.dv_rd    (dv_rd),
		.fb_ad    (fb_ad),
		.fb_wd    (fb_wd),
		.fb_we    (fb_we),
		.fb_rd    (fb_rd),
		.tx_req   (tx_req),
		.tx_len   (tx_len),
		.tx_ack   (tx_ack),
		.tx_fail  (tx_fail),
		.rx_req   (rx_req),
		.rx_len   (rx_len),
		.rx_ack   (rx_ack),
		.mac      (48'h01_4E_00_2B_00_08),   // 08-00-2B-00-4E-01
		.phys     (),
		.prom     ()
	);

	// the station at the other end of the DEUNA's frame port: every frame
	// comes back to the DEUNA with its destination and source swapped
	// (bytes 0-5 and 6-11), read and written through the frame port
	echo_station echo (
		.clk     (clk),
		.rst     (rst),
		.fb_ad   (fb_ad),
		.fb_wd   (fb_wd),
		.fb_we   (fb_we),
		.fb_rd   (fb_rd),
		.tx_req  (tx_req),
		.tx_len  (tx_len),
		.tx_ack  (tx_ack),
		.tx_fail (tx_fail),
		.rx_req  (rx_req),
		.rx_len  (rx_len),
		.rx_ack  (rx_ack)
	);

	// the UDA50, after the DEUNA; its processor's other program, the
	// terminal's, has no terminal here
	vax_uda #(.CLK_HZ(50000000)) du (
		.clk          (clk),
		.pwr          (1'b0),
		.rst          (rst),
		.en           (1'b1),
		.mech         (1'b0),
		.ub_a         (ub_a),
		.ub_c         (ub_c),
		.ub_d         (ub_d),
		.ub_msyn      (ub_msyn),
		.ub_ssyn      (du_ssyn),
		.ub_rd        (du_rdat),
		.ub_br        (du_br),
		.ub_bg        (du_bg),
		.ub_intr      (du_intr),
		.ub_vec       (du_vec),
		.ub_init      (ub_init),
		.dv_npr       (du_npr),
		.dv_npg       (dv_npg && npr_own == 2'd3),
		.dv_a         (du_a),
		.dv_c         (du_c),
		.dv_d         (du_d),
		.dv_msyn      (du_msyn),
		.dv_ssyn      (dv_ssyn && npr_own == 2'd3),
		.dv_rd        (dv_rd),
		.sd_lba       (sd_lba5),
		.sd_blk_cnt   (sd_blk_cnt5),
		.sd_rd        (sd_rd[8:5]),
		.sd_wr        (sd_wr[8:5]),
		.sd_ack       (sd_ack[8:5]),
		.sd_buff_addr (sd_buff_addr),
		.sd_buff_dout (sd_buff_dout),
		.sd_buff_wr   (sd_buff_wr),
		.sd_buff_din  (sd_buff_din5),
		.img_mounted  (img_mounted[8:5]),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.active       (),
		.io_adr       (),
		.io_wr        (),
		.io_rd        (),
		.io_wdat      (),
		.io_rdat      (16'h8000)
	);

	// a test device on the DW780's Unibus (cpu_tb/ubdev.v), at 777400,
	// the last one on the grant chain
	ubdev ubd (
		.clk     (clk),
		.rst     (rst),
		.ub_a    (ub_a),
		.ub_c    (ub_c),
		.ub_d    (ub_d),
		.ub_msyn (ub_msyn),
		.ub_ssyn (ud_ssyn),
		.ub_rd   (ud_rd),
		.dv_npr  (ud_npr),
		.dv_npg  (dv_npg && npr_own == 2'd2),
		.dv_a    (ud_a),
		.dv_c    (ud_c),
		.dv_d    (ud_d),
		.dv_msyn (ud_msyn),
		.dv_ssyn (dv_ssyn && npr_own == 2'd2),
		.dv_rd   (dv_rd),
		.ub_br   (ud_br),
		.ub_bg   (ud_bg),
		.ub_intr (ud_intr),
		.ub_vec  (ud_vec),
		.ub_init (ub_init)
	);

	// ---------------------------------------------------------- memory
	// 32 MB, as in the full system and the reference simulator's runs
	reg  [31:0] mem [0:(1<<23)-1];
	reg  [31:0] rdat;
	reg         ack;
	reg   [3:0] cnt;

	assign mem_rdat = (mem_stb && ack) ? rdat : 32'd0;
	assign mem_ack  = mem_stb && ack;

	// statistics for the driver
	reg  [31:0] nread, nwrite;

	initial begin
		ack = 1'b0; cnt = 0; nread = 0; nwrite = 0;
	end

	always @(posedge clk) begin
		if (!mem_stb) begin
			ack <= 1'b0;
			cnt <= 0;
		end else if (!ack) begin
			cnt <= cnt + 1'b1;
			if (cnt == MEMLAT - 1) begin
				if (mem_we) begin
					if (mem_sel[0]) mem[mem_adr[24:2]][7:0]   <= mem_wdat[7:0];
					if (mem_sel[1]) mem[mem_adr[24:2]][15:8]  <= mem_wdat[15:8];
					if (mem_sel[2]) mem[mem_adr[24:2]][23:16] <= mem_wdat[23:16];
					if (mem_sel[3]) mem[mem_adr[24:2]][31:24] <= mem_wdat[31:24];
					nwrite <= nwrite + 1;
				end else begin
					rdat <= mem[mem_adr[24:2]];
					nread <= nread + 1;
				end
				ack <= 1'b1;
			end
		end
	end

endmodule

`default_nettype wire
