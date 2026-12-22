//============================================================================
//  vax_io.v - the VAX 8600 MBox's view of the physical address space: the
//  physical address memory map (PAMM), the memory arrays, I/O adapter 0
//  (SBIA 0, vax_sbi.v) with the nexus on its SBI, and non-existent memory;
//  and the MBox's DMA port, which SBIA 0 uses for the SBI's DMA.
//
//        MMU ---+--- PAMM code 00-07: memory array slot 0-7 (the cache and
//               |    SDRAM, or the test bench's memory array)
//               +--- PAMM code 18: SBIA 0 --- SBI --- TR 3 DW780,
//               |                                     TR 8, 9 RH780s
//               +--- anything else: non-existent memory (machine check)
//
//        SBIA 0 DMA ---- PAMM ---- memory arrays (or aborted: not memory)
//
//  The PAMM (VAX 8600/8650 System Fault Isolation Manual EK-8600S-MM-004,
//  M-03) holds a five-bit code for every megabyte of the 1 GB physical
//  address space, addressed by PA<29:20>: 00-07 array slot, 18-1B ABus
//  adapter 0-3, 1F non-existent. Software reaches it with the IPRs PAMACC
//  and PAMLOC: a write to PAMACC puts its code (<4:0>) into the entry of
//  the megabyte its own <29:20> names; a read of PAMACC gives the code of
//  the megabyte PAMLOC<29:20> selects (VAX Hardware Handbook, volume 1,
//  figures 10-58 and 10-59: "contains both the address of the location to
//  be loaded and the data to be stored"; DEC's EDKAX, test 7, writes it
//  so). Processor
//  initialization loads it as the console does when it sizes the system:
//  32 MB as eight 4 MB arrays in slots 0-7, SBIA 0 at 2000 0000 - 21FF FFFF,
//  everything else 1F. A memory reference goes to its slot's array at the
//  offset PA<21:0>; with the console's map that is the physical address
//  itself.
//
//  A CPU reference the PAMM gives any code other than an array slot or
//  adapter 0 is aborted: the MBox reports an MBox fatal error (non-existent
//  memory, MSTAT2<03>, the code in MSTAT2<20:16>) and the EBox takes a
//  machine check, for reads and writes alike. A reference SBIA 0 cannot
//  complete ends the same way with a CP I/O buffer error (MSTAT2<02>); read
//  data it marks bad, with the ABus bad data code (MSTAT2<14>). MSTAT2 and
//  MEAR (the physical address) go to the CPU for the machine check frame.
//
//  Every reference carries a byte mask (sel): a write writes only those
//  bytes, a read to an I/O adapter asks for a word or a longword.
//
//  The CPU port. The MMU keeps a reference (strobe, address, data) on the
//  port until it is acknowledged and takes its strobe away for a clock
//  before the next one. The MBox takes the reference into a latch, and the
//  PAMM code of its megabyte with it, so that everything behind the port -
//  the PAMM decision, the array address, SBIA 0's decoding, the cache's
//  comparisons - starts at a register and not at the end of the CPU's and
//  the MMU's logic; the IPR writes come through a register as well. The
//  cache's RAMs are read meanwhile with the address on its way (m_pre), so
//  the latch costs no time: a cache hit is answered in the second clock as
//  before. The answers (acknowledge, data, error) are registered; they
//  outlast the latched strobe by a clock, so the MMU's own strobe, which has
//  gone by then, and the latched one, which a new reference has not reached
//  yet, qualify them.
//
//  DMA. SBIA 0's receiver sends the MBox the SBI's DMA one longword at a
//  time (dma_*). The PAMM is looked up for it too: a DMA reference whose
//  code is not a memory array is aborted (dma_nxm; the Fault Isolation
//  Manual's M-03, "DMA requests which result in a PAMM code of 1X"). The
//  memory port is shared between the CPU and DMA a reference at a time, the
//  CPU and DMA taking turns when both want it, so that neither waits for
//  more than one of the other's references. DMA goes through the cache
//  like the CPU's references, so the two always see the same memory.
//
//  On the SBI: the DW780 Unibus adapter at TR 3 (vax_uba.v, Unibus 0 at
//  2010 0000, its own interrupts on BR4), its Unibus on the ub_*/dv_*
//  ports (nothing on it in the core yet; the CPU bench puts a test device
//  there);
//  the RH780 Massbus adapter at TR 8 (vax_mba.v, interrupts on BR5) with two
//  RP07 drives, units 0 and 1 (vax_rp07.v), whose disks are the images the
//  HPS serves; and another RH780 at TR 9 (BR5 too) with a TM78 tape
//  formatter, unit 0, and its two TU78 transports (vax_tm78.v), whose tapes
//  are images as well. The adapters are SBI masters: the SBI's arbitration
//  gives the lower TR the bus first, so the DW780 goes before the RH780s,
//  and the disks before the tapes.
//
//  Used by vax_core.v and by the CPU test bench (sim/cpu_tb/tb_cpu.v), so
//  that both see the same machine.
//
//  Part of the MiSTer port of r-vax (VAX CPU in Verilog by Anders Magnusson).
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_io #(
	parameter CLK_HZ = 50000000,
	parameter MEMMB  = 32,           // installed memory, megabytes (4 MB arrays)
	parameter TSCALE = 1             // the disks' mechanical times divided by
	                                 // this (simulation)
) (
	input             clk,
	input             rst,           // processor initialization

	// physical bus from the MMU (the MBox's CPU port)
	input             stb,
	input             we,
	input      [31:0] adr,
	input      [31:0] wdat,
	input       [3:0] sel,           // byte mask
	input             rmod,          // a read with modify intent (read modify)
	output     [31:0] rdat,
	output            ack,

	// IPR writes (MTPR PAMLOC, PAMACC) and the code at PAMLOC (MFPR PAMACC)
	input             ipr_we,
	input       [6:0] ipr_adr,
	input      [31:0] ipr_dat,
	output reg  [4:0] pamm_rd,

	// memory port: m_adr is the array address, {slot, PA<21:0>}; m_pre is
	// m_adr<21:0> a clock before the reference is on the port (the cache
	// reads its RAMs with it); m_ack and m_rdat are the memory's registered
	// answer, which may outlast m_stb by a clock (the strobes of the
	// reference qualify them here)
	output            m_stb,
	output            m_we,
	output     [31:0] m_adr,
	output     [21:0] m_pre,
	output     [31:0] m_wdat,
	output      [3:0] m_sel,
	input      [31:0] m_rdat,
	input             m_ack,

	// to the CPU
	output            io_err,        // the reference failed: machine check
	output reg [31:0] io_mstat2,     // MBox status 2 of the error
	output reg [31:0] io_mear,       // MBox error address register
	output      [4:0] io_ipl,        // highest adapter interrupt request

	// disk images (hps_io block devices): RP07 units 0 and 1 on the RH780
	output     [31:0] sd_lba0,
	output     [31:0] sd_lba1,
	output      [1:0] sd_rd,
	output      [1:0] sd_wr,
	input       [1:0] sd_ack,
	input       [8:0] sd_buff_addr,
	input       [7:0] sd_buff_dout,
	input             sd_buff_wr,
	output      [7:0] sd_buff_din0,
	output      [7:0] sd_buff_din1,
	input       [1:0] img_mounted,
	input             img_readonly,
	input      [63:0] img_size,
	output            disk_active,

	// tape images (two more block devices): TU78 transports 0 and 1; the
	// block's data come and go on the lines above
	output     [31:0] tp_lba,        // for both
	output      [1:0] tp_rd,
	output      [1:0] tp_wr,
	input       [1:0] tp_ack,
	output      [7:0] tp_buff_din,   // for both
	input       [1:0] tp_mounted,

	// the DW780's Unibus (see vax_uba.v): devices attach here
	output     [17:0] ub_a,
	output      [1:0] ub_c,
	output     [15:0] ub_d,
	output            ub_msyn,
	input             ub_ssyn,
	input      [15:0] ub_rd,
	input             dv_npr,
	output            dv_npg,
	input      [17:0] dv_a,
	input       [1:0] dv_c,
	input      [15:0] dv_d,
	input             dv_msyn,
	output            dv_ssyn,
	output     [15:0] dv_rd,
	input       [3:0] ub_br,
	output      [3:0] ub_bg,
	input             ub_intr,
	input      [15:0] ub_vec,
	output            ub_init
);

	localparam [6:0] IPR_PAMACC = 7'h40, IPR_PAMLOC = 7'h41;

	/* ----------------------------------------------------------- PAMM */
	// the console's map: MEMMB megabytes of 4 MB arrays, then SBIA 0
	function [4:0] pamm_std(input [9:0] mb);
		pamm_std = (mb < MEMMB)          ? {2'b00, mb[4:2]} :
		           (mb[9:5] == 5'b10000) ? 5'h18 : 5'h1F;
	endfunction

	// three copies, written together: one is read for every CPU reference,
	// one for every DMA reference, one at PAMLOC for MFPR PAMACC
	(* ramstyle = "M10K" *) reg [4:0] pamm  [0:1023];
	(* ramstyle = "M10K" *) reg [4:0] pamm2 [0:1023];
	(* ramstyle = "M10K" *) reg [4:0] pamm3 [0:1023];
	integer k;
	initial
		for (k = 0; k < 1024; k = k + 1) begin
			pamm[k]  = (k < MEMMB) ? k / 4 : (k >= 512 && k < 544) ? 5'h18 : 5'h1F;
			pamm2[k] = (k < MEMMB) ? k / 4 : (k >= 512 && k < 544) ? 5'h18 : 5'h1F;
			pamm3[k] = (k < MEMMB) ? k / 4 : (k >= 512 && k < 544) ? 5'h18 : 5'h1F;
		end

	// the IPR writes, through a register (the CPU has no reference on the
	// port for several clocks after an MTPR)
	reg         iw;
	reg   [6:0] ia;
	reg  [31:0] id;
	initial iw = 1'b0;
	always @(posedge clk) begin
		iw <= ipr_we && !rst;
		ia <= ipr_adr;
		id <= ipr_dat;
	end

	reg   [9:0] pamloc;
	reg  [10:0] walk;               // initialization: rewrite every entry
	wire        walking = ~walk[10];
	reg         pw;
	reg   [9:0] pw_a;
	reg   [4:0] pw_d;

	always @* begin
		pw   = 1'b0;
		pw_a = id[29:20];	// MTPR PAMACC: the entry it names
		pw_d = id[4:0];
		if (walking) begin
			pw   = 1'b1;
			pw_a = walk[9:0];
			pw_d = pamm_std(walk[9:0]);
		end else if (iw && ia == IPR_PAMACC)
			pw = 1'b1;
	end

	// the DMA port (SBIA 0's receiver)
	wire        dma_stb, dma_we;
	wire [31:0] dma_adr, dma_wdat;
	wire  [3:0] dma_sel;

	// the CPU port's latch: the MMU's reference, and with it (code_q) the
	// PAMM code of the megabyte its address is in
	reg         stb_r, we_r, rmod_r;
	reg  [31:0] adr_r, wdat_r;
	reg   [3:0] sel_r;
	initial stb_r = 1'b0;
	always @(posedge clk) begin
		stb_r  <= stb && !rst;
		we_r   <= we;
		rmod_r <= rmod;
		adr_r  <= adr;
		wdat_r <= wdat;
		sel_r  <= sel;
	end

	reg   [4:0] code_q;             // pamm[PA<29:20>] of adr_r
	reg         mb_ok;              // not written while it was read
	reg   [4:0] dcode_q;            // the same for the DMA address, a clock
	reg   [9:0] dmb_q;              // after it
	reg         dmb_ok;
	always @(posedge clk) begin
		if (pw) begin
			pamm[pw_a]  <= pw_d;
			pamm2[pw_a] <= pw_d;
			pamm3[pw_a] <= pw_d;
		end
		code_q  <= pamm[adr[29:20]];
		mb_ok   <= !(pw && pw_a == adr[29:20]);
		dcode_q <= pamm3[dma_adr[29:20]];
		dmb_q   <= dma_adr[29:20];
		dmb_ok  <= !(pw && pw_a == dma_adr[29:20]);
		pamm_rd <= pamm2[pamloc];
	end

	initial begin
		walk   = 11'h400;
		pamloc = 10'd0;
	end
	always @(posedge clk)
		if (rst) begin
			walk   <= 11'd0;
			pamloc <= 10'd0;
		end else begin
			if (walking)
				walk <= walk + 11'd1;
			if (iw && ia == IPR_PAMLOC)
				pamloc <= id[29:20];
		end

	// The latched reference has its code with it (the PAMM was read with
	// the address the latch took), unless the entry was being written in
	// that clock: then the reference waits for the next read. The DMA
	// address comes from a register already; its code is a clock behind
	// it, and the comparison says when the two belong together.
	wire look   = stb_r && !walking && mb_ok;
	wire is_mem = look && (code_q[4:3] == 2'b00);
	wire is_ioa = look && (code_q == 5'h18);
	wire is_nxm = look && !is_mem && !is_ioa;

	wire dlook  = dma_stb && !walking && dmb_ok && (dmb_q == dma_adr[29:20]);
	wire d_mem  = dlook && (dcode_q[4:3] == 2'b00);
	wire d_nxm  = dlook && !d_mem;

	/* ---------------------------------------------- memory: CPU or DMA */
	// gnt: the memory port is DMA's. It changes hands only between
	// references, and when both want it they take turns: in any clock
	// with no strobe on the port. (Not waiting for the acknowledge to
	// drop as well: the cache keeps it up for the clock after the strobe
	// goes, and the CPU's references can come with that one clock
	// between them, so DMA never got its turn while the CPU kept the port
	// busy - an RP07 transfer then ended in data late. The acknowledge of
	// that clock is the last reference's, and it is gone in the next,
	// before the new owner's first.)
	reg  gnt;
	initial gnt = 1'b0;
	wire c_stb = gnt ? d_mem : is_mem;
	always @(posedge clk)
		if (rst)
			gnt <= 1'b0;
		else if (!c_stb)
			gnt <= gnt ? (d_mem && !is_mem) : d_mem;

	assign m_stb  = c_stb;
	assign m_we   = gnt ? dma_we : we_r;
	// the array address: the slot from the PAMM, the offset PA<21:0>
	assign m_adr  = gnt ? {7'd0, dcode_q[2:0], dma_adr[21:0]} :
	                      {7'd0, code_q[2:0], adr_r[21:0]};
	// and the offset a clock early, straight from the MMU, for the cache
	// to read its RAMs with (the DMA address has no earlier form: a DMA
	// reference takes the clock more that it always took)
	assign m_pre  = gnt ? dma_adr[21:0] : adr[21:0];
	assign m_wdat = gnt ? dma_wdat : wdat_r;
	assign m_sel  = gnt ? dma_sel : sel_r;

	// the answers belong to the reference in the latch (see above): the
	// first clock of a reference never takes one, and while the strobe is
	// down the CPU's side takes none (the aligner gates every answer with
	// the CPU's strobe). The strobe itself is not looked at here: it can
	// come out of the MMU's translation buffer in the same clock (mmu.v),
	// and the answers go up to the CPU's state machine.
	wire live     = stb_r;
	wire cpu_mack = !gnt && live && m_ack;
	wire dma_mack = gnt && dma_stb && m_ack;

	reg  d_nxm_q;
	initial d_nxm_q = 1'b0;
	always @(posedge clk)
		d_nxm_q <= d_nxm && !d_nxm_q;

	/* ------------------------------------------------- SBIA 0 and SBI */
	wire        sb_cmd, sb_ack, sb_err, sb_bad;
	wire  [3:0] sb_fn, sb_msk;
	wire [27:0] sb_adr;
	wire [31:0] sb_wdat, sb_rdat;
	wire        nx_ack, nx_busy, nx_err, nx_rds;
	wire [31:0] nx_rdat;
	wire        dm_done, dm_nr, dm_busy, dm_rds, dm_idle;
	wire [63:0] dm_rdat;
	wire        sb_unjam;
	wire        sb_fault, sb_pe, sb_wsq, sb_mxt, sb_urd;   // SBI faults
	wire  [4:0] sb_mid;
	wire        uba_flt, mba_flt, mbb_flt;
	wire        dm_req;
	wire  [3:0] dm_fn, dm_msk, dm_msk2;
	wire [27:0] dm_adr;
	wire [63:0] dm_wdat;
	wire  [4:0] dm_id;
	wire        mba_req, mbb_req;
	wire  [3:0] uba_req;            // REQ4-REQ7 from the DW780

	vax_sbi #(.CLK_HZ(CLK_HZ), .MEMMB(MEMMB)) sbia0 (
		.clk      (clk),
		.rst      (rst),
		.stb      (is_ioa),
		.cyc      (stb_r),
		.we       (we_r),
		.adr      (adr_r),
		.wdat     (wdat_r),
		.sel      (sel_r),
		.rmod     (rmod_r),
		.rdat     (sb_rdat),
		.ack      (sb_ack),
		.err      (sb_err),
		.bad      (sb_bad),
		.ipl      (io_ipl),
		.sbi_cmd  (sb_cmd),
		.sbi_fn   (sb_fn),
		.sbi_adr  (sb_adr),
		.sbi_msk  (sb_msk),
		.sbi_wdat (sb_wdat),
		.sbi_unjam(sb_unjam),
		.nx_ack   (nx_ack),
		.nx_busy  (nx_busy),
		.nx_err   (nx_err),
		.nx_rds   (nx_rds),
		.nx_rdat  (nx_rdat),
		.sbi_fault(sb_fault),
		.sbi_pe   (sb_pe),
		.sbi_wsq  (sb_wsq),
		.sbi_mxt  (sb_mxt),
		.sbi_urd  (sb_urd),
		.sbi_mid  (sb_mid),
		.nx_flt   (uba_flt | mba_flt | mbb_flt),
		.dm_req   (dm_req),
		.dm_fn    (dm_fn),
		.dm_adr   (dm_adr),
		.dm_msk   (dm_msk),
		.dm_msk2  (dm_msk2),
		.dm_wdat  (dm_wdat),
		.dm_id    (dm_id),
		.dm_done  (dm_done),
		.dm_nr    (dm_nr),
		.dm_busy  (dm_busy),
		.dm_rds   (dm_rds),
		.dm_rdat  (dm_rdat),
		.dm_idle  (dm_idle),
		.dma_stb  (dma_stb),
		.dma_we   (dma_we),
		.dma_adr  (dma_adr),
		.dma_wdat (dma_wdat),
		.dma_sel  (dma_sel),
		.dma_rdat (m_rdat),
		.dma_ack  (dma_mack),
		.dma_nxm  (d_nxm_q),
		.req4     ({12'd0, uba_req[0], 3'd0}),
		.req5     ({6'd0, mbb_req, mba_req, 4'd0, uba_req[1], 3'd0}),
		.req6     ({12'd0, uba_req[2], 3'd0}),
		.req7     ({12'd0, uba_req[3], 3'd0})
	);

	/* --------------------------------- SBI arbitration among masters */
	// The masters are the DW780 (TR 3) and the RH780s (TR 8, TR 9); the
	// lower TR wins. A master keeps the SBI from its request to the
	// receiver's answer (done, no response or busy); a request withdrawn
	// before the receiver took it gives the SBI back at once.
	wire        uba_dm_req, mba_dm_req, mbb_dm_req;
	wire  [3:0] uba_dm_fn, uba_dm_msk, uba_dm_msk2;
	wire  [3:0] mba_dm_fn, mba_dm_msk, mba_dm_msk2;
	wire  [3:0] mbb_dm_fn, mbb_dm_msk, mbb_dm_msk2;
	wire [27:0] uba_dm_adr, mba_dm_adr, mbb_dm_adr;
	wire [63:0] uba_dm_wdat, mba_dm_wdat, mbb_dm_wdat;
	wire  [4:0] uba_dm_id, mba_dm_id, mbb_dm_id;
	reg   [1:0] dmo;                // 0 none, 1 DW780, 2 and 3 the RH780s
	initial dmo = 2'd0;
	wire        own_req = (dmo == 2'd1) ? uba_dm_req :
	                      (dmo == 2'd2) ? mba_dm_req :
	                      (dmo == 2'd3) ? mbb_dm_req : 1'b0;
	always @(posedge clk)
		if (rst)
			dmo <= 2'd0;
		else if (dmo == 2'd0)
			dmo <= uba_dm_req ? 2'd1 : mba_dm_req ? 2'd2 :
			       mbb_dm_req ? 2'd3 : 2'd0;
		else if (dm_done || dm_nr || dm_busy || (!own_req && dm_idle))
			dmo <= 2'd0;

	assign dm_req  = own_req;
	assign dm_fn   = (dmo == 2'd1) ? uba_dm_fn   : dmo[0] ? mbb_dm_fn   : mba_dm_fn;
	assign dm_adr  = (dmo == 2'd1) ? uba_dm_adr  : dmo[0] ? mbb_dm_adr  : mba_dm_adr;
	assign dm_msk  = (dmo == 2'd1) ? uba_dm_msk  : dmo[0] ? mbb_dm_msk  : mba_dm_msk;
	assign dm_msk2 = (dmo == 2'd1) ? uba_dm_msk2 : dmo[0] ? mbb_dm_msk2 : mba_dm_msk2;
	assign dm_wdat = (dmo == 2'd1) ? uba_dm_wdat : dmo[0] ? mbb_dm_wdat : mba_dm_wdat;
	assign dm_id   = (dmo == 2'd1) ? uba_dm_id   : dmo[0] ? mbb_dm_id   : mba_dm_id;

	/* ------------------------------------- TR 3: the DW780 and its Unibus */
	wire        uba_ack, uba_busy, uba_err, uba_rds;
	wire [31:0] uba_rdat;

	vax_uba #(.CLK_HZ(CLK_HZ), .TR(4'd3), .UBN(2'd0), .ILV(2'd0)) uba0 (
		.clk      (clk),
		.rst      (rst),
		.sbi_cmd  (sb_cmd),
		.sbi_fn   (sb_fn),
		.sbi_adr  (sb_adr),
		.sbi_msk  (sb_msk),
		.sbi_wdat (sb_wdat),
		.nx_ack   (uba_ack),
		.nx_busy  (uba_busy),
		.nx_err   (uba_err),
		.nx_rds   (uba_rds),
		.nx_rdat  (uba_rdat),
		.sbi_unjam(sb_unjam),
		.sbi_fault(sb_fault),
		.sbi_pe   (sb_pe),
		.sbi_wsq  (sb_wsq),
		.sbi_mxt  (sb_mxt),
		.sbi_urd  (sb_urd),
		.sbi_mid  (sb_mid),
		.flt      (uba_flt),
		.dm_req   (uba_dm_req),
		.dm_fn    (uba_dm_fn),
		.dm_adr   (uba_dm_adr),
		.dm_msk   (uba_dm_msk),
		.dm_msk2  (uba_dm_msk2),
		.dm_wdat  (uba_dm_wdat),
		.dm_id    (uba_dm_id),
		.dm_done  (dm_done && dmo == 2'd1),
		.dm_nr    (dm_nr && dmo == 2'd1),
		.dm_busy  (dm_busy && dmo == 2'd1),
		.dm_rds   (dm_rds),
		.dm_rdat  (dm_rdat),
		.req      (uba_req),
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

	// TR 8: the RH780 and its Massbus
	wire        mba_ack, mba_busy, mba_err;
	wire [31:0] mba_rdat;
	wire        mb_dem, mb_ctod, mb_init, mb_run, mb_exco, mb_wclk;
	wire  [2:0] mb_ds;
	wire  [4:0] mb_rs;
	wire [15:0] mb_cw, mb_dw;
	wire  [1:0] d_tra, d_attn, d_occ, d_sclk, d_ebl, d_exc, d_act;
	wire [15:0] d_cr0, d_cr1, d_dr0, d_dr1;

	vax_mba #(.CLK_HZ(CLK_HZ), .TR(4'd8)) mba0 (
		.clk      (clk),
		.rst      (rst),
		.sbi_cmd  (sb_cmd),
		.sbi_fn   (sb_fn),
		.sbi_adr  (sb_adr),
		.sbi_msk  (sb_msk),
		.sbi_wdat (sb_wdat),
		.nx_ack   (mba_ack),
		.nx_busy  (mba_busy),
		.nx_err   (mba_err),
		.nx_rdat  (mba_rdat),
		.sbi_unjam(sb_unjam),
		.sbi_fault(sb_fault),
		.sbi_pe   (sb_pe),
		.sbi_wsq  (sb_wsq),
		.sbi_mxt  (sb_mxt),
		.sbi_urd  (sb_urd),
		.sbi_mid  (sb_mid),
		.flt      (mba_flt),
		.dm_req   (mba_dm_req),
		.dm_fn    (mba_dm_fn),
		.dm_adr   (mba_dm_adr),
		.dm_msk   (mba_dm_msk),
		.dm_msk2  (mba_dm_msk2),
		.dm_wdat  (mba_dm_wdat),
		.dm_id    (mba_dm_id),
		.dm_done  (dm_done && dmo == 2'd2),
		.dm_nr    (dm_nr && dmo == 2'd2),
		.dm_busy  (dm_busy && dmo == 2'd2),
		.dm_rds   (dm_rds),
		.dm_rdat  (dm_rdat),
		.req      (mba_req),
		.mb_dem   (mb_dem),
		.mb_ctod  (mb_ctod),
		.mb_ds    (mb_ds),
		.mb_rs    (mb_rs),
		.mb_cw    (mb_cw),
		.mb_init  (mb_init),
		.mb_tra   (|d_tra),
		.mb_cr    (d_cr0 | d_cr1),
		.mb_attn  (|d_attn),
		.mb_run   (mb_run),
		.mb_exco  (mb_exco),
		.mb_wclk  (mb_wclk),
		.mb_dw    (mb_dw),
		.mb_occ   (|d_occ),
		.mb_sclk  (|d_sclk),
		.mb_dr    (d_dr0 | d_dr1),
		.mb_ebl   (|d_ebl),
		.mb_exc   (|d_exc)
	);

	// the drives see RUN, WCLK and EXC only while they hold the data bus
	vax_rp07 #(.CLK_HZ(CLK_HZ), .UNIT(3'd0), .SN(16'h1001), .TSCALE(TSCALE)) rp0 (
		.clk          (clk),
		.rst          (rst),
		.mb_dem       (mb_dem),
		.mb_ctod      (mb_ctod),
		.mb_ds        (mb_ds),
		.mb_rs        (mb_rs),
		.mb_cw        (mb_cw),
		.mb_init      (mb_init),
		.mb_tra       (d_tra[0]),
		.mb_cr        (d_cr0),
		.mb_attn      (d_attn[0]),
		.mb_run       (mb_run & d_occ[0]),
		.mb_exci      (mb_exco & d_occ[0]),
		.mb_wclk      (mb_wclk & d_occ[0]),
		.mb_dw        (mb_dw),
		.mb_occ       (d_occ[0]),
		.mb_sclk      (d_sclk[0]),
		.mb_dr        (d_dr0),
		.mb_ebl       (d_ebl[0]),
		.mb_exc       (d_exc[0]),
		.sd_lba       (sd_lba0),
		.sd_rd        (sd_rd[0]),
		.sd_wr        (sd_wr[0]),
		.sd_ack       (sd_ack[0]),
		.sd_buff_addr (sd_buff_addr),
		.sd_buff_dout (sd_buff_dout),
		.sd_buff_wr   (sd_buff_wr),
		.sd_buff_din  (sd_buff_din0),
		.img_mounted  (img_mounted[0]),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.active       (d_act[0])
	);

	vax_rp07 #(.CLK_HZ(CLK_HZ), .UNIT(3'd1), .SN(16'h1002), .TSCALE(TSCALE)) rp1 (
		.clk          (clk),
		.rst          (rst),
		.mb_dem       (mb_dem),
		.mb_ctod      (mb_ctod),
		.mb_ds        (mb_ds),
		.mb_rs        (mb_rs),
		.mb_cw        (mb_cw),
		.mb_init      (mb_init),
		.mb_tra       (d_tra[1]),
		.mb_cr        (d_cr1),
		.mb_attn      (d_attn[1]),
		.mb_run       (mb_run & d_occ[1]),
		.mb_exci      (mb_exco & d_occ[1]),
		.mb_wclk      (mb_wclk & d_occ[1]),
		.mb_dw        (mb_dw),
		.mb_occ       (d_occ[1]),
		.mb_sclk      (d_sclk[1]),
		.mb_dr        (d_dr1),
		.mb_ebl       (d_ebl[1]),
		.mb_exc       (d_exc[1]),
		.sd_lba       (sd_lba1),
		.sd_rd        (sd_rd[1]),
		.sd_wr        (sd_wr[1]),
		.sd_ack       (sd_ack[1]),
		.sd_buff_addr (sd_buff_addr),
		.sd_buff_dout (sd_buff_dout),
		.sd_buff_wr   (sd_buff_wr),
		.sd_buff_din  (sd_buff_din1),
		.img_mounted  (img_mounted[1]),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.active       (d_act[1])
	);

	// TR 9: the second RH780, the tapes' Massbus
	wire        mbb_ack, mbb_busy, mbb_err;
	wire [31:0] mbb_rdat;
	wire        tb_dem, tb_ctod, tb_init, tb_run, tb_exco, tb_wclk;
	wire  [2:0] tb_ds;
	wire  [4:0] tb_rs;
	wire [15:0] tb_cw, tb_dw, t_cr, t_dr;
	wire        t_tra, t_attn, t_occ, t_sclk, t_ebl, t_exc, t_act;

	vax_mba #(.CLK_HZ(CLK_HZ), .TR(4'd9)) mba1 (
		.clk      (clk),
		.rst      (rst),
		.sbi_cmd  (sb_cmd),
		.sbi_fn   (sb_fn),
		.sbi_adr  (sb_adr),
		.sbi_msk  (sb_msk),
		.sbi_wdat (sb_wdat),
		.nx_ack   (mbb_ack),
		.nx_busy  (mbb_busy),
		.nx_err   (mbb_err),
		.nx_rdat  (mbb_rdat),
		.sbi_unjam(sb_unjam),
		.sbi_fault(sb_fault),
		.sbi_pe   (sb_pe),
		.sbi_wsq  (sb_wsq),
		.sbi_mxt  (sb_mxt),
		.sbi_urd  (sb_urd),
		.sbi_mid  (sb_mid),
		.flt      (mbb_flt),
		.dm_req   (mbb_dm_req),
		.dm_fn    (mbb_dm_fn),
		.dm_adr   (mbb_dm_adr),
		.dm_msk   (mbb_dm_msk),
		.dm_msk2  (mbb_dm_msk2),
		.dm_wdat  (mbb_dm_wdat),
		.dm_id    (mbb_dm_id),
		.dm_done  (dm_done && dmo == 2'd3),
		.dm_nr    (dm_nr && dmo == 2'd3),
		.dm_busy  (dm_busy && dmo == 2'd3),
		.dm_rds   (dm_rds),
		.dm_rdat  (dm_rdat),
		.req      (mbb_req),
		.mb_dem   (tb_dem),
		.mb_ctod  (tb_ctod),
		.mb_ds    (tb_ds),
		.mb_rs    (tb_rs),
		.mb_cw    (tb_cw),
		.mb_init  (tb_init),
		.mb_tra   (t_tra),
		.mb_cr    (t_cr),
		.mb_attn  (t_attn),
		.mb_run   (tb_run),
		.mb_exco  (tb_exco),
		.mb_wclk  (tb_wclk),
		.mb_dw    (tb_dw),
		.mb_occ   (t_occ),
		.mb_sclk  (t_sclk),
		.mb_dr    (t_dr),
		.mb_ebl   (t_ebl),
		.mb_exc   (t_exc)
	);

	vax_tm78 #(.CLK_HZ(CLK_HZ), .UNIT(3'd0), .TSCALE(TSCALE)) tm0 (
		.clk          (clk),
		.rst          (rst),
		.mb_dem       (tb_dem),
		.mb_ctod      (tb_ctod),
		.mb_ds        (tb_ds),
		.mb_rs        (tb_rs),
		.mb_cw        (tb_cw),
		.mb_init      (tb_init),
		.mb_tra       (t_tra),
		.mb_cr        (t_cr),
		.mb_attn      (t_attn),
		.mb_run       (tb_run),
		.mb_exci      (tb_exco),
		.mb_wclk      (tb_wclk),
		.mb_dw        (tb_dw),
		.mb_occ       (t_occ),
		.mb_sclk      (t_sclk),
		.mb_dr        (t_dr),
		.mb_ebl       (t_ebl),
		.mb_exc       (t_exc),
		.sd_lba       (tp_lba),
		.sd_rd        (tp_rd),
		.sd_wr        (tp_wr),
		.sd_ack       (tp_ack),
		.sd_buff_addr (sd_buff_addr),
		.sd_buff_dout (sd_buff_dout),
		.sd_buff_wr   (sd_buff_wr),
		.sd_buff_din  (tp_buff_din),
		.img_mounted  (tp_mounted),
		.img_readonly (img_readonly),
		.img_size     (img_size),
		.active       (t_act)
	);

	assign disk_active = (|d_act) | t_act;

	assign nx_ack  = uba_ack | mba_ack | mbb_ack;
	assign nx_busy = uba_busy | mba_busy | mbb_busy;
	assign nx_err  = uba_err | mba_err | mbb_err;
	assign nx_rds  = uba_ack & uba_rds;
	assign nx_rdat = uba_ack ? uba_rdat : mba_ack ? mba_rdat : mbb_rdat;

	/* ---------------------------------------------- non-existent memory */
	reg nxm_q;
	initial nxm_q = 1'b0;
	always @(posedge clk)
		nxm_q <= is_nxm;

	// MSTAT2 <20:16> PAMM code, <14> ABus bad data, <03> non-existent
	// memory, <02> CP I/O buffer error; MEAR the longword's physical address
	always @(posedge clk)
		if (is_nxm && !nxm_q) begin
			io_mstat2 <= {11'd0, code_q, 12'd0, 4'b1000};
			io_mear   <= {2'b00, adr_r[29:2], 2'b00};
		end else if (sb_err) begin
			io_mstat2 <= {11'd0, 5'h18, 12'd0, 4'b0100};
			io_mear   <= {2'b00, adr_r[29:2], 2'b00};
		end else if (sb_bad) begin
			io_mstat2 <= {11'd0, 5'h18, 2'b01, 14'd0};
			io_mear   <= {2'b00, adr_r[29:2], 2'b00};
		end

	// a reference to non-existent memory fails a clock after it was seen
	// (MSTAT2 and MEAR are loaded meanwhile); the MMU keeps it until then
	assign io_err = live & (nxm_q | sb_err | sb_bad);

	assign rdat = (cpu_mack ? m_rdat : 32'd0) | (live ? sb_rdat : 32'd0);
	assign ack  = cpu_mack | (live & sb_ack & ~sb_bad);

endmodule

`default_nettype wire
