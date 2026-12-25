//============================================================================
//  vax_core.v - r-vax system for MiSTer (replaces sbi.v of the original board).
//
//      cpu --- vcache (aligner) --- mmu --- vax_io --+-- vax_cache (M10K) --- vax_sdram --- 32 MB
//                                                    |
//                                                    +-- vax_sbi: SBIA 0 --- SBI --+-- RH780 (vax_mba)
//                                                                                  |   RP07 0, 1 (vax_rp07)
//                                                                                  +-- DW780 (vax_uba)
//                                                                                      Unibus: DZ11 (vax_dz11)
//                                                                                              DEUNA (vax_deuna)
//                                                                                              UDA50 (vax_uda)
//
//  The DZ11's line 0 leaves on the dz_* ports (vax_system.v puts it on the
//  MiSTer UART), its lines 1-7, a character at a time, on the tt_* ports
//  (vax_dzmb.v). The DEUNA's frames leave and arrive on the eth_* ports (its
//  frame port, see vax_deuna.v); de_en switches it on (the OSD).
//
//  The RP07s' disks are images on the SD card, served by the HPS (hps_io's
//  block devices 0 and 1; the dk_* ports).
//
//  A second master (the HPS program loader or the power-on memory test) can
//  take the SDRAM over while the CPU is held in reset; dma_en switches the
//  controller between the two. The cache is reset with the CPU, so whatever
//  that master writes is visible afterwards.
//
//  Part of the MiSTer port of r-vax (VAX CPU in Verilog by Anders Magnusson).
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_core #(
	parameter CLK_HZ   = 50000000,
	parameter CACHEIDX = 10,         // 2^CACHEIDX lines of 16 bytes
	parameter TSCALE   = 1,          // disk mechanical times / TSCALE (simulation)
	parameter CSL_HZ   = CLK_HZ      // the console module's clock (simulation)
) (
	input             clk,
	input             rst_mem,       // SDRAM controller reset (power-up only)
	input             rst_cpu,       // CPU and cache reset
	output            mem_ready,
	input       [1:0] rdphase,      // SDRAM read capture phase

	// second bus master (loader / memory test), active while rst_cpu is held
	input             dma_en,
	input             dma_req,
	input             dma_we,
	input      [22:0] dma_adr,
	input      [31:0] dma_dat,
	input       [3:0] dma_sel,
	output            dma_done,
	output     [31:0] dma_rdat,
	output      [1:0] dma_ridx,
	output            dma_rstb,

	// console serial lines
	input             tti_rx,
	output            tto_tx,
	input             tto_hold,      // the terminal has no room for more
	input             halt_req,      // console halt request (Ctrl+P, OSD): one clock
	input             con_boot,      // the console begins a bootstrap: one clock
	input             todr_ld,       // TODR <- todr_val: the time of year at
	input      [31:0] todr_val,      // power-up (vax_toy.v), one clock
	input             cpu_8600,      // the CPU at a real VAX 8600's speed (OSD),
	                                 // taken at processor initialization

	// fault finding (OSD), taken at processor initialization:
	// <0> cache off, <1> translation buffer off
	input       [1:0] diag,

	// performance counters
	output            stat_hit,
	output            stat_miss,
	output            cpu_halted,
	output            cpu_reboot,    // CPU reboot request: one clock, the
	                                 // CPU halts (code 11) right after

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
	// (vax_stx.v); the other block device signals are the RP07s'
	output     [31:0] dk_lba2,
	output            dk_rd2,
	output            dk_wr2,
	input             dk_ack2,
	output      [7:0] dk_buff_din2,
	input             img_mounted2,
	input             cs_wprot,      // its WRITE PROT button (OSD)

	// the VAX 8600's own console (vax_csl.v), instead of the monitor
	input             csl_on,
	input             rst_csl,
	input       [7:0] csl_panel,     // the front panel's switches
	output      [3:0] csl_leds,      // and lights
	output            csl_rxwait,    // it has not taken the last character

	// the tapes: hps_io block devices 3 and 4, the TU78 transports
	// (vax_tm78.v); the other signals are the RP07s' as well
	output     [31:0] tp_lba,
	output      [1:0] tp_rd,
	output      [1:0] tp_wr,
	input       [1:0] tp_ack,
	output      [7:0] tp_buff_din,
	input       [1:0] tp_mounted,

	// the UDA50: on, and its drives' mechanics take their time (the OSD);
	// its four images, hps_io block devices 5 to 8 (vax_uda.v), up to
	// sixteen blocks at a time; the other signals are the RP07s' as well
	input             du_en,
	input             du_mech,
	output     [31:0] du_lba,
	output      [5:0] du_blk_cnt,
	output      [3:0] du_rd,
	output      [3:0] du_wr,
	input       [3:0] du_ack,
	input      [12:0] du_buff_addr,
	output      [7:0] du_buff_din,
	input       [3:0] du_mounted,

	// the I/O page of the terminal's program, which runs on the UDA50's
	// processor (vt_term.v)
	output     [14:1] tm_adr,
	output            tm_wr,
	output            tm_rd,
	output     [15:0] tm_wdat,
	input      [15:0] tm_rdat,

	// the DZ11's line 0
	output            dz_txd,
	input             dz_rxd,
	output            dz_dtr,
	input             dz_co,

	// its lines 1-7 (vax_dz11.v)
	output            tt_tstb,
	output      [2:0] tt_tline,
	output      [7:0] tt_tch,
	input       [7:1] tt_rv,
	output      [2:0] tt_rline,
	input       [8:0] tt_rch,
	output            tt_rack,
	input       [7:1] tt_co,
	input       [7:1] tt_ri,
	output     [63:0] tt_lines,

	// the DEUNA: on (OSD), and its frame port
	input             de_en,
	input      [11:0] eth_fb_ad,
	input       [7:0] eth_fb_wd,
	input             eth_fb_we,
	output      [7:0] eth_fb_rd,
	output            eth_tx_req,
	output     [11:0] eth_tx_len,
	input             eth_tx_ack,
	input             eth_tx_fail,
	input             eth_rx_req,
	input      [11:0] eth_rx_len,
	output            eth_rx_ack,
	input      [47:0] eth_mac,        // its ROM's address
	output     [47:0] eth_phys,       // what it listens to
	output            eth_prom
);

	/* CPU */
	wire        mcheck;
	wire        io_err;
	wire  [4:0] io_ipl, pamm_rd;
	wire [31:0] io_mstat2, io_mear;
	wire [31:0] cpu_addr, cpu_wdata, cpu_rdata;
	wire        cpu_write, cpu_stb, cpu_ack;
	wire        cpu_pmem;
	wire  [1:0] cpu_size;
	wire        cpu_wint, cpu_probe, cpu_con;
	wire  [1:0] cpu_mode;
	wire        mmu_flt, mmu_tnv, mmu_prog;
	wire [31:0] mmu_va;
	wire  [2:0] mmu_par;
	wire        ipr_we;
	wire  [6:0] ipr_adr;
	wire [31:0] ipr_dat;
	wire [31:0] stx_cs, stx_db;
	wire        stx_int, stx_iack, stx_active, io_disk_active, du_active;

	/* the 8600's own console (below) */
	wire [31:0] cv_adr, cv_wdat, cv_rdat;
	wire        cv_stb, cv_we, cv_ack, cv_cont, cv_step, cv_hold, cv_halt;
	wire  [1:0] cv_size;
	wire  [3:0] cv_spc;
	wire  [7:0] cv_code, cc_chr, cc_out, cr_txdb;
	wire        cc_chrdy, cc_chtake, cc_outwr, cc_outidle;
	wire  [3:0] cr_txm, cr_txid, cr_dtr;
	wire        cr_txev, cr_txdev, cr_txset, cr_rxfull, cr_rxev, cr_rxset, cr_crbt;
	wire [15:0] cr_rx, cs_blk, cs_dbi, cs_dbo;
	wire  [3:0] cs_fn;
	wire  [7:0] cs_ans;
	wire        cs_ev, cs_set, cs_dset;
	wire [31:0] c_lba, s_lba, cpu_todr;
	wire        c_rd, c_wr, c_active, s_rd, s_wr;
	wire  [7:0] c_din, s_din;

	cpu cpu (
		.clk        (clk),
		.rst        (rst_cpu),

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
		.tto_hold   (tto_hold),
		.tti_rx     (tti_rx),
		.halt_req   (halt_req | cv_halt),
		.con_boot   (con_boot),
		.TODR_LD_I  (todr_ld),
		.TODR_I     (todr_val),
		.SPEED_I    (cpu_8600),
		.cpu_halted (cpu_halted),
		.cpu_reboot (cpu_reboot),
		.cpu_mcheck (mcheck),

		.IO_ERR_I   (io_err),
		.IO_MSTAT2_I(io_mstat2),
		.IO_MEAR_I  (io_mear),
		.IO_IPL_I   (io_ipl),
		.PAMM_I     (pamm_rd),

		.STX_CS_I   (stx_cs),
		.STX_DB_I   (stx_db),
		.STX_INT_I  (stx_int),
		.STX_IACK_O (stx_iack),

		.CSL_ON       (csl_on),
		.CSL_ADR_I    (cv_adr),
		.CSL_DAT_I    (cv_wdat),
		.CSL_STB_I    (cv_stb),
		.CSL_WE_I     (cv_we),
		.CSL_SIZE_I   (cv_size),
		.CSL_SPC_I    (cv_spc),
		.CSL_DAT_O    (cv_rdat),
		.CSL_ACK_O    (cv_ack),
		.CSL_CONT_I   (cv_cont),
		.CSL_STEP_I   (cv_step),
		.CSL_CODE_O   (cv_code),
		.CSL_HOLD_I   (cv_hold),
		.CSL_CHR_O    (cc_chr),
		.CSL_CHRDY_O  (cc_chrdy),
		.CSL_CHTAKE_I (cc_chtake),
		.CSL_CHR_I    (cc_out),
		.CSL_CHWR_I   (cc_outwr),
		.CSL_CHIDLE_O (cc_outidle),
		.CSL_TXDB_O   (cr_txdb),
		.CSL_TXM_O    (cr_txm),
		.CSL_TXEV_O   (cr_txev),
		.CSL_TXDEV_O  (cr_txdev),
		.CSL_TXID_I   (cr_txid),
		.CSL_TXSET_I  (cr_txset),
		.CSL_DTR_O    (cr_dtr),
		.CSL_RXFULL_O (cr_rxfull),
		.CSL_RXEV_O   (cr_rxev),
		.CSL_RX_I     (cr_rx),
		.CSL_RXSET_I  (cr_rxset),
		.CSL_CRBT_O   (cr_crbt),
		.CSL_TODR_O   (cpu_todr)
	);

	/*
	 * The 8600's own console: its T-11 runs DEC's console program from the
	 * console pack (vax_csl.v). With csl_on clear it rests, and the core's
	 * console monitor and vax_stx.v do its work.
	 */
	vax_csl #(.CLK_HZ(CSL_HZ)) csl (
		.clk          (clk),
		.rst          (rst_csl | ~csl_on),
		.panel        (csl_panel),
		.leds         (csl_leds),
		.toy          (cpu_todr),

		.rx_data      (cc_chr),
		.rx_rdy       (cc_chrdy),
		.rx_take      (cc_chtake),
		.tx_data      (cc_out),
		.tx_wr        (cc_outwr),
		.tx_rdy       (cc_outidle),

		.v_adr        (cv_adr),
		.v_wdat       (cv_wdat),
		.v_we         (cv_we),
		.v_stb        (cv_stb),
		.v_pmem       (cv_spc[3]),
		.v_vmem       (cv_spc[2]),
		.v_reg        (cv_spc[1]),
		.v_ipr        (cv_spc[0]),
		.v_size       (cv_size),
		.v_rdat       (cv_rdat),
		.v_ack        (cv_ack),
		.v_cont       (cv_cont),
		.v_step       (cv_step),
		.v_halted     (cpu_halted),
		.v_haltpos    (cv_code),
		.v_halt       (cv_halt),
		.v_todrhold   (cv_hold),

		.tx_db        (cr_txdb),
		.tx_mask      (cr_txm),
		.tx_ev        (cr_txev),
		.tx_dbev      (cr_txdev),
		.tx_id        (cr_txid),
		.tx_set       (cr_txset),
		.rx_dtr       (cr_dtr),
		.rx_full      (cr_rxfull),
		.rx_ev        (cr_rxev),
		.rx_val       (cr_rx),
		.rx_set       (cr_rxset),
		.st_blk       (cs_blk),
		.st_fn        (cs_fn),
		.st_dbi       (cs_dbi),
		.st_ev        (cs_ev),
		.st_ans       (cs_ans),
		.st_set       (cs_set),
		.st_dbo       (cs_dbo),
		.st_dbset     (cs_dset),
		.crbt_ev      (cr_crbt),

		.sd_lba       (c_lba),
		.sd_rd        (c_rd),
		.sd_wr        (c_wr),
		.sd_ack       (dk_ack2 & csl_on),
		.sd_buff_addr (dk_buff_addr),
		.sd_buff_dout (dk_buff_dout),
		.sd_buff_wr   (dk_buff_wr),
		.sd_buff_din  (c_din),
		.img_mounted  (img_mounted2),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.wprot        (cs_wprot),
		.active       (c_active)
	);
	assign csl_rxwait = csl_on & cc_chrdy;
	assign dk_lba2 = csl_on ? c_lba : s_lba;
	assign dk_rd2  = csl_on ? c_rd  : s_rd;
	assign dk_wr2  = csl_on ? c_wr  : s_wr;
	assign dk_buff_din2 = csl_on ? c_din : s_din;

	/*
	 * The console block storage: STXCS and STXDB, and the console's RL02,
	 * the console pack's image (block device 2), served as the console
	 * program serves them.
	 */
	vax_stx stx (
		.clk          (clk),
		.rst          (rst_cpu),
		.ipr_we       (ipr_we),
		.ipr_adr      (ipr_adr),
		.ipr_dat      (ipr_dat),
		.stxcs        (stx_cs),
		.stxdb        (stx_db),
		.intreq       (stx_int),
		.intack       (stx_iack),
		.sd_lba       (s_lba),
		.sd_rd        (s_rd),
		.sd_wr        (s_wr),
		.sd_ack       (dk_ack2 & ~csl_on),
		.sd_buff_addr (dk_buff_addr),
		.sd_buff_dout (dk_buff_dout),
		.sd_buff_wr   (dk_buff_wr),
		.sd_buff_din  (s_din),
		.img_mounted  (img_mounted2),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.wprot        (cs_wprot),
		.active       (stx_active),
		.csl          (csl_on),
		.csl_ev       (cs_ev),
		.csl_blk      (cs_blk),
		.csl_fn       (cs_fn),
		.csl_dbi      (cs_dbi),
		.csl_ans      (cs_ans),
		.csl_set      (cs_set),
		.csl_dbo      (cs_dbo),
		.csl_dset     (cs_dset)
	);
	assign disk_active = io_disk_active | stx_active | c_active | du_active;

	/* alignment unit: splits unaligned/partial accesses into longwords */
	wire        va_write, va_stb, va_ack;
	wire [31:0] va_addr, va_wdata, va_rdata;
	wire  [3:0] va_sel;

	vcache vcache (
		.clk        (clk),
		.rst        (rst_cpu),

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

	/* memory management: translation buffer, page table walks, faults */
	wire        bus_write, bus_stb, bus_ack, bus_rmod;
	wire [31:0] bus_addr, bus_wdata, bus_rdata;
	wire  [3:0] bus_sel;

	mmu mmu (
		.clk        (clk),
		.rst        (rst_cpu),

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
		.tb_off     (diag[1]),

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

	/*
	 * Behind the MMU: installed memory (the cache) and the 8600's I/O
	 * side (vax_io.v, vax_sbi.v).
	 */
	wire        mem_stb, mem_we, mem_ack;
	wire [31:0] mem_adr, mem_wdat, mem_rdat;
	wire [21:0] mem_pre;
	wire  [3:0] mem_sel;

	/* the DW780's Unibus (the DZ11 below) */
	wire [17:0] ub_a;
	wire  [1:0] ub_c;
	wire [15:0] ub_d, ub_rd, ub_vec;
	wire        ub_msyn, ub_ssyn, ub_intr, ub_init;
	wire  [3:0] ub_br, ub_bg;
	/* the devices on it: the DZ11 first on the grant chain, then the DEUNA
	   and, last, as its User Guide wants it, the UDA50 */
	wire [15:0] dz_rd, dz_vec, de_rd, de_vec, du_rdat, du_vec;
	wire        dz_ssyn, dz_intr, de_ssyn, de_intr, du_ssyn, du_intr;
	wire  [3:0] dz_br, de_br, du_br;
	assign ub_ssyn = dz_ssyn | de_ssyn | du_ssyn;
	assign ub_rd   = dz_ssyn ? dz_rd : de_ssyn ? de_rd : du_rdat;
	assign ub_br   = dz_br | de_br | du_br;
	assign ub_intr = dz_intr | de_intr | du_intr;
	assign ub_vec  = dz_intr ? dz_vec : de_intr ? de_vec : du_vec;
	/*
	 * BR5 is everybody's: the grant goes to the DZ11 if it asks, to the
	 * DEUNA only in the grant's first clock and only if the DZ11 is not
	 * asking then, and to the UDA50 if neither is, as a grant passes down a
	 * Unibus chain. The DZ11 drops BR5 the clock after it has taken the
	 * grant, and the adapter drops the grant a clock later: the DEUNA must
	 * not take that clock as a grant of its own (its vector would never be
	 * read, its interrupt lost). Found by Akio Itoh with his NIC on the same
	 * chain.
	 */
	reg   [3:0] ub_bg_q;
	initial ub_bg_q = 4'd0;
	always @(posedge clk)
		ub_bg_q <= ub_bg;
	wire  [3:0] de_bg = ub_bg & ~ub_bg_q & ~dz_br;
	wire  [3:0] du_bg = de_bg & ~de_br;
	/*
	 * The DEUNA and the UDA50 as DMA masters: a grant is the DEUNA's if it
	 * was asking when the adapter gave it, and stays with who got it.
	 */
	wire [17:0] dv_a, de_a, du_a;
	wire  [1:0] dv_c, de_c, du_c;
	wire [15:0] dv_d, dv_rd, de_d, du_d;
	wire        dv_npr, dv_npg, dv_msyn, dv_ssyn;
	wire        de_npr, de_msyn, du_npr, du_msyn;
	reg         dv_du;
	initial dv_du = 1'b0;
	always @(posedge clk)
		if (!dv_npg)
			dv_du <= !de_npr;
	assign dv_npr  = dv_npg ? (dv_du ? du_npr : de_npr) : de_npr | du_npr;
	assign dv_msyn = dv_du ? du_msyn : de_msyn;
	assign dv_a    = dv_du ? du_a : de_a;
	assign dv_c    = dv_du ? du_c : de_c;
	assign dv_d    = dv_du ? du_d : de_d;

	vax_io #(.CLK_HZ(CLK_HZ), .MEMMB(32), .TSCALE(TSCALE)) io (
		.clk      (clk),
		.rst      (rst_cpu),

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
		.m_pre    (mem_pre),
		.m_wdat   (mem_wdat),
		.m_sel    (mem_sel),
		.m_rdat   (mem_rdat),
		.m_ack    (mem_ack),

		.io_err   (io_err),
		.io_mstat2(io_mstat2),
		.io_mear  (io_mear),
		.io_ipl   (io_ipl),

		.sd_lba0      (dk_lba0),
		.sd_lba1      (dk_lba1),
		.sd_rd        (dk_rd),
		.sd_wr        (dk_wr),
		.sd_ack       (dk_ack),
		.sd_buff_addr (dk_buff_addr),
		.sd_buff_dout (dk_buff_dout),
		.sd_buff_wr   (dk_buff_wr),
		.sd_buff_din0 (dk_buff_din0),
		.sd_buff_din1 (dk_buff_din1),
		.img_mounted  (img_mounted),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.disk_active  (io_disk_active),
		.tp_lba       (tp_lba),
		.tp_rd        (tp_rd),
		.tp_wr        (tp_wr),
		.tp_ack       (tp_ack),
		.tp_buff_din  (tp_buff_din),
		.tp_mounted   (tp_mounted),
		// the Unibus: the DZ11, the DEUNA and the UDA50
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

	/* the DZ11 at 760100, vectors 300 and 304, BR5 */
	vax_dz11 #(.CLK_HZ(CLK_HZ)) dz (
		.clk     (clk),
		.rst     (rst_cpu),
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
		.rxd     (dz_rxd),
		.dtr0    (dz_dtr),
		.co0     (dz_co),
		.lt_stb  (tt_tstb),
		.lt_line (tt_tline),
		.lt_ch   (tt_tch),
		.lr_v    (tt_rv),
		.lr_line (tt_rline),
		.lr_ch   (tt_rch),
		.lr_ack  (tt_rack),
		.co      (tt_co),
		.ri      (tt_ri),
		.lines   (tt_lines)
	);

	/* the DEUNA at 774510, vector 120, BR5 */
	vax_deuna #(.CLK_HZ(CLK_HZ)) de (
		.clk      (clk),
		.pwr      (rst_mem),             // power-up: its self-test
		.rst      (rst_cpu),
		.en       (de_en),
		.ub_a     (ub_a),
		.ub_c     (ub_c),
		.ub_d     (ub_d),
		.ub_msyn  (ub_msyn),
		.ub_ssyn  (de_ssyn),
		.ub_rd    (de_rd),
		.ub_br    (de_br),
		.ub_bg    (de_bg),               // the DZ11 first
		.ub_intr  (de_intr),
		.ub_vec   (de_vec),
		.ub_init  (ub_init),
		.dv_npr   (de_npr),
		.dv_npg   (dv_npg && !dv_du),
		.dv_a     (de_a),
		.dv_c     (de_c),
		.dv_d     (de_d),
		.dv_msyn  (de_msyn),
		.dv_ssyn  (dv_ssyn && !dv_du),
		.dv_rd    (dv_rd),
		.fb_ad    (eth_fb_ad),
		.fb_wd    (eth_fb_wd),
		.fb_we    (eth_fb_we),
		.fb_rd    (eth_fb_rd),
		.tx_req   (eth_tx_req),
		.tx_len   (eth_tx_len),
		.tx_ack   (eth_tx_ack),
		.tx_fail  (eth_tx_fail),
		.rx_req   (eth_rx_req),
		.rx_len   (eth_rx_len),
		.rx_ack   (eth_rx_ack),
		.mac      (eth_mac),
		.phys     (eth_phys),
		.prom     (eth_prom)
	);

	/* the UDA50 at 772150, BR5, its vector from the host */
	vax_uda #(.CLK_HZ(CLK_HZ)) du (
		.clk          (clk),
		.pwr          (rst_mem),
		.rst          (rst_cpu),
		.en           (du_en),
		.mech         (du_mech),
		.ub_a         (ub_a),
		.ub_c         (ub_c),
		.ub_d         (ub_d),
		.ub_msyn      (ub_msyn),
		.ub_ssyn      (du_ssyn),
		.ub_rd        (du_rdat),
		.ub_br        (du_br),
		.ub_bg        (du_bg),           // the last one
		.ub_intr      (du_intr),
		.ub_vec       (du_vec),
		.ub_init      (ub_init),
		.dv_npr       (du_npr),
		.dv_npg       (dv_npg && dv_du),
		.dv_a         (du_a),
		.dv_c         (du_c),
		.dv_d         (du_d),
		.dv_msyn      (du_msyn),
		.dv_ssyn      (dv_ssyn && dv_du),
		.dv_rd        (dv_rd),
		.sd_lba       (du_lba),
		.sd_blk_cnt   (du_blk_cnt),
		.sd_rd        (du_rd),
		.sd_wr        (du_wr),
		.sd_ack       (du_ack),
		.sd_buff_addr (du_buff_addr),
		.sd_buff_dout (dk_buff_dout),
		.sd_buff_wr   (dk_buff_wr),
		.sd_buff_din  (du_buff_din),
		.img_mounted  (du_mounted),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.active       (du_active),
		.io_adr       (tm_adr),
		.io_wr        (tm_wr),
		.io_rd        (tm_rd),
		.io_wdat      (tm_wdat),
		.io_rdat      (tm_rdat)
	);

	/* memory: 32 MB at physical 0x00000000-0x01FFFFFF */

	wire        c_req, c_we;
	wire [22:0] c_adr;
	wire [31:0] c_dat;
	wire  [3:0] c_sel;

	/* SDRAM port arbitration nets (driven below) */
	wire        m_busy;
	wire        cache_done, cache_rstb;
	wire        m_done;
	wire [31:0] m_rdat;
	wire  [1:0] m_ridx;
	wire        m_rstb;

	vax_cache #(.IDXB(CACHEIDX), .AB(23)) cache (
		.clk      (clk),
		.rst      (rst_cpu),

		.STB_I    (mem_stb),
		.ADR_I    (mem_adr),
		.PRE_I    (mem_pre),
		.DIS_I    (diag[0]),
		.DAT_I    (mem_wdat),
		.SEL_I    (mem_sel),
		.WE_I     (mem_we),
		.DAT_O    (mem_rdat),
		.ACK_O    (mem_ack),

		.req      (c_req),
		.req_we   (c_we),
		.req_adr  (c_adr),
		.req_dat  (c_dat),
		.req_sel  (c_sel),
		.req_done (cache_done),
		.rd_dat   (m_rdat),
		.rd_idx   (m_ridx),
		.rd_stb   (cache_rstb),

		.stat_hit (stat_hit),
		.stat_miss(stat_miss)
	);

	/*
	 * SDRAM port arbitration: the loader/memory test or the cache.
	 * The owner is latched when the controller accepts the request, so a
	 * transaction that was already in flight when dma_en changed still
	 * acknowledges the master that started it instead of the new one.
	 */
	wire        m_req = dma_en ? dma_req : c_req;
	wire        m_we  = dma_en ? dma_we  : c_we;
	wire [22:0] m_adr = dma_en ? dma_adr : c_adr;
	wire [31:0] m_dat = dma_en ? dma_dat : c_dat;
	wire  [3:0] m_sel = dma_en ? dma_sel : c_sel;

	reg         own_dma;
	initial     own_dma = 1'b0;
	always @(posedge clk)
		if (!m_busy) own_dma <= dma_en;      // latched with the request

	assign dma_done = own_dma & m_done;
	assign dma_rdat = m_rdat;
	assign dma_ridx = m_ridx;
	assign dma_rstb = own_dma & m_rstb;

	assign cache_done = ~own_dma & m_done;
	assign cache_rstb = ~own_dma & m_rstb;

	vax_sdram #(.CLK_HZ(CLK_HZ)) sdram (
		.clk      (clk),
		.rst      (rst_mem),
		.ready    (mem_ready),
		.rdphase  (rdphase),
		.busy     (m_busy),

		.req      (m_req),
		.req_we   (m_we),
		.req_adr  (m_adr),
		.req_dat  (m_dat),
		.req_sel  (m_sel),
		.req_done (m_done),
		.rd_dat   (m_rdat),
		.rd_idx   (m_ridx),
		.rd_stb   (m_rstb),

		.sd_a     (sd_a),
		.sd_ba    (sd_ba),
		.sd_ncs   (sd_ncs),
		.sd_nras  (sd_nras),
		.sd_ncas  (sd_ncas),
		.sd_nwe   (sd_nwe),
		.sd_dqml  (sd_dqml),
		.sd_dqmh  (sd_dqmh),
		.sd_dq_o  (sd_dq_o),
		.sd_dq_oe (sd_dq_oe),
		.sd_dq_i  (sd_dq_i)
	);


endmodule

`default_nettype wire
