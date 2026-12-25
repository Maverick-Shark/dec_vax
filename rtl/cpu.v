/*
 * Copyright (c) 2021 Anders Magnusson (ragge@tethuvudet.se).
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
 * IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
 * OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
 * IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
 * INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
 * NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 * DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 * THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

`timescale 1ns / 1ps
`default_nettype none

`include "aluops.vh"
`include "opcodes.vh"
`include "ipr.vh"
`include "scb.vh"

/*
 * VAX CPU
 */
`define STATBITS	8

`define S_HALT		0
`define S_FETCH		1
`define S_WREG		2
`define S_FILLUP	3
`define	MCODE		4
`define S_READMEM	5
`define S_READMEM2	6
`define S_WRITEMEM	7
`define S_WRITEMEM2	8
`define S_GOV		9	/* a VAX 8600's speed: the instruction waits (gov_on) */
`define S_DECODE	10
`define WRITEIPR	11
`define IPRWAIT		12	/* an MTPR waits for the prefetch to end */
`define ASETUP		13
`define ARG_GETBWL	14
`define ARG_ADDTO	15
`define ARG_INDIR	16
`define ARG_READ	17
`define ARGEND		18
`define ENDINST		19
`define PREEXEC		20
`define EXEC		21
`define XFAULT		22	/* enter microcode for a fault, maybe restoring state */
`define DUWAIT		23	/* a decimal or floating point unit command runs */
/* PDP-11 compatibility mode (cmdecode.v; see "Compatibility mode" below) */
`define CM_DECODE	24	/* the instruction word is in cm_ir */
`define CM_NEXT		25	/* the next operand, or into the microcode */
`define CM_SPEC		26	/* an operand specifier: its register is read */
`define CM_MEM		27	/* a reference or register update made (cm_step) */
`define CM_OPND		28	/* the operand's address is known */
`define CM_SEND		29	/* the operand is done */
`define CM_REG		30	/* the register field: R */
`define CM_REG2		31	/* ... R OR 1 */

/* WREG return states */
`define	WREG_HALT	0
`define	WREG_WRITEMEM	1
`define	WREG_PREEXEC	2
`define	WREG_FETCH	5
`define	WREG_ARG_INDIR	9
`define	WREG_xENDINST	10
`define	WREG_CM		11	/* to CM_MEM */

/* READMEM return states */
`define	RMEM_ARG_INDIR	0
`define	RMEM_PREEXEC	1
`define	RMEM_ARG_READ	4
`define	RMEM_xARGEND	5
`define	RMEM_xENDINST	6
`define	RMEM_CM		7	/* to CM_MEM */

/* what a compatibility mode reference was for (cm_step) */
`define	CMS_IR		3'd0	/* the instruction word */
`define	CMS_EA		3'd1	/* (Rn)+, -(Rn): the register updated */
`define	CMS_PTR		3'd2	/* @(Rn)+, @-(Rn): the register updated */
`define	CMS_DEF		3'd3	/* the operand's address read */
`define	CMS_IDX		3'd4	/* X(Rn), @X(Rn): the index word */
`define	CMS_VAL		3'd5	/* the operand read */

/* an operand's access (cmdecode.v bacc) */
`define	CMA_READ	2'd0
`define	CMA_WRITE	2'd1
`define	CMA_MODIFY	2'd2
`define	CMA_ADDR	2'd3

/* microcode entries: the compatibility mode exception (SCB 30), and the
   table of the compatibility mode instructions (ucode.def, cm_table) */
`define	XE_CMODE	12'd11
`define	CM_TABLE	12'd16

/* WRITEMEM return states */
`define WMEM_MCODE	0
`define WMEM_PREEXEC	1
`define	WMEM_xENDINST	3

/* FILLUP return states */
`define	FUP_FETCH	0
`define	FUP_ARG		1
`define	FUP_RDCDATA	2
`define	FUP_ASETUP	3
`define	FUP_ARG_GETBWL	4

/*
 * Halt codes, shown by the console monitor. Where the VAX 8600 has a code
 * for the same event (DEC STD 032 table B-24) it is that code; 2, 3, 5 and
 * 0F are r-vax's own.
 */
`define	HALT_RESET	0	/* power-up, reset */
`define	HALT_CONSOLE	8'h11	/* halt requested from the console (Ctrl+P, OSD) */
`define	HALT_MCHECK	2	/* a bus cycle got no answer at all (hang) */
`define	HALT_STEP	3	/* single step done */
`define	HALT_ISNV	4	/* interrupt stack not valid */
`define	HALT_KERNEL	6	/* HALT instruction in kernel mode */
`define	HALT_BUG	8'h0f	/* the CPU reached a state it should not */
/* microcode halts (IPR_HALT): 7, 8 SCB vector<1:0> = 3, 2; A, B CHMx */

module cpu #(
	/* how long the console takes to reboot when CRBT is written, in
	   clocks (cons86.v): 2 s at 50 MHz */
	parameter [27:0] CRBT_CLKS = 28'd100000000
) (
	input clk,
	input rst,

	output [31:0] 	CPU_ADR_O,
	output [31:0] 	CPU_DAT_O,
	output 		CPU_STB_O,
	output 		CPU_WE_O,
	input [31:0]	CPU_DAT_I,
	input		CPU_ACK_I,

	output [1:0]	CPU_SIZE_O,

	output		CPU_PMEM_O,

	/* memory management (mmu.v) */
	output		CPU_WINT_O,	/* write or modify intent */
	output		CPU_PROBE_O,	/* PROBEx / TBCHK request */
	output [1:0]	CPU_MODE_O,	/* access mode for protection */
	output		CPU_CON_O,	/* console access while halted */
	input		CPU_MMF_I,	/* access ended in a translation fault */
	input [31:0]	MMU_VA_I,	/* fault virtual address */
	input [2:0]	MMU_PAR_I,	/* fault parameter */
	input		MMU_TNV_I,	/* fault is translation not valid */
	input		MMU_PROG_I,	/* bus cycle acknowledged (bus timer) */
	output		IPR_WE_O,	/* IPR write, for the MMU */
	output [6:0]	IPR_ADR_O,
	output [31:0]	IPR_DAT_O,

`ifdef DBGCNT
	input [7:0]	dcount,
`endif

	output		tto_tx,
	input		tto_hold,	/* no more console output for now */
	input		tti_rx,
	input		halt_req,	/* console halt request (Ctrl+P, OSD) */
	input		con_boot,	/* the console begins a bootstrap (cons86.v) */
	input		TODR_LD_I,	/* TODR <- TODR_I: the time of year at */
	input [31:0]	TODR_I,		/* power-up (rtl/mister/vax_toy.v) */
	input		SPEED_I,	/* 0 as fast as it goes, 1 a VAX 8600's
					   speed (gov_on); taken at reset */
	output		cpu_halted,
	output		cpu_reboot,	/* the logical console's CPU reboot
					   request (cons86.v), one clock */
	output		cpu_mcheck,

	/*
	 * The MBox's I/O side (vax_io.v, vax_sbi.v): a reference the MBox
	 * could not complete (non-existent memory, or a CP I/O buffer error
	 * from the SBIA) with its MSTAT2 and MEAR for the machine check
	 * frame, the highest interrupt level the SBIA requests (ABUS IPR
	 * RETURN, 0 none), and the PAMM code at PAMLOC (MFPR PAMACC).
	 */
	input		IO_ERR_I,
	input [31:0]	IO_MSTAT2_I,
	input [31:0]	IO_MEAR_I,
	input [4:0]	IO_IPL_I,
	input [4:0]	PAMM_I,

	/*
	 * The console block storage (rtl/mister/vax_stx.v): STXCS and STXDB
	 * as MFPR reads them (MTPR writes them through IPR_WE_O), and its
	 * interrupt request, IPL 14 and SCB F0, acknowledged by the microcode
	 * as it takes the interrupt (STX_IACK_O, one microcode step).
	 */
	input [31:0]	STX_CS_I,
	input [31:0]	STX_DB_I,
	input		STX_INT_I,
	output		STX_IACK_O,

	/*
	 * The VAX 8600's own console (rtl/mister/vax_csl.v). While CSL_ON is
	 * set it has what the console monitor (console.v) has otherwise: the
	 * port to the registers and the memory of a halted CPU, the start and
	 * the single step, and through cons86.v the terminal and the CPU's
	 * side of the console registers.
	 */
	input		CSL_ON,
	input [31:0]	CSL_ADR_I,
	input [31:0]	CSL_DAT_I,
	input		CSL_STB_I,
	input		CSL_WE_I,
	input [1:0]	CSL_SIZE_I,
	input [3:0]	CSL_SPC_I,	/* physical, virtual, register, IPR */
	output [31:0]	CSL_DAT_O,
	output		CSL_ACK_O,
	input		CSL_CONT_I,
	input		CSL_STEP_I,
	output [7:0]	CSL_CODE_O,	/* the halt code */
	input		CSL_HOLD_I,	/* TODR stands still */
	output [7:0]	CSL_CHR_O,	/* the terminal: a character typed */
	output		CSL_CHRDY_O,
	input		CSL_CHTAKE_I,
	input [7:0]	CSL_CHR_I,	/* one to show */
	input		CSL_CHWR_I,
	output		CSL_CHIDLE_O,
	output [7:0]	CSL_TXDB_O,	/* TXDB and TXCS<19:16> */
	output [3:0]	CSL_TXM_O,
	output		CSL_TXEV_O,	/* the mask or TXDB written */
	output		CSL_TXDEV_O,	/* TXDB */
	input [3:0]	CSL_TXID_I,	/* TXCS<11:8>, with <7> */
	input		CSL_TXSET_I,
	output [3:0]	CSL_DTR_O,	/* RXCS<19:16> */
	output		CSL_RXFULL_O,
	output		CSL_RXEV_O,	/* RXCS written or RXDB read */
	input [15:0]	CSL_RX_I,	/* RXDB: carriers, line, byte */
	input		CSL_RXSET_I,
	output		CSL_CRBT_O,	/* CRBT written */
	output [31:0]	CSL_TODR_O	/* TODR, the module's TOY clock */
);

	/*
	 * Console communications.
	 */
	wire [31:0]	CON_ADR_I;
	wire [31:0]	CON_DAT_I;
	wire		CON_WE_I;
	wire		CON_STB_I;
	wire [31:0]	CON_DAT_O;
	wire 		CON_ACK_O;
	wire		con_reg, con_ipr, con_pmem, con_vmem;
	wire		cont, step, halted;
	reg [7:0]	haltpos;

	reg [31:0]	con_dat_o_reg;
	reg 		con_ack_o_reg;
	wire		con_passthru;
	assign con_passthru = CON_STB_I & (con_vmem | con_pmem);
	assign CON_DAT_O = con_passthru ? CPU_DAT_I : con_dat_o_reg;
	assign CON_ACK_O = con_passthru ? CPU_ACK_I : con_ack_o_reg;

	/*
	 * Reserved operand fault. (The reserved instruction and reserved
	 * addressing mode faults r-vax declared next to it were never driven:
	 * the microcode takes those, entries 7 and 8.)
	 */
	reg	resopflt;

	/* the monitor, or the 8600's console (vax_csl.v) */
	wire [31:0]	mon_adr, mon_dat;
	wire		mon_we, mon_stb, mon_reg, mon_ipr, mon_pmem, mon_vmem;
	wire		mon_cont, mon_step;
	assign CON_ADR_I = CSL_ON ? CSL_ADR_I : mon_adr;
	assign CON_DAT_I = CSL_ON ? CSL_DAT_I : mon_dat;
	assign CON_WE_I  = CSL_ON ? CSL_WE_I  : mon_we;
	assign CON_STB_I = CSL_ON ? CSL_STB_I : mon_stb;
	assign { con_pmem, con_vmem, con_reg, con_ipr } =
	    CSL_ON ? CSL_SPC_I : { mon_pmem, mon_vmem, mon_reg, mon_ipr };
	assign cont = CSL_ON ? CSL_CONT_I : mon_cont;
	assign step = CSL_ON ? CSL_STEP_I : mon_step;
	assign CSL_DAT_O = CON_DAT_O;
	assign CSL_ACK_O = CON_ACK_O;
	assign CSL_CODE_O = haltpos;

	console console(
		.clk(clk),
		.rst(rst | CSL_ON),

		.halted(halted),	// Handle commands
		.cont(mon_cont),
		.step(mon_step),

		.haltpos(haltpos),
		.resopflt(resopflt),

		.ADR_O(mon_adr),
		.WE_O(mon_we),
		.DAT_O(mon_dat),
		.STB_O(mon_stb),
		.DAT_I(CON_DAT_O),
		.ACK_I(CON_ACK_O),

		.con_reg(mon_reg),
		.con_ipr(mon_ipr),
		.con_pmem(mon_pmem),
		.con_vmem(mon_vmem)
	);

	/*
	 * Instruction prefetch. The 8600's I-box keeps the instruction stream
	 * ahead of the instructions; here, while the state machine does not
	 * use the bus, the longword after the instruction buffer's (itag + 1)
	 * is read into pf_word, and S_FILLUP takes it from there in one clock
	 * when the stream gets to it. A prefetch the MMU refuses or the MBox
	 * cannot complete is dropped (pf_fail: not again until the stream
	 * moves on); the stream's own fetch takes the fault or the machine
	 * check if it ever needs that longword. The prefetched longword is
	 * dropped when the PC is written (branches, REI, exceptions,
	 * interrupts), when the CPU writes into it, at an MTPR (which waits,
	 * IPRWAIT, until no prefetch is in flight: the MMU's registers and
	 * translation buffer change only between references) and at a halt.
	 * None starts while an exception or interrupt is being initiated: the
	 * frame's parameters are read from the MMU's fault registers, where a
	 * prefetch that faulted meanwhile would leave its own address.
	 */
	reg [31:2]	pf_tag;		/* the longword (virtual address) */
	reg [31:0]	pf_word;
	reg		pf_valid;	/* pf_word holds it */
	reg		pf_stb;		/* its read is on the bus */
	reg [1:0]	pf_mode;	/* the access mode it is read in */
	reg		pf_err;		/* the MBox could not complete it */
	reg		pf_drop;	/* in flight, but no longer wanted */
	reg		pf_fail;	/* refused: not again for this stream */
	/* pf_tag is itag + 1 whenever pf_valid is set, or a prefetch is on
	   the bus and wanted (pf_stb, not pf_drop): what is prefetched is
	   dropped when the buffer goes anywhere else. (Not compared: the
	   comparison was in the way of nearly everything the CPU decodes;
	   the bench checks it in every clock, sim/cpu_tb/tb_cpu.cpp.) */
	reg [1:0]	pf_hold;	/* clocks before the next may start */
	/* within the clock only (blocking, on purpose) */
	reg		pf_flush;	/* drop what is prefetched */
	reg		pf_take;	/* S_FILLUP takes pf_word */
	reg		pf_newtag;	/* the instruction buffer moved on */
	reg		pf_ipr;		/* an IPR is written */
	reg		pf_start;
	initial begin
		pf_valid = 1'b0; pf_stb = 1'b0; pf_err = 1'b0; pf_drop = 1'b0;
		pf_fail = 1'b0; pf_hold = 2'd0; pf_tag = 30'd0; pf_word = 32'd0;
		pf_mode = 2'd0;
	end
	/*
	 * A branch's target, fetched while the branch runs. The 8600's I-box
	 * computes a branch's target as it decodes the displacement and
	 * starts on the target's instruction stream before the E-box has
	 * decided the branch. Here ARG_GETBWL computes it (g_addr) for the
	 * displacement of a branch (an emulated PC-relative address operand:
	 * the Bxx, BRB, BRW, BSBB, BSBW, SOB, AOB, ACB, BLB and BB
	 * instructions) and for the address of a JMP or a JSB, and the
	 * target's longword is read into bt_word while the bus is free, as the
	 * prefetch reads the next one; S_FETCH takes it as the instruction
	 * buffer if the branch went there (in place of an S_FILLUP from the
	 * cache). Like the prefetch it is dropped when it fails (the stream's
	 * own fetch then takes the fault or the machine check), when the PC is
	 * written by microcode, at an MTPR, a fault or a halt, when the CPU
	 * writes into it, and when the next instruction starts without it
	 * (the branch was not taken).
	 */
	reg [31:2]	bt_tag;		/* the target's longword (virtual address) */
	reg [31:0]	bt_word;
	reg		bt_want;	/* known, not read yet */
	reg		bt_stb;		/* its read is on the bus */
	reg		bt_valid;	/* bt_word holds it */
	reg [1:0]	bt_mode;	/* the access mode it is read in */
	reg		bt_err;		/* the MBox could not complete it */
	reg		bt_drop;	/* in flight, but no longer wanted */
	/* within the clock only (blocking, on purpose) */
	reg		bt_set;		/* a target is known (ARG_GETBWL) */
	reg [31:2]	bt_newtag;
	reg		bt_take;	/* S_FETCH or S_FILLUP takes bt_word */
	reg		bt_wflush;	/* the CPU writes into it */
	reg		bt_flush;
	reg		bt_start;
	reg		pf_bt;		/* the prefetch starts after a taken target */
	initial begin
		bt_tag = 30'd0; bt_word = 32'd0; bt_want = 1'b0; bt_stb = 1'b0;
		bt_valid = 1'b0; bt_mode = 2'd0; bt_err = 1'b0; bt_drop = 1'b0;
	end
	/* a prefetch of either kind is on the bus */
	wire		pfb_stb = pf_stb | bt_stb;
	/* where the next prefetch may be */
	wire [31:2]	pf_tag1 = pf_tag + 30'd1;
	wire [31:2]	bt_tag1 = bt_tag + 30'd1;
	wire [31:2]	itag1 = itag + 30'd1;

	/*
	 * CPU to memory/IPR communications.
	 */
	reg [31:0]	cpu_addr, cpu_wdata;
	reg		cpu_write, cpu_stb;
	reg		cpu_pmem;
	reg		mcheck;
	reg		cpu_wint, cpu_probe, cpu_xpush;
	reg [1:0]	cpu_size;
	wire		cpu_acki;
	/*
	 * References the microcode does not wait for (nw in ucode.def). A
	 * step that stores what it works out (push wmem nw) or loads a
	 * register (pop rmem nw wfp) hands the reference over, and the next
	 * steps run while it is made: xm_st 1, its address is on the bus (as
	 * in S_READMEM, S_WRITEMEM: the MMU reads its translation buffer),
	 * 2 its strobe is up. It has the state machine's own cpu_* registers,
	 * so a step that needs one of them, or the bus, waits in EXEC until
	 * the reference is over (x_stall), and so does the instruction's last
	 * step: ENDINST always finds the references made. CALLS, RET, PUSHR
	 * and the string instructions spend most of their time on references
	 * one after the other; the 8600's E-box likewise goes on with its
	 * microcode while the M-box writes.
	 *
	 * A fault or a machine check on one of these is taken whatever the
	 * state machine is doing (see the end of the always block): the
	 * instruction is put back and starts again, as for any fault; in one
	 * that saves its progress with PSL<FPD> the save routine finds out
	 * from the reference's address (cpa) how far it had come.
	 */
	reg [1:0]	xm_st;
	reg		xm_we;		/* a write */
	reg		xm_rg;		/* a read that loads a register, xm_rd; */
	reg [3:0]	xm_rd;		/* else it goes to rmem_dat */
	reg [1:0]	xm_mode;	/* the access mode it was made in */
	initial xm_st = 2'd0;
	/* a register written beside the next step (wr0 ... wrm, or a load):
	   greg_wbdata goes into greg_wregnum in this clock */
	reg		rp_we;
	initial rp_we = 1'b0;
	/*
	 * The bus: the state machine's references (cpu_*), the instruction
	 * prefetch's (pf_*, below; a longword read in the current mode), or
	 * the console's while the CPU is halted - but a prefetch that was in
	 * flight when the CPU halted ends first. pf_err ends a prefetch the
	 * MBox could not complete in the aligner and the MMU as a machine
	 * check does, without the machine check.
	 */
	wire		con_bus;
	assign cpu_mcheck  = mcheck | pf_err | bt_err;
	assign cpu_halted  = halted;
	assign cpu_acki = CPU_ACK_I | mcheck;
	assign con_bus = halted & ~pfb_stb;
	assign CPU_STB_O = con_bus & ~(con_reg | con_ipr) ? CON_STB_I :
	    (cpu_stb | pfb_stb);
	/* (an instruction stream fill shows its address a clock before its
	   strobe, as the other references do: the MMU reads its translation
	   buffer with the address on the bus) */
	assign CPU_ADR_O = con_bus ? CON_ADR_I : pf_stb ? { pf_tag, 2'b00 } :
	    bt_stb ? { bt_tag, 2'b00 } :
	    (state == `S_FILLUP && !cpu_stb) ? { curpc[31:2], 2'b00 } :
	    cpu_addr;
	assign CPU_DAT_O = con_bus ? CON_DAT_I : cpu_wdata;
	assign CPU_WE_O  = con_bus ? CON_WE_I  : cpu_write & ~pfb_stb;

	assign CPU_PMEM_O = con_bus ? con_pmem : cpu_pmem & ~pfb_stb;
	assign CPU_WINT_O = con_bus ? CON_WE_I :
	    (cpu_write | cpu_wint) & ~pfb_stb;
	assign CPU_PROBE_O = con_bus | pfb_stb ? 1'b0 : cpu_probe;
	/* a probe carries its access mode in the low bits of the write data */
	assign CPU_MODE_O = con_bus ? 2'd0 : pf_stb ? pf_mode :
	    bt_stb ? bt_mode : cpu_probe ? cpu_wdata[1:0] :
	    xm_st[1] ? xm_mode : cur_mod;
	assign CPU_CON_O = con_bus;
	assign CPU_SIZE_O = con_bus ? (CSL_ON ? CSL_SIZE_I : `O_LONG) :
	    pfb_stb ? `O_LONG : cpu_size;

	/*
	 * IPR regs in LUT RAM.
	 */
	(* ram_style = "DISTRIBUTED" *) (* ramstyle = "logic" *)
	reg [31:0]	ipr_reg[63:0];

	wire [6:0]	ipr_regaddr;
	wire [31:0]	ipr_regwdata;
	reg [6:0]	ipr_addr;
	reg [31:0]	ipr_wdata;
	reg		ipr_write;
	reg [`STATBITS-1:0]	state;

	always @(posedge clk)
		if ((ipr_write || state == `WRITEIPR) & ~ipr_regaddr[6])
			ipr_reg[ipr_regaddr[5:0]] <= ipr_regwdata;

	/*
	 * VAX 8600 registers above 3F that hold a value: CSWP (cache sweep)
	 * <3:0>, MDCTL (M-box data control) <14:13,11:8,3:0>, MERG (M-box
	 * error generation) <12:9,5:0> - its <8>, memory management enabled,
	 * is MAPEN - and EHSR (error handling status), an E-box scratch pad
	 * longword (Fault Isolation Manual EK-8600S-MM-004 appendix K). The
	 * error handling microcode updates EHSR when it takes a machine check
	 * (mc_tog): <23:16> micro-trap vector 8, <6> EHM entered clear, <5>
	 * VMS entered set; VMS clears <5> before its REI. ACCS reads as zero:
	 * no floating point accelerator.
	 *
	 * And, after the VAX Hardware Handbook, Volume 1 (1986), chapter 10
	 * (figures 10-61, 10-62, 10-64, 10-75): MDECC (M-box data ECC) keeps
	 * its check bit inversion bits <7:1> and reads <18:17> as ones, the
	 * error flags and the syndrome as zeros (this memory has no ECC to
	 * report on); MENA (M-box error enable) keeps the enables it defines,
	 * <23:19,11:8,7:3,0>, all set at power-up and initialization as the
	 * console leaves them after a bootstrap ("normally initialized by the
	 * console subsystem during the bootstrap sequence"); MCCTL (M-box MCC
	 * control) keeps <13:8> and <1:0>; ESPA (E-box scratch pad address,
	 * write-only) selects what ESPD reads: the machine check frame that
	 * the error handling microcode builds in scratch pad 17-2D (EK-8600S-
	 * MM-004 appendix K gives each field's location; see mc_frame).
	 */
	reg [3:0]	cswp;
	reg [14:0]	mdctl;
	reg [9:0]	merg;
	reg [31:0]	ehsr;
	reg [7:1]	mdecc;
	reg [23:0]	mena;
	reg [13:0]	mcctl;
	reg [7:0]	espa;
	reg		mc_tog, mc_tog_q;
	initial cswp = 4'd0;
	initial mdctl = 15'd0;
	initial merg = 10'd0;
	initial ehsr = 32'd0;
	initial mdecc = 7'd0;
	initial mena = 24'hF80FF9;
	initial mcctl = 14'd0;
	initial espa = 8'd0;
	initial mc_tog = 1'b0;
	initial mc_tog_q = 1'b0;
	always @(posedge clk) begin
		mc_tog_q <= mc_tog;
		if (rst) begin
			merg <= 10'd0;
			ehsr <= 32'd0;
			mena <= 24'hF80FF9;
		end else if (mc_tog != mc_tog_q)
			ehsr <= (ehsr & ~32'h00FF0040) | 32'h00080020;
		else if (ipr_write || state == `WRITEIPR)
			case (ipr_regaddr)
			`IPR_CSWP:	cswp <= ipr_regwdata[3:0];
			`IPR_MDECC:	mdecc <= ipr_regwdata[7:1];
			`IPR_MENA:	mena <= ipr_regwdata[23:0] & 24'hF80FF9;
			`IPR_MDCTL:	mdctl <= ipr_regwdata[14:0] & 15'h6F0F;
			`IPR_MCCTL:	mcctl <= ipr_regwdata[13:0] & 14'h3F03;
			`IPR_MERG:	merg <= { ipr_regwdata[12:9], ipr_regwdata[5:0] };
			`IPR_EHSR:	ehsr <= ipr_regwdata;
			`IPR_ESPA:	espa <= ipr_regwdata[7:0];
			default:	;
			endcase
	end
	/* MDECC as it reads, in the register and in the machine check frame */
	wire [31:0]	mdecc_rd = { 13'b0, 2'b11, 9'b0, mdecc, 1'b0 };
	wire [31:0]	esp_dat;	/* ESPD, see mc_frame */

	/*
	 * The registers that change what a reference does, in the MMU (P0BR
	 * to SLR, MAPEN, TBIA, TBIS) or in the MBox (PAMACC, PAMLOC): an MTPR
	 * to one of them waits for a prefetch under way (IPRWAIT) and drops
	 * what was prefetched. The others (IPL above all, and the units'
	 * internal registers) touch no reference.
	 */
	wire		mm_ipr = ipr_addr[6:3] == 4'b0001 ||
			    ipr_addr[6:2] == 5'b01110 ||
			    ipr_addr[6:1] == 6'b100000;

	/*
	 * The registers that processor initialization sets (SRM, System
	 * Bootstrapping and Console): ASTLVL 4, SISR 0, MAPEN 0, PME 0. They
	 * are read from here and not from the IPR RAM, which rst cannot clear.
	 * They hold what MTPR checks and keeps: ASTLVL <2:0> (0-4), MAPEN and
	 * PME <0>, SISR <15:1> (swint, also the software interrupt requests).
	 */
	reg [2:0]	ipr_astlvl;
	reg		ipr_mapen, ipr_pme;
	reg [15:0]	swint;
	initial ipr_astlvl = 3'd4;
	initial ipr_mapen = 1'b0;
	initial ipr_pme = 1'b0;
	initial swint = 16'd0;
	always @(posedge clk)
		if (rst) begin
			ipr_astlvl <= 3'd4;
			ipr_mapen <= 1'b0;
			ipr_pme <= 1'b0;
		end else if (ipr_write || state == `WRITEIPR)
			case (ipr_regaddr)
			`IPR_ASTLVL:	ipr_astlvl <= ipr_regwdata[2:0];
			`IPR_MAPEN:	ipr_mapen <= ipr_regwdata[0];
			`IPR_PME:	ipr_pme <= ipr_regwdata[0];
			default:	;
			endcase

	reg [31:0]	ipr_val;
	wire [31:0]	du_rd;
	reg [9:0]	pamloc;
	initial pamloc = 10'd0;
	wire [31:0]	icr, ipr_val_tmp, todr;
	wire		iccs_err, iccs_int, iccs_ie, iccs_run;
	wire [31:0]	con_txcs, con_rxcs, con_rxdb;	/* cons86.v */

	assign ipr_val_tmp = ipr_reg[ipr_regaddr[5:0]];

	assign IPR_WE_O = ipr_write || state == `WRITEIPR;
	assign IPR_ADR_O = ipr_regaddr;
	assign IPR_DAT_O = ipr_regwdata;

	always @*
		case (ipr_regaddr)
		`IPR_ICR: ipr_val = icr;
		`IPR_ICCS: ipr_val =
		    { iccs_err, 23'b0, iccs_int, iccs_ie, 5'b0, iccs_run };
		`IPR_TODR: ipr_val = todr;
		`IPR_IPL: ipr_val = { 27'b0, psl_ipl };
		`IPR_TXCS: ipr_val = con_txcs;
		`IPR_RXCS: ipr_val = con_rxcs;
		`IPR_RXDB: ipr_val = con_rxdb;
		`IPR_PAMACC: ipr_val = { 2'b0, pamloc, 15'b0, PAMM_I };
		`IPR_PAMLOC: ipr_val = { 2'b0, pamloc, 20'b0 };
		`IPR_CSWP: ipr_val = { 28'b0, cswp };
		`IPR_MDECC: ipr_val = mdecc_rd;
		`IPR_MENA: ipr_val = { 8'b0, mena };
		`IPR_MDCTL: ipr_val = { 17'b0, mdctl };
		`IPR_MCCTL: ipr_val = { 18'b0, mcctl };
		`IPR_EHSR: ipr_val = ehsr;
		`IPR_ESPD: ipr_val = esp_dat;
		`IPR_STXCS: ipr_val = STX_CS_I;
		`IPR_STXDB: ipr_val = STX_DB_I;
		`IPR_MERG: ipr_val = { 19'b0, merg[9:6], ipr_mapen, 2'b0, merg[5:0] };
		`IPR_ACCS: ipr_val = 32'b0;
		`IPR_ASTLVL: ipr_val = { 29'b0, ipr_astlvl };
		`IPR_SISR: ipr_val = { 16'b0, swint };
		`IPR_MAPEN: ipr_val = { 31'b0, ipr_mapen };
		`IPR_PME: ipr_val = { 31'b0, ipr_pme };
		`IPR_MMVA: ipr_val = MMU_VA_I;
		`IPR_MCFRAME: ipr_val = mc_frame;
		`IPR_MMPAR: ipr_val = { MMU_TNV_I, 28'b0, MMU_PAR_I };
		`IPR_ARITH: ipr_val = { 28'b0, afault_code != 4'd0 ? afault_code :
		    arith_code != 4'd0 ? arith_code : 4'd1 };
		`IPR_CMCODE: ipr_val = { 29'b0, cm_code };
		default: ipr_val = ipr_regaddr[6:4] == 3'b110 ? du_rd :
		    ipr_regaddr[6:4] == 3'b101 ? fpu_rd : ipr_val_tmp;
		endcase

	/*
	 * The decimal unit (decimal string instructions), reached by the
	 * microcode as internal registers 60-6F. A command keeps the CPU in
	 * DUWAIT until it is done.
	 */
	wire		du_busy;
	decunit decunit(
		.clk(clk),
		.rst(rst),
		.wr(state == `WRITEIPR && ipr_addr[6:4] == 3'b110),
		.wa(ipr_addr[3:0]),
		.wd(ipr_wdata),
		.ra(ipr_regaddr[3:0]),
		.rd(du_rd),
		.busy(du_busy)
	);

	/*
	 * The floating point unit, internal registers 50-5F. The operand
	 * decoder loads the floating operands of an instruction into its
	 * slots (ARGEND); a command keeps the CPU in DUWAIT until it is done.
	 */
	wire		fpu_busy;
	wire [31:0]	fpu_rd;
	fpunit fpunit(
		.clk(clk),
		.rst(rst),
		.fu(psw[`PSL_FU]),
		.ld(state == `ARGEND && a_fpu && arg_aR),
		.ld_slot(a_rargno[1:0]),
		.ld_fmt(a_fmt[1:0]),
		.ld_lit(arg_lit),
		.ld_data({ OP3, OP2, OPu, OP }),
		.wr(state == `WRITEIPR && ipr_addr[6:4] == 3'b101),
		.wa(ipr_addr[3:0]),
		.wd(ipr_wdata),
		.ra(ipr_regaddr[3:0]),
		.rd(fpu_rd),
		.busy(fpu_busy)
	);

	/*
	 * PAMM (8600)
	 */
	wire wrpamloc;
	assign wrpamloc = (ipr_write || state == `WRITEIPR) &&
	    (ipr_regaddr == `IPR_PAMLOC);
	/*
	 * The physical address memory map itself (one 5-bit code per
	 * megabyte) is in the MBox, vax_io.v, which watches the IPR writes:
	 * MTPR PAMACC writes its code <4:0> into the entry its own <29:20>
	 * names, MFPR PAMACC reads the entry PAMLOC<29:20> selects (PAMM_I).
	 */
	always @(posedge clk)
		if (rst)
			pamloc <= 10'd0;
		else if (wrpamloc)
			pamloc[9:0] <= ipr_regwdata[29:20];

	/*
	 * arg1/2 are arg value read. (if R|A)
	 * arg1p is pointer to the destination (if memory and W) 
	 * argd1 is destination for value.
	 */
/* verilator lint_off UNDRIVEN */
/* verilator lint_off UNUSED */
	reg [31:0]	argp[1:0], arg[3:0], argd[1:0];
	reg		argp_isreg[1:0];
	reg [3:0]	argp_regnum[1:0];
	reg [1:0]	argp_size[1:0];
	/* the destination is the E-box's: an implied operand (a_emul) or
	   one the microcode computed, not a specifier (see ebox_va) */
	reg		argp_ebox[1:0];
/* verilator lint_on UNDRIVEN */
/* verilator lint_on UNUSED */

	assign ipr_regaddr = halted ? CON_ADR_I[6:0] : ipr_addr;
	assign ipr_regwdata = halted ? CON_DAT_I : ipr_wdata;

	reg [3:0]	wregstate;
	reg [2:0]	rmemstate, wmemstate, fupstate;
	reg [31:0]	rmem_dat;
	// synthesis attribute INIT of state is "0"

/* verilator lint_off UNDRIVEN */
	reg		psl_is, psl_fpd;
	reg		psl_tp;		/* PSL<TP>, trace pending */
initial psl_tp = 1'b0;
	reg		psl_cm;		/* PSL<CM>, PDP-11 compatibility mode */
initial psl_cm = 1'b0;
	reg [1:0]	cur_mod, prv_mod;
	reg [4:0]	psl_ipl;
	reg [7:0]	psw;
initial psl_is = 1'b1;
initial psl_fpd = 1'b0;
initial psl_ipl = 5'h1f;
	wire [31:0]	psl;
	assign psl =
	    { psl_cm, psl_tp, 2'd0, psl_fpd, psl_is, cur_mod, prv_mod, 1'b0, psl_ipl,
	      8'b0, psw };

/* verilator lint_on UNDRIVEN */

	/* instruction word "cache" */
	reg [31:2]	itag;
	reg [31:0]	inslword;
	reg		ivalid;
	reg [7:0]	cur_byte, cur_inst;
	/*
	 * ext_op: the instruction has a two-byte opcode, FD and cur_inst
	 * (SRM chapter 2, opcode formats). Set when the FD byte is taken
	 * in S_FETCH, cleared when the instruction ends.
	 */
	reg		ext_op;
	initial ext_op = 1'b0;

	/*
	 * PDP-11 compatibility mode (VAX Architecture Reference Manual,
	 * chapter 9), entered by REI with PSL<CM> set and left by an exception
	 * or an interrupt. With PSL<CM> set S_FETCH starts a compatibility
	 * mode instruction (cm_inst): its word is read at PC as data - the
	 * instruction buffer is not used, so that a program may write the
	 * instructions it is about to execute -, decoded by cmdecode.v, and
	 * the operand specifiers it has are evaluated here (CM_* states) as
	 * the eight PDP-11 addressing modes do; then the microcode routine of
	 * the instruction runs (cm_table in ucode.def). While cm_inst is set
	 * the machine is a 16-bit one: the microcode reads the registers'
	 * low words (crv), registers are written as words (the upper half
	 * cleared, which the ARM allows), and addresses (cpuaddr, and those
	 * evaluated here) are 16 bits, zero extended - compatibility mode
	 * references the first 64 KB of P0 space, in user mode. A word
	 * reference to an odd address is the odd address abort. The faults
	 * - reserved instruction, BPT, IOT, EMT, TRAP, illegal instruction -
	 * and the odd address abort enter the microcode at XE_CMODE with the
	 * registers, PC and PSL as at the start of the instruction, the type
	 * code in IPR_CMCODE; memory management faults and machine checks do
	 * the same as in VAX mode. R7 and R8-R14 are not touched; the PC is
	 * R15<15:0>.
	 */
	reg		cm_inst;	/* a compatibility mode instruction runs */
	reg [15:0]	cm_ir;		/* its instruction word */
	reg [2:0]	cm_code;	/* the exception type code (IPR_CMCODE) */
	reg [2:0]	cm_step;	/* what the reference made was for (CMS_*) */
	reg [2:0]	cm_ph;		/* the next operand phase (CM_NEXT) */
	reg		cm_slot;	/* the specifier is operand B (else A) */
	reg [5:0]	cm_spec;	/* the specifier: mode <5:3>, register <2:0> */
	reg [1:0]	cm_acc;		/* its access (CMA_*) */
	reg		cm_sb;		/* its size: a byte (else a word) */
	reg [15:0]	cm_ea;		/* its address */
	reg [31:0]	cm_val;		/* its value, sign extended */
	reg		cm_isreg;	/* it is a register (mode 0) */
	initial cm_inst = 1'b0;
	initial cm_code = 3'd0;

	wire [5:0]	cmd_cls;
	wire		cmd_flt, cmd_bsz, cmd_rts, cmd_movb, cmd_ccnz;
	wire [2:0]	cmd_fcode;
	wire [1:0]	cmd_a, cmd_b, cmd_bacc, cmd_r, cmd_ccv, cmd_ccc;
	wire [31:0]	cmd_brdisp;

	cmdecode cmdecode(
		.ir(cm_ir),
		.n(psw[`PSL_N]),
		.z(psw[`PSL_Z]),
		.v(psw[`PSL_V]),
		.c(psw[`PSL_C]),
		.cls(cmd_cls),
		.flt(cmd_flt),
		.fcode(cmd_fcode),
		.bsz(cmd_bsz),
		.a(cmd_a),
		.b(cmd_b),
		.bacc(cmd_bacc),
		.r(cmd_r),
		.rts(cmd_rts),
		.movb(cmd_movb),
		.ccnz(cmd_ccnz),
		.ccv(cmd_ccv),
		.ccc(cmd_ccc),
		.brdisp(cmd_brdisp)
	);

	/* PDP-11 register n: VAX R0-R6, R15 for R7 (PC) */
	function [3:0] cm_map;
		input [2:0]	n;
		cm_map = (n == 3'd7) ? 4'hF : { 1'b0, n };
	endfunction
	/* the register field (microcode right operands cmr, cmr1) */
	wire [2:0]	cm_rf = cmd_rts ? cm_ir[2:0] : cm_ir[8:6];
	wire [3:0]	cm_r = cm_map(cm_rf);
	wire [3:0]	cm_r1 = cm_map(cm_rf | 3'd1);
	/* operand A's and B's specifiers */
	wire [5:0]	cm_aspec = cmd_a == 2'd1 ? cm_ir[11:6] :
			    cmd_a == 2'd2 ? cm_ir[5:0] : 6'o26;	/* (SP)+ */
	wire [5:0]	cm_bspec = cmd_b == 2'd1 ? cm_ir[5:0] : 6'o46;	/* -(SP) */
	/* the specifier's register */
	wire [3:0]	cm_srn = cm_map(cm_spec[2:0]);
	/* (Rn)+, -(Rn): the operand's size, but 2 for SP and PC */
	wire [15:0]	cm_inc = (cm_sb && cm_spec[2:1] != 2'b11) ? 16'd1 : 16'd2;
	/* a compatibility mode reference reads the I-stream (for the
	   machine check frame) */
	wire		cm_ifetch = cm_inst &&
			    (cm_step == `CMS_IR || cm_step == `CMS_IDX);

	reg		writeback, writeback2;
	/* ENDINST starts the next instruction itself (see e_merge) */
	wire		e_merge;
	wire [31:0]	e_oldpsl;
	reg		fpd_active;	/* microcode can save its state if a fault hits */
	reg [11:0]	fpd_vec;	/* ... with the routine at this address */
	reg		rafault;	/* ... a reserved addressing mode fault */
initial rafault = 1'b0;
	reg		rifault;	/* the reserved operand fault is a reserved
					   instruction fault (privileged instruction) */
initial rifault = 1'b0;
	/*
	 * Arithmetic traps (SCB 34), taken after the instruction has stored
	 * its results: integer overflow when PSL<IV> is set and an instruction
	 * that can overflow ends with V set (instruction flag "intov"), or a
	 * trap the microcode requests through internal register IPR_ARITH
	 * (divide by zero, subscript range). arith_code holds the latter; the
	 * trap microcode reads the type code from IPR_ARITH (1, integer
	 * overflow, when arith_code is 0) and clears it. A fault or a machine
	 * check on the way (the instruction is then not complete) clears it.
	 */
	reg [3:0]	arith_code;
initial arith_code = 4'd0;
	/*
	 * A floating fault (overflow, divide by zero, underflow; SCB 34, the
	 * PC of the instruction, the registers as they were). The microcode
	 * writes the type code to IPR_AFLT and ends in a reserved operand
	 * fault; ENDINST then puts the instruction back (XFAULT) and enters
	 * the arithmetic exception microcode (entry 9), which reads the code
	 * from IPR_ARITH and clears it by writing there.
	 */
	reg [3:0]	afault_code;
initial afault_code = 4'd0;
	always @(posedge clk)
		if (rst || (state == `S_HALT && cont))
			afault_code <= 4'd0;
		else if ((ipr_write || state == `WRITEIPR) &&
		    ipr_regaddr == `IPR_AFLT)
			afault_code <= ipr_regwdata[3:0];
		else if ((ipr_write || state == `WRITEIPR) &&
		    ipr_regaddr == `IPR_ARITH)
			afault_code <= 4'd0;
	always @(posedge clk)
		if ((ipr_write || state == `WRITEIPR) && ipr_regaddr == `IPR_RIFLT)
			rifault <= 1'b1;
		else if (state == `XFAULT || state == `S_FETCH || e_merge)
			rifault <= 1'b0;
	always @(posedge clk)
		if ((ipr_write || state == `WRITEIPR) && ipr_regaddr == `IPR_RAFLT)
			rafault <= 1'b1;
		else if (state == `XFAULT || state == `S_FETCH || e_merge)
			rafault <= 1'b0;
	always @(posedge clk)
		if (rst || state == `XFAULT ||
		    (state == `ENDINST && (resopflt || mcheck)))
			arith_code <= 4'd0;
		else if ((ipr_write || state == `WRITEIPR) &&
		    ipr_regaddr == `IPR_ARITH)
			arith_code <= ipr_regwdata[3:0];
initial fpd_active = 1'b0;
	/*
	 * Operand read: arg_wd is the longword of the operand being read
	 * (0-3: an octaword or H_floating operand has four), arg_rd that its
	 * memory read has been made and rmem_dat holds it. OP, OPu, OP2,
	 * OP3 receive the longwords.
	 */
	reg [1:0]	arg_wd;
	reg		arg_rd;
	initial arg_wd = 2'd0;
	initial arg_rd = 1'b0;
	/*
	 * arg_rm: the operand's longword is in rmem_dat, for ARGEND to take
	 * from there - a read operand of up to a longword, not indexed, not
	 * the FPU's, whose read ended straight into ARGEND (S_READMEM2) with
	 * no second ARG_READ to move it into OP.
	 */
	reg		arg_rm;
	initial arg_rm = 1'b0;
	/* within the clock only (blocking): the state machine uses the bus
	   in the next clock, so no prefetch starts now (it would be waited
	   for) */
	reg		bus_next;
	reg [31:0]	OA, IA, OP, OPu, OAu, OP2, OP3;
	reg [31:0]	getbwl_OA, addto_OA, indir_OA;
	reg		OA_isreg;
	reg [3:0]	OA_regnum;
	wire [31:0]	arg_read_add;

	reg [31:0] curpc, oldpc, oldpsl;
	wire [3:0] cur_reg_num;
/* verilator lint_off UNUSED */
	reg [3:0] cur_reg_num_save;
/* verilator lint_on UNUSED */
	assign cur_reg_num = cur_byte[3:0];
	assign arg_read_add = indir_OA + IA + { 28'b0, arg_wd, 2'b00 };

	/*
	 * get current instruction byte based on pc.
	 */
	always @* begin
		case (curpc[1:0])
		2'b00: cur_byte = inslword[7:0];
		2'b01: cur_byte = inslword[15:8];
		2'b10: cur_byte = inslword[23:16];
		2'b11: cur_byte = inslword[31:24];
		endcase
	end


	reg [3:0]	mcodectr;
	reg [31:0]	mc_rv;
	wire [31:0]	mc_rv_tmp, mc_rv_tmp2;
	assign mc_rv_tmp = argp_isreg[mcodectr[0]] ?
	    ~{ 28'b0, argp_regnum[mcodectr[0]] } : argp[mcodectr[0]];
	assign mc_rv_tmp2 = arg[mcodectr[1:0]];

	always @*
		casez (mcodectr)
		4'd13: mc_rv = psl;
		4'd12: mc_rv = curpc;
		4'b101?: mc_rv = mc_rv_tmp;
		4'b01??: mc_rv = mc_rv_tmp2;
		4'b0011: mc_rv = oldpc;
		4'b0010: mc_rv = { 24'b0, cur_inst };
		default: mc_rv = 0;
		endcase

	reg Ctmp, Ntmp, Ztmp, Vtmp;

	/*
	 * Faults.
	 */
	reg manhalt;
	reg [15:0] mchk_cnt;

	/*
	 * Console halt request (Ctrl+P or the OSD), or the logical console's
	 * CPU reboot request (cons86.v): taken at the next instruction
	 * boundary, halt code 11. Ignored while already halted.
	 */
	reg halt_pend;
	wire con_reboot;
	assign cpu_reboot = con_reboot;
	initial halt_pend = 1'b0;
	always @(posedge clk)
		if (rst || halted)
			halt_pend <= 1'b0;
		else if (halt_req || con_reboot)
			halt_pend <= 1'b1;
	wire isvalid, anyfault;
	assign halted = (state == `S_HALT) || manhalt;
	assign isvalid = (itag[31:2] == curpc[31:2]) && ivalid;
	wire		w_pf;		/* PC is in the prefetched longword */
	wire		br_next;	/* a branch not taken takes the next opcode, */
	wire [7:0]	br_nbyte;	/* this one */
	/*
	 * S_FETCH takes the opcode from a branch's target read while the
	 * branch ran (bt_word, see bt_tag) when that is where PC is and the
	 * instruction buffer is not (f_bt): in the same clock, as from the
	 * instruction buffer, which the target's longword becomes.
	 */
	wire		f_bt = !isvalid && bt_valid && bt_tag == curpc[31:2];
	/*
	 * And from the prefetched longword when PC has run into it (w_pf,
	 * below), and, in S_FILLUP, from the longword as it comes (f_fill):
	 * the opcode is decoded in that clock, with no S_FETCH after it. (Not
	 * when S_FETCH has something else to look at first: f_plain.)
	 */
	wire		f_plain = !ext_op && !halt_pend && !step && !psl_tp &&
			    !psl_cm;
	wire		f_fill = state == `S_FILLUP && fupstate == `FUP_FETCH &&
			    f_plain && !isvalid && !w_pf && !f_bt && !pfb_stb &&
			    CPU_ACK_I && !mcheck;
	wire		f_fillr = state == `S_FILLUP && fupstate == `FUP_FETCH &&
			    f_plain && (isvalid || w_pf || f_bt);
	wire [31:0]	f_lw = f_fill ? CPU_DAT_I : f_bt ? bt_word :
			    w_pf ? pf_word : inslword;
	reg [7:0]	f_cbyte;
	always @*
		case (curpc[1:0])
		2'b00: f_cbyte = f_lw[7:0];
		2'b01: f_cbyte = f_lw[15:8];
		2'b10: f_cbyte = f_lw[23:16];
		2'b11: f_cbyte = f_lw[31:24];
		endcase
	/* (after a branch not taken, the one that follows it: br_next) */
	wire [7:0]	f_byte = br_next ? br_nbyte : f_cbyte;
	assign anyfault = resopflt | mcheck;

	/*
	 * Machine check: the MBox could not complete a reference - non-
	 * existent memory, or an I/O adapter reported a CP I/O buffer error
	 * (vax_io.v, vax_sbi.v). What the 8600 machine check frame records
	 * about the reference is kept here. mc_hang: nothing answered at all
	 * for 2^16 clocks (an SBI timeout is 102.4 us, about 5000); the
	 * processor halts with code 2, r-vax's own (the 8600 console would
	 * find the machine hung).
	 */
	reg		mc_hang, mc_we, mc_ifetch;
	reg [31:0]	mc_va, mc_viba, mc_pc, mc_ehmsts, mc_vmq;
	reg [4:0]	mc_idx;		/* IPR_MCFRAME: longword selected */
	initial mc_hang = 1'b0;

	/*
	 * EVMQSAV, the E-box's virtual address / multiplier quotient register:
	 * "During EBox port requests this register contains the virtual
	 * address that was acknowledged by the MBox (PA ACK)" (EK-8600S-MM-
	 * 004 appendix K). The E-box's own references are the microcode's:
	 * the implied operands (a BSBB's or a PUSHL's push, an RSB's pop),
	 * exception frames, REI, CALLS and the string instructions; the
	 * specifiers' reads and their results' writes are the I-box's (its
	 * port). r-vax decodes the implied operands as specifiers that the
	 * microcode supplies (a_emul), so they are told apart here. DEC's
	 * EDKAX (test 2) finds no part of the address of a MOVL, TSTL or a
	 * MOVL result that ran into non-existent memory or a bad I/O address
	 * in the frame - only an address of its own stack, below 1 MB - and
	 * the address of a BSBB's push that did, FFFFFFF8 with SP at
	 * FFFFFFFC.
	 */
	reg [31:0]	ebox_va;
	reg		wb_ebox, rd_ebox;	/* see argp_ebox */
	initial ebox_va = 32'd0;
	wire		ebox_ref = xm_st[1] ||
	    ((state == `S_READMEM || state == `S_READMEM2) &&
	     (rmemstate == `RMEM_PREEXEC ||
	      (rmemstate == `RMEM_ARG_READ && rd_ebox))) ||
	    ((state == `S_WRITEMEM || state == `S_WRITEMEM2) &&
	     (wmemstate == `WMEM_PREEXEC || wmemstate == `WMEM_MCODE ||
	      (wmemstate == `WMEM_xENDINST && wb_ebox)));
	always @(posedge clk)
		if (CPU_STB_O && ebox_ref)
			ebox_va <= cpu_addr;

	always @(posedge clk) begin
		if (rst || CPU_STB_O == 0) begin
			mchk_cnt <= 0;
			mcheck <= 0;
		end else if (MMU_PROG_I || CPU_MMF_I)
			mchk_cnt <= 0;	/* a bus cycle done, or a translation fault */
		else if (CPU_ACK_I == 0)
			mchk_cnt <= mchk_cnt + 1;
		if (CPU_STB_O && IO_ERR_I && !mcheck && !pfb_stb) begin
			mcheck <= 1;
			mc_hang <= 0;
			mc_we <= cpu_write;
			/* an instruction fetch (in compatibility mode: the
			   instruction word or an index word) */
			mc_ifetch <= (state == `S_FILLUP) || cm_ifetch;
			mc_va <= cpu_addr;
			mc_vmq <= ebox_va;
			mc_viba <= (state == `S_FILLUP || cm_ifetch) ? cpu_addr :
			    { itag, 2'b00 };
			mc_pc <= oldpc;
			/* EHMSTS: the error handling microcode's copy of EHSR,
			   EHM entered, micro-trap vector 8 */
			mc_ehmsts <= { ehsr[7], 1'b1, 1'b0, ehsr[4], ehsr[3:0],
			    ehsr[31:27], ehsr[26], ehsr[25], 1'b0, 8'h08, 8'h00 };
		end else if (CPU_STB_O && &mchk_cnt && !mcheck && !pfb_stb) begin
			mcheck <= 1;
			mc_hang <= 1;
		end
	end


	/*
	 * General register file, currently in Distributed RAM.
	 */
	(* ram_style = "DISTRIBUTED" *) (* ramstyle = "logic" *)
	reg [31:0]	general_reg[15:0];

	/* decoding of greg writeback */
	reg [31:0]	greg_wbdata;

	reg [3:0] greg_wregnum;
`ifdef notdef
	wire [3:0]  greg_addr;
	assign greg_addr =
		state == `S_HALT ? CON_ADR_I[3:0] :
	    	state == `ASETUP ? cur_reg_num : cur_reg_num_save;
`endif
	reg [3:0]	greg_addr;
	always @(*)
		case (state)
		`S_HALT: greg_addr = CON_ADR_I[3:0];
		`ASETUP: greg_addr = cur_reg_num;
		/* where a microcode step's operands are selected: the register
		   the step names (crv: cur_reg_num_save, or r0 ... pc, rm) */
		`ARGEND, `PREEXEC, `EXEC, `S_WREG, `S_READMEM2, `S_WRITEMEM2:
			greg_addr = s_rs[4] ? s_rs[3:0] : s_rs[5] ? rm_num :
			    cur_reg_num_save;
		default: greg_addr = cur_reg_num_save;
		endcase

	/*
	 * The register mask of CALLx, RET, PUSHR and POPR: loaded by a step
	 * (mask, maskl), its next register is rm_num - the highest left
	 * (mask, for pushes) or the lowest (maskl, for pops) -, which leaves
	 * the mask when a step that names it (rm as its left operand, or wrm)
	 * executes. mnz, a microcode condition: there are registers left.
	 */
	reg [14:0]	rmask;
	reg		rm_low;		/* lowest first */
	initial rmask = 15'd0;
	initial rm_low = 1'b0;
	reg [3:0]	rm_num;
	integer		mi;
	always @* begin
		rm_num = 4'd0;
		if (rm_low) begin
			for (mi = 14; mi >= 0; mi = mi - 1)
				if (rmask[mi])
					rm_num = mi[3:0];
		end else begin
			for (mi = 0; mi < 15; mi = mi + 1)
				if (rmask[mi])
					rm_num = mi[3:0];
		end
	end

	/*
	 * Shadow copy of R0-R14, taken at the start of every instruction. A
	 * fault restores it so that the instruction can be restarted: this
	 * undoes the auto-increment/decrement of its operand specifiers and
	 * whatever its microcode wrote before the fault (the 8600 keeps a
	 * register log in its I-box for the same purpose). Instructions that
	 * save their progress with PSL<FPD> set are not restored.
	 *
	 * A machine check puts back less (xmc_rlog): the 8600's error
	 * handling microcode "rolls back the RLog and PCs" (Fault Isolation
	 * Manual, EK-8600S-MM-004, 1-5), the I-box's register log, which
	 * holds what the specifiers changed - ibox_dirty here, the explicit
	 * specifiers' autoincrements and autodecrements (and compatibility
	 * mode's). What the E-box changed stays: the microcode's own
	 * register writes, the implied operands' (a BSBB's push leaves SP
	 * decremented when the push fails, as DEC's EDKAX, test 2, expects),
	 * the results.
	 */
	reg [31:0]	gshadow[14:0];
	reg [14:0]	ibox_dirty;
	reg		wreg_emul;	/* ARG_ADDTO's S_WREG: an implied operand */
	reg		xmc_rlog;
	initial xmc_rlog = 1'b0;
	reg		xrestore;
	reg [11:0]	xentry;
	reg		xhalt;		/* XFAULT ends in a halt (IPR_HALT<8>) */
	reg [7:0]	xhaltcode;
	initial xhalt = 1'b0;
	integer		gi;
	always @(posedge clk)
		if (state == `S_FETCH || e_merge)
			ibox_dirty <= 15'd0;
		else if (state == `S_WREG && greg_wregnum != `REG_PC &&
		    (wregstate == `WREG_CM ||
		     (wregstate == `WREG_ARG_INDIR && !wreg_emul)))
			ibox_dirty[greg_wregnum] <= 1'b1;

	/* in compatibility mode a register is written as a word */
	wire [31:0]	greg_wbval = cm_inst ? { 16'b0, greg_wbdata[15:0] } :
			    greg_wbdata;
	/*
	 * One write port: S_WREG, or ENDINST writing a register operand back
	 * itself (ewb_we, below), without an S_WREG and a second ENDINST.
	 */
	wire		ewb_we;
	wire [3:0]	ewb_num;
	wire [31:0]	ewb_val;
	/* (or beside a microcode step, or its ENDINST: rp_we) */
	wire		rf_we = state == `S_WREG || rp_we || ewb_we;
	wire		rf_wbd = state == `S_WREG || rp_we;
	wire [3:0]	rf_num = rf_wbd ? greg_wregnum : ewb_num;
	wire [31:0]	rf_val = rf_wbd ? greg_wbval : ewb_val;
	/* the shadow copy as the instruction starts: in S_FETCH, or in the
	   ENDINST that starts it (e_merge), with what goes into a register
	   in that clock */
	always @(posedge clk)
		if (state == `S_FETCH)
			for (gi = 0; gi < 15; gi = gi + 1)
				gshadow[gi] <= general_reg[gi];
		else if (e_merge)
			for (gi = 0; gi < 15; gi = gi + 1)
				gshadow[gi] <= (rf_we && rf_num == gi[3:0]) ?
				    rf_val : general_reg[gi];
	always @(posedge clk)
		if (rf_we)
			general_reg[rf_num] <= rf_val;
		else if (state == `XFAULT && xrestore)
			for (gi = 0; gi < 15; gi = gi + 1)
				if (!xmc_rlog || ibox_dirty[gi])
					general_reg[gi] <= gshadow[gi];
	wire [31:0] cur_reg_val;
	assign cur_reg_val =
	    (greg_addr == `REG_PC ? curpc : general_reg[greg_addr]);
	/* X(Rn), @X(Rn): Rn (PC: past the index word), taken in CM_SPEC, plus
	   the index word just read */
	reg [15:0]	cm_base;
	wire [15:0]	cm_xea = cm_base + rmem_dat[15:0];

	/* "microcode" */
	wire [8:0]	i_argoff, a_argoff;	/* argument ROM address */
	wire [7:0]	a_arg, cur_mux;
	wire		i_enable, i_hasargs, i_emul, i_dohalt;
	wire		a_enable, a_emul, a_last, i_move2, i_wback2;
	wire		i_wback, i_use8, i_use16;
	wire		i_setnz, i_clv, i_clc, i_setc, i_setcmpnz, i_setv;
	wire		i_intov;	/* integer overflow traps if PSL<IV> */
	/* PSL<V> as the instruction leaves it (see the flags in ENDINST) */
	wire		v_final;
	assign v_final = i_clv ? 1'b0 : i_setv ? Vtmp : psw[`PSL_V];
	wire		arg_aR, arg_aW, arg_aA;
	wire [2:0]	a_argcode;
	wire [1:0]	a_argsz;
	wire [2:0]	a_rargno;
	wire		a_wargno;
	wire		a_octa;		/* 16 bytes: octaword, H_floating */
	wire		a_fpu;		/* floating: read into an FPU slot */
	wire [2:0]	a_fmt;		/* its format: 0 F, 1 D, 2 G, 3 H */
	reg [8:0]	acounter;
	wire		a_quick;	/* a literal or register operand in ASETUP */
	reg [7:0]	curarg;

	wire		s_eoi;
	wire		s_nzcond, s_zcond, s_wback, s_savc, s_savnz, s_savv;
	wire		s_nncond, s_ncond, s_wback2, s_goto, s_rmem, s_phys;
	wire		s_resopflt, s_wipr, s_wmem, s_wreg, s_use8, s_use16;
	wire [1:0]	s_size;
	wire		s_wint, s_probe, s_xpush, i_fpdok;
	wire		s_cmsz;		/* the ALU at the compatibility mode operand size */
	wire		s_sync, s_wdm, s_mlo, s_nw, s_ersm, s_cpa;
	wire [9:0]	i_time;		/* a VAX 8600's speed, see gov_on */
	wire [5:0]	s_rd, s_rs;
	wire [1:0]	s_amode;
	wire [3:0]	s_dest;
	wire [11:0]	i_stepoff;
	wire [3:0]	s_op, s_fop, s_left, s_right;
	wire		s_eload;
	wire [15:0]	s_const, s_addr;
	wire		s_nugoto;
	wire [11:0]	s_naddr;
	reg [11:0]	scounter, s_stepoff;
	reg		s_enable;

	assign i_enable = ((state == `S_FETCH) && (isvalid || f_bt || w_pf)) ||
	    e_merge || f_fill || f_fillr || br_next;
	assign a_enable = (state == `S_DECODE) || (state == `ARGEND) || a_quick;
	assign a_argoff = (state == `S_DECODE) ? i_argoff :
	    a_quick ? acounter + 9'd1 : acounter;
	assign arg_aR = a_argcode[2];
	assign arg_aW = a_argcode[1];
	assign arg_aA = a_argcode[0];
	assign cur_mux = a_emul ? a_arg : cur_byte;


	ucode ucode(
		.clk(clk),

		.i_enable(i_enable),
		/* (ENDINST starting the next instruction: a one-byte opcode
		   row, whatever the ending one was) */
		.i_opcode({ ext_op & (state != `ENDINST) & ~br_next, f_byte }),

		.i_argoff(i_argoff),
		.i_hasargs(i_hasargs),
		.i_emul(i_emul),

		.i_use8(i_use8),
		.i_use16(i_use16),
		.i_wback(i_wback),

		.i_setcmpnz(i_setcmpnz),
		.i_setnz(i_setnz),
		.i_clv(i_clv),
		.i_clc(i_clc),
		.i_setc(i_setc),
		.i_setv(i_setv),
		.i_intov(i_intov),


		.i_fpdok(i_fpdok),
		.i_time(i_time),
		.i_stepoff(i_stepoff),

		.i_move2(i_move2),
		.i_wback2(i_wback2),

		.i_dohalt(i_dohalt),

		.s_enable(s_enable),
		.s_stepoff(s_stepoff),
		.s_eload(s_eload),
		.s_fop(s_fop),

		.s_left(s_left),
		.s_right(s_right),
		.s_op(s_op),
		.s_eoi(s_eoi),
		.s_zcond(s_zcond),
		.s_nzcond(s_nzcond),
		.s_wback(s_wback),
		.s_savc(s_savc),
		.s_ncond(s_ncond),
		.s_nncond(s_nncond),
		.s_wback2(s_wback2),
		.s_goto(s_goto),
		.s_savnz(s_savnz),
		.s_dest(s_dest),
		.s_rmem(s_rmem),
		.s_wipr(s_wipr),
		.s_wmem(s_wmem),
		.s_wreg(s_wreg),
		.s_savv(s_savv),
		.s_use8(s_use8),
		.s_use16(s_use16),
		.s_resopflt(s_resopflt),
		.s_phys(s_phys),
		.s_size(s_size),
		.s_wint(s_wint),
		.s_probe(s_probe),
		.s_xpush(s_xpush),
		.s_cmsz(s_cmsz),
		.s_sync(s_sync),
		.s_wdm(s_wdm),
		.s_mlo(s_mlo),
		.s_rd(s_rd),
		.s_amode(s_amode),
		.s_nw(s_nw),
		.s_ersm(s_ersm),

		.s_rs(s_rs),
		.s_cpa(s_cpa),
		.s_const(s_const),
		.s_addr(s_addr),
		.s_nugoto(s_nugoto),
		.s_naddr(s_naddr),

		.a_enable(a_enable),
		.a_argoff(a_argoff),
		.a_argcode(a_argcode),
		.a_argsz(a_argsz),
		.a_rargno(a_rargno),
		.a_wargno(a_wargno),
		.a_emul(a_emul),
		.a_last(a_last),
		.a_octa(a_octa),
		.a_fpu(a_fpu),
		.a_fmt(a_fmt),
		.a_arg(a_arg)
	);

	/*
	 * Argument decoder.
	 */
	wire		arg_adec, arg_ainc, arg_aincd, arg_indir;
	wire		arg_lit, arg_reg;
	wire [3:0]	arg_sh; /* bit mapping */
	reg [5:0]	arg_radd;	/* register change: -16..+16 */
	reg [3:0]	arg_rdbmsk, bcnt;
	reg		arg_indir_loop;
	argdecode argdecode(
		/* input */
		.curarg(curarg),

		/* output */
		.arg_sh(arg_sh),

		.arg_adec(arg_adec),	/* -(Rx) */
		.arg_ainc(arg_ainc),	/* (Rx)+ */
		.arg_aincd(arg_aincd),	/* *(Rx)+ */
		.arg_indir(arg_indir),	/* Reg deferred */
		.arg_lit(arg_lit),	/* literal */
		.arg_reg(arg_reg)	/* Register */
	);

	/*
	 * Reserved addressing mode (SRM chapter 2, table of addressing modes;
	 * the fault, through SCB 1C, in chapter 5), with the cases the SRM
	 * leaves UNPREDICTABLE decided this way: a literal for anything but
	 * a read operand; a register for an address operand, PC as the
	 * register, SP for a quadword, or AP, FP, SP for an octaword (the
	 * operand would run past R14);
	 * PC in register deferred or autodecrement mode; index mode with PC
	 * as the index register, or with a literal, register or index mode
	 * base. Only real specifiers are checked, not the implied operands of
	 * the microcode (a_emul).
	 */
	reg		spec_idx;	/* decoding the base of an index mode */
	initial spec_idx = 1'b0;
	wire [3:0]	spec_rn = cur_mux[3:0];
	wire		resad_spec =
	    cur_mux[7:6] == 2'b00 ? (arg_aW | arg_aA | spec_idx) :
	    cur_mux[7:4] == 4'h4 ? (spec_rn == 4'hf || spec_idx) :
	    cur_mux[7:4] == 4'h5 ? (arg_aA || spec_idx || spec_rn == 4'hf ||
	        (a_argsz == `O_QUAD && spec_rn == 4'he) ||
	        (a_octa && spec_rn[3:2] == 2'b11)) :
	    (cur_mux[7:4] == 4'h6 || cur_mux[7:4] == 4'h7) ? spec_rn == 4'hf :
	    1'b0;

	/* the operand size in bytes, 1 to 16, for (Rx)+ and -(Rx) */
	reg [4:0]	pos_arg_size;
	always @*
		if (a_octa)
			pos_arg_size = 5'h10;
		else
		case (a_argsz)
		2'b00: pos_arg_size = 5'h01;
		2'b01: pos_arg_size = 5'h02;
		2'b10: pos_arg_size = 5'h04;
		2'b11: pos_arg_size = 5'h08;
		endcase

	/* used for -(Rx): minus the size, in five bits */
	wire [4:0]	neg_arg_size = 5'd0 - pos_arg_size;

	/* the last longword of a read operand: 0, 1 (quadword), 3 (16 bytes) */
	wire [1:0]	arg_last_wd = a_octa ? 2'd3 :
			    a_argsz == `O_QUAD ? 2'd1 : 2'd0;

	/*
	 * A literal or register operand in one clock: ASETUP does what
	 * ARG_READ and ARGEND would - the value into its argument slot, the
	 * register as a write operand's location - and reads the directive
	 * of the next operand (a_enable). Not for a quadword or an octaword
	 * (two or four registers), an operand of the floating point unit (it
	 * takes them in ARGEND), an index base (a reserved addressing mode
	 * anyway), an address operand, or a register the microcode reads for
	 * an implied operand (a_emul: the register's number is not the byte
	 * at PC, which ASETUP reads the register file with).
	 */
	wire		a_lit = cur_mux[7:6] == 2'b00;
	wire		a_rmode = cur_mux[7:4] == 4'h5;
	assign		a_quick = state == `ASETUP && (a_emul || isvalid) &&
			    !(!a_emul && resad_spec) && (a_lit || a_rmode) &&
			    !spec_idx && arg_last_wd == 2'd0 && !a_fpu &&
			    !arg_aA && !(a_emul && a_rmode && arg_aR);
	/* its value, sign extended to the operand's size as cra does */
	wire [31:0]	q_raw = a_lit ? { 26'd0, cur_mux[5:0] } : cur_reg_val;
	reg [31:0]	q_val;
	always @*
		case (a_argsz)
		`O_BYTE: q_val = { {24{q_raw[7]}}, q_raw[7:0] };
		`O_WORD: q_val = { {16{q_raw[15]}}, q_raw[15:0] };
		default: q_val = q_raw;
		endcase

	/* double mux for arguments */
	reg [31:0]	cra, arg_rv;
	always @*
		case (arg_aA)
		1'b1: arg_rv = OP;
		1'b0: arg_rv = cra;
		endcase

	/* (the operand read: in OP, or still in rmem_dat, arg_rm) */
	wire [31:0]	arg_op = arg_rm ? rmem_dat : OP;
	always @*
		case (a_argsz)
		`O_BYTE: cra = { {24{arg_op[7]}}, arg_op[7:0] };
		`O_WORD: cra = { {16{arg_op[15]}}, arg_op[15:0] };
		`O_LONG: cra = arg_op;
		`O_QUAD: cra = arg_op;
		endcase

	/*
	 * Program counter mgmt. curpc is the "live" version. greg[15] is
	 * only updated between instructions.
	 */
	reg delay_halt;
	wire [31:0] pc_plus_1;
	assign pc_plus_1 = curpc + 1;

	/*
	 * A displacement (byte, word or longword: modes A-F) in one clock,
	 * when all of it is in the instruction buffer and the prefetched
	 * longword after it - the eight bytes of the 8600's I-box - instead
	 * of a byte a clock. disp_n: its bytes (from arg_rdbmsk, set in
	 * ASETUP); disp_ok: they are all there; disp_val: sign extended;
	 * disp_next: they run into the prefetched longword.
	 */
	wire [2:0]	disp_n = arg_rdbmsk[3] ? 3'd4 : arg_rdbmsk[1] ? 3'd2 : 3'd1;
	wire [3:0]	disp_end = { 2'b00, curpc[1:0] } + { 1'b0, disp_n };
	wire		disp_next = disp_end > 4'd4;
	/*
	 * w_pf: PC has run past the instruction buffer into the prefetched
	 * longword (its last byte was taken before the prefetch was back).
	 * Then that longword is the window, for a displacement, an immediate
	 * or an absolute address all in it, and it becomes the instruction
	 * buffer in the same clock (no S_FILLUP to take it first).
	 */
	assign		w_pf = !isvalid && pf_valid && pf_tag == curpc[31:2];
	wire		disp_ok = bcnt == 4'd1 && arg_sh[0] &&
	    ((isvalid && (!disp_next || pf_valid)) ||
	     (w_pf && !disp_next));
	wire [63:0]	disp_win = w_pf ?
	    { 32'd0, pf_word } >> { curpc[1:0], 3'b000 } :
	    { pf_word, inslword } >> { curpc[1:0], 3'b000 };
	wire [31:0]	disp_val = arg_rdbmsk[3] ? disp_win[31:0] :
	    arg_rdbmsk[1] ? { {16{disp_win[15]}}, disp_win[15:0] } :
	    { {24{disp_win[7]}}, disp_win[7:0] };

	/*
	 * The speed of a real VAX 8600 (the OSD's CPU Speed). The core takes
	 * less time than an 8600 did for most instructions, for some of them
	 * much less. With gov_on every instruction waits in S_GOV, before its
	 * S_DECODE, for the difference: i_time, half clocks, from the
	 * instruction ROM ("time=" in ucode.def, which says where the figures
	 * come from). gov_debt is what is owed: an odd half clock is the next
	 * instruction's, and an interrupt's or an exception's (GOV_INT) is
	 * paid by the handler's first. The prefetch goes on meanwhile, as the
	 * 8600's did.
	 *
	 * SPEED_I is taken by processor initialization: operating systems
	 * measure the processor when they boot, for their delay loops.
	 */
	localparam [9:0] GOV_CM = 10'd20;	/* a compatibility mode instruction */
	localparam [10:0] GOV_INT = 11'd60;	/* an interrupt or an exception */
	reg		gov_on;
	reg		gov_new;	/* the first clock in S_GOV */
	reg		gov_cm;		/* S_GOV for a compatibility mode one */
	reg		gov_di;		/* doing_intr a clock ago */
	reg [10:0]	gov_debt;	/* half clocks */
	initial begin
		gov_on = 1'b0; gov_new = 1'b0; gov_cm = 1'b0; gov_di = 1'b0;
		gov_debt = 11'd0;
	end
	wire [10:0]	gov_sum = gov_debt + (gov_new ?
			    { 1'b0, gov_cm ? GOV_CM : i_time } : 11'd0);

	/*
	 * BRB, BRW and the conditional branches (11-15, 18-1F, 31) in S_DECODE.
	 * The 8600's I-box works a branch's target out by itself and the
	 * condition codes are all the E-box adds; here they are in PSW when
	 * the opcode is decoded (the instruction before has ended), so with
	 * the displacement in the instruction buffer (or the prefetched
	 * longword) S_DECODE has all it needs: the branch ends there. If it is
	 * not taken and the next opcode is in those eight bytes too, that is
	 * decoded in the same clock (br_next).
	 *
	 * Whatever ENDINST and S_FETCH would have to look at sends it the long
	 * way through its microcode: an interrupt to take (a branch to itself
	 * must be interrupted; the request as it was a clock ago, intrq_q, is
	 * soon enough), a halt or a single step, the trace trap, PSL<FPD>,
	 * compatibility mode.
	 */
	reg		intrq_q;
	initial intrq_q = 1'b0;
	always @(posedge clk)
		intrq_q <= intrq;
	wire		br_op = !ext_op && (cur_inst[7:4] == 4'h1 ?
			    (cur_inst[3:0] != 4'h0 && cur_inst[3:1] != 3'b011) :
			    cur_inst == 8'h31);
	wire		br_w = cur_inst[5];	/* BRW: a word displacement */
	reg		br_cc;
	always @*
		case (cur_inst[3:1])
		3'b001: br_cc = psw[`PSL_Z];			/* BNEQ BEQL */
		3'b010: br_cc = psw[`PSL_N] | psw[`PSL_Z];	/* BGTR BLEQ */
		3'b100: br_cc = psw[`PSL_N];			/* BGEQ BLSS */
		3'b101: br_cc = psw[`PSL_C] | psw[`PSL_Z];	/* BGTRU BLEQU */
		3'b110: br_cc = psw[`PSL_V];			/* BVC BVS */
		3'b111: br_cc = psw[`PSL_C];			/* BGEQU BLSSU */
		default: br_cc = 1'b1;				/* BRB BRW */
		endcase
	wire		br_take = br_cc == cur_inst[0];
	/* the longword after the buffer's is at hand */
	wire		br_pf = pf_valid;
	wire		br_have = isvalid && (!(br_w && curpc[1:0] == 2'b11) || br_pf);
	wire		br_ok = state == `S_DECODE && br_op && f_plain &&
			    !psw[`PSL_T] && !psl_fpd && !intrq_q && !doing_intr;
	wire		br_go = br_ok && br_have;
	/* the displacement is in the prefetched longword: that becomes the
	   buffer first, a clock */
	wire		br_load = br_ok && w_pf;
	wire [63:0]	br_win = { pf_word, inslword } >> { curpc[1:0], 3'b000 };
	wire [31:0]	br_tgt = curpc + (br_w ?
			    { {16{br_win[15]}}, br_win[15:0] } :
			    { {24{br_win[7]}}, br_win[7:0] }) +
			    { 30'd0, br_w, ~br_w };
	/* not taken: the next opcode, n bytes on */
	wire [2:0]	br_noff = { 1'b0, curpc[1:0] } + { 1'b0, br_w, ~br_w };
	assign		br_next = br_go && !br_take && (br_pf || !br_noff[2]);
	assign		br_nbyte = br_w ? br_win[23:16] : br_win[15:8];

	/*
	 * The operand's address at once, in ARG_GETBWL: a displacement mode
	 * that is not deferred (A, C, E, PC-relative too) with all of its
	 * displacement in the buffer (disp_ok), register deferred (6), and
	 * absolute (9F), its address the longword at PC; and an immediate
	 * operand (8F) of up to a longword, which is the operand itself, at
	 * PC. An address or write operand is done then (ARGEND); a read or
	 * modify operand goes on to ARG_READ for its read, and so does an
	 * indexed one or a quadword, which ARG_READ finishes (the index is
	 * added there). Before, every one of these took ARG_ADDTO and
	 * ARG_INDIR, and the immediate and absolute ones a read of the
	 * instruction stream through memory as well, as (PC)+ and @(PC)+.
	 */
	wire		g_pc = cur_reg_num_save == 4'hf;
	wire [31:0]	g_base = g_pc ? curpc + { 29'd0, disp_n } : cur_reg_val;
	wire		g_disp = disp_ok && !arg_indir;
	wire		g_rdef = curarg[7:4] == 4'h6;
	/* the bytes at PC: four (absolute) or the operand's (immediate) */
	wire [2:0]	g_n = curarg[4] ? 3'd4 : a_argsz == `O_BYTE ? 3'd1 :
			    a_argsz == `O_WORD ? 3'd2 : 3'd4;
	wire [3:0]	g_end = { 2'b00, curpc[1:0] } + { 1'b0, g_n };
	wire		g_next = g_end > 4'd4;
	wire		g_win = (isvalid &&
			    (!g_next || pf_valid)) ||
			    (w_pf && !g_next);
	wire		g_abs = curarg == 8'h9f && !a_emul && g_win;
	wire		g_imm = curarg == 8'h8f && !a_emul && g_win && arg_aR &&
			    !arg_aW && !arg_aA && arg_last_wd == 2'd0 && !spec_idx;
	wire		g_ea = g_disp || g_rdef || g_abs;
	wire [31:0]	g_addr = g_abs ? disp_win[31:0] :
			    g_rdef ? cur_reg_val : disp_val + g_base;
	wire		g_done = !spec_idx && arg_last_wd == 2'd0 && !arg_aR;
	/* a read or modify operand of up to a longword, not indexed: its
	   read starts at once, what ARG_READ would do first (q_rd) */
	wire		q_rd = !spec_idx && arg_last_wd == 2'd0 && arg_aR;
	/* ... and an address or write operand, done when its address is */
	wire		q_ad = !spec_idx && arg_last_wd == 2'd0 && !arg_aR;
	/*
	 * A displacement, an immediate or an absolute address that runs into
	 * the longword the prefetch is reading waits for it (d_wait): a clock
	 * or two, rather than a byte a clock from the instruction buffer and
	 * an S_FILLUP for the rest.
	 */
	wire		d_wait = isvalid && pf_stb && !pf_drop &&
			    ((bcnt == 4'd1 && arg_sh[0] && disp_next) ||
			     (curarg == 8'h9f && !a_emul && g_next) ||
			     (curarg == 8'h8f && !a_emul && g_next && arg_aR &&
			      !arg_aW && !arg_aA && arg_last_wd == 2'd0 &&
			      !spec_idx));
	/* -(Rn), (Rn)+, @(Rn)+: what the register changes by (arg_radd) */
	wire [5:0]	q_radd = arg_adec ? { 1'b1, neg_arg_size } :
			    arg_ainc ? { 1'b0, pos_arg_size } : 6'd4;
	/*
	 * A branch's or a jump's target known here (see bt_tag): the
	 * displacement of a branch, an emulated PC-relative address operand,
	 * or the address of a JMP or a JSB worked out at once.
	 */
	wire		g_bt = g_ea && g_done && arg_aA &&
			    ((a_emul && g_pc && g_disp) ||
			     (!a_emul && !ext_op &&
			      (cur_inst == 8'h16 || cur_inst == 8'h17)));

`ifdef DBGCNT
`ifdef notdef
wire debug;
assign debug = 0;
`else
reg debug;
initial debug = 0;
	always @(posedge clk)
		if (curpc == 32'h04027443)
			debug <= 1;
`endif
`else
	reg		dcount = 0;
	reg		debug = 0;
`endif

	/* console communications */
	wire ref_greg_read, ref_greg_write, ipr_greg_read, ipr_greg_write;
	assign ref_greg_read = CON_STB_I & (CON_WE_I == 0) &con_reg;
	assign ref_greg_write = CON_STB_I & CON_WE_I & con_reg;
	assign ipr_greg_read = CON_STB_I & (CON_WE_I == 0) &con_ipr;
	assign ipr_greg_write = CON_STB_I & CON_WE_I & con_ipr;

	/*
	 * ALU code.
	 */
	
	wire		alu_cry, alu_zero, alu_stb, alu_ack, alu_neg, alu_ovf;
	wire [31:0]	alu_res, alu_ures;
	reg [31:0]	alu_right, alu_left, alu_upper_res;
	assign alu_stb = (state == `EXEC);
	reg		doing_intr;	/* interrupt or exception microcode */

	alu alu(
		.clk(clk),

		.op(s_op),
		.left(alu_left),
		.right(alu_right),
		.hi(argd[1]),
		.stb(alu_stb),
		.ack(alu_ack),

		.neg(alu_neg),
		.ovf(alu_ovf),
		/* the instruction's operand size, not in the interrupt and
		   exception microcode that may follow it; in compatibility mode
		   (no instruction ROM row) the steps marked cmsz take it */
		.use8(s_use8 | (i_use8 & ~doing_intr & ~cm_inst) |
		    (s_cmsz & cm_inst & cmd_bsz)),
		.use16(s_use16 | (i_use16 & ~doing_intr & ~cm_inst) |
		    (s_cmsz & cm_inst & ~cmd_bsz)),
		.cry(alu_cry),
		.zero(alu_zero),
		.ures(alu_ures),
		.result(alu_res)
	);

	/* OK to do conditional in microcode? */
	wire		wr_cond_ok;
	/* (zcond and nzcond together: mnz, registers left in the mask) */
	assign wr_cond_ok = alu_ack &&
	    ((s_nzcond == 0 && s_zcond == 0 && s_ncond == 0 && s_nncond == 0) ||
	    (s_zcond && s_nzcond && rmask != 15'd0) ||
	    (s_zcond && !s_nzcond && alu_zero) ||
	    (s_nzcond && !s_zcond && alu_zero == 0) ||
	    (s_ncond && alu_neg) || (s_nncond && alu_neg == 0));

	/*
	 * Steps back to back. PREEXEC selects a step's operands and reads the
	 * step after it, so while one step executes (EXEC) the next one's word
	 * is out of the RAM (ucode.v) and its operands can be selected in the
	 * same clock: it executes in the next clock, with no PREEXEC between
	 * them (u_skip). Only when the step goes on to the next in sequence -
	 * no goto taken (below), no memory, register or IPR reference, not the
	 * instruction's last - and the next step's operands are nothing this
	 * one changes (opnd_dep: that would be read a clock too early); MUL
	 * and DIV, which take several clocks, keep their PREEXEC on both sides
	 * (the ALU's strobe drops between them and the steps around them).
	 * All of this comes from registers, not from the ALU's result - but
	 * for whether a conditional goto is taken, which only decides between
	 * EXEC and PREEXEC for the next clock (u_skip, below).
	 *
	 * A next step that reads the argument slot this one writes (arg[],
	 * argd[]) goes on back to back as well: it takes the ALU's result
	 * itself (u_fwdl, u_fwdr), as the slot will hold it. What the slot
	 * does not simply take stays out (opnd_dep): argd[1] when every EXEC
	 * copies arg[2] into it (move2), the argument pointers (argp[] reads
	 * as a register number when the result is one), the flags word, PSL,
	 * an IPR, the register cur_reg_num_save selects.
	 */
	function opnd_dep;
		input [3:0]	src;
		input		left;
		input [3:0]	dest;
		input		sav;	/* this step saves condition codes */
		input		move2;	/* argd[1] <= arg[2] in every EXEC */
		begin
			casez (src)
			/* the argument slots: forwarded (opnd_fwd), but
			   argd[1] under move2; the pointers wait */
			4'b00??: opnd_dep = 1'b0;
			4'b010?: opnd_dep = src[0] && move2;
			4'b011?: opnd_dep = dest == { 3'b100, src[0] };
			4'b1000: opnd_dep = dest == 4'd1 || dest == 4'd13;
			/* left only (the right's 1010-1101 are fixed values):
			   an IPR (RXDB is read once, in PREEXEC), the register
			   of cur_reg_num_save, the flags word, alu_upper_res */
			4'b1010: opnd_dep = left;
			4'b1011: opnd_dep = left && (dest == 4'd10 || dest == 4'd1 ||
			    dest == 4'd15);
			4'b1101: opnd_dep = left && (sav || dest == 4'd1 ||
			    dest == 4'd8 || dest == 4'd9);
			4'b1110: opnd_dep = left;
			default: opnd_dep = 1'b0;
			endcase
		end
	endfunction
	/* the next step's operand is the slot this step writes (EXEC) */
	function opnd_fwd;
		input [3:0]	src;
		input [3:0]	dest;
		input		move2;
		begin
			casez (src)
			4'b00??: opnd_fwd = dest == { 2'b01, src[1:0] };
			4'b010?: opnd_fwd = dest == { 3'b001, src[0] } &&
			    !(src[0] && move2);
			default: opnd_fwd = 1'b0;
			endcase
		end
	endfunction
	wire		u_move2 = i_move2 && !doing_intr && !cm_inst;
	wire		u_sav = s_savv | s_savc | s_savnz;
	/* a step that names the register it writes or loads (wr0 ... wrm) */
	wire		s_named = s_rd[5:4] != 2'd0;
	/* the left operand is a register that is being written, or may be: by
	   the step before the last (rp_we), by a load under way (xm_st), or
	   is the mask's next and this step takes one */
	wire		n_crv = s_left == 4'b1011;
	wire		u_rload = xm_st != 2'd0 && !xm_we && xm_rg;
	wire		u_crvw = n_crv && (rp_we || u_rload ||
			    (s_rs[5] && (s_ersm || s_rd[5])));
	/* the longword read, on its way: by a read not waited for, or by the
	   one this step makes */
	wire		n_rmd = s_left == 4'b1100;
	wire		u_mload = xm_st != 2'd0 && !xm_we && !xm_rg;
	wire		u_rmdw = n_rmd && (u_mload || (s_rmem && s_nw && !s_named));
	/* cpa: only a step with a reference changes it */
	wire		n_cpa = s_left == 4'b1110 && s_cpa;
	wire		u_dep = (opnd_dep(s_left, 1'b1, s_dest, u_sav, u_move2) &&
			    !n_cpa) |
			    (n_cpa && (s_dest == 4'd11 || s_amode != 2'd0)) |
			    u_crvw | u_rmdw |
			    opnd_dep(s_right, 1'b0, s_dest, u_sav, u_move2);
	wire		u_fwdl = opnd_fwd(s_left, s_dest, u_move2);
	wire		u_fwdr = opnd_fwd(s_right, s_dest, u_move2);
	wire		u_multi = s_op == `ALU_MUL || s_op == `ALU_DIV ||
			    s_op == `ALU_EDIV || s_fop == `ALU_MUL ||
			    s_fop == `ALU_DIV || s_fop == `ALU_EDIV;
	/*
	 * A conditional goto is taken to be not taken: the next step's
	 * operands are selected and its word loaded all the same (u_spec,
	 * which does not wait for the ALU's result), and only going on in
	 * EXEC (u_skip) waits for the condition; if the goto is taken, PREEXEC
	 * selects the operands of the step it goes to, as before.
	 *
	 * An unconditional goto's target is read instead of the step after it
	 * when the goto's own operands are selected (u_next: PREEXEC, u_spec,
	 * u_first): its word is out of the RAM when the goto executes, and it
	 * goes on back to back from the goto like any next step. scounter is
	 * then the address of the word read, the target or the step after.
	 */
	wire		u_cond = s_zcond | s_nzcond | s_ncond | s_nncond;
	wire [11:0]	u_next = s_nugoto ? s_naddr : scounter + 12'd1;
	/*
	 * Steps with a reference that is not waited for (nw), and steps that
	 * write a register they name (s_rd: wr0 ... wrm), go on like any
	 * other: the reference is made (xm_st) and the register written
	 * (rp_we) while the next steps run. (A named register's write takes
	 * an S_WREG all the same when the next step reads a register, which
	 * may be the one.)
	 */
	wire		s_aref = s_wmem | s_rmem;
	wire		u_rpok = s_named && (s_eoi || !n_crv);
	wire		u_seqok = !(s_wreg && !u_rpok) && !(s_aref && !s_nw) &&
			    !s_wipr && !s_eoi && s_dest != 4'd14 && !u_multi &&
			    !u_dep;
	/*
	 * x_stall: the step waits, a reference it did not wait for (xm_st)
	 * being under way. For the bus, the address and the data registers
	 * (push, pop, cpuaddr, crw unless it only writes a register), an IPR
	 * write, sync, and the end of the instruction. A load brings its
	 * register's data through greg_wbdata as it ends: a step that writes
	 * a register or names one (crn) waits for the clock after that, and
	 * the end of the instruction too.
	 */
	wire		x_busy = xm_st != 2'd0;
	wire		x_end = xm_st[1] && cpu_acki;
	wire		x_need = s_aref || s_wipr || s_eoi || s_sync ||
			    s_dest == 4'd11 || s_amode != 2'd0 ||
			    (s_dest == 4'd12 && !s_named);
	wire		x_needr = s_wreg || s_eoi || s_dest == 4'd10 ||
			    s_dest == 4'd12;
	wire		x_stall = x_busy && ((x_need && !x_end) ||
			    (x_needr && u_rload));
	wire		u_spec = state == `EXEC && alu_ack && !x_stall && u_seqok;
	wire		u_skip = u_spec && !(s_goto && u_cond && wr_cond_ok);
	/*
	 * An instruction's first step without its PREEXEC either. When the
	 * last operand is done (ARGEND, or ASETUP doing a literal or register
	 * operand at once), the first step's word is out of the RAM already
	 * (S_DECODE read it): its operands are selected in that clock and it
	 * executes in the next (u_first) - unless it reads what the operand
	 * puts away in that same clock (o_argm, o_argdm, o_argpm: its argument
	 * slots and pointers, as ARGEND stores them), an IPR (RXDB is read
	 * once, in PREEXEC), or in ASETUP, which changes cur_reg_num_save,
	 * the register that selects.
	 */
	reg [3:0]	o_argm;
	reg [1:0]	o_argdm, o_argpm;
	always @* begin
		o_argm = 4'b0;
		o_argdm = 2'b0;
		o_argpm = 2'b0;
		if ((arg_aR | arg_aA) && !(a_fpu && arg_aR)) begin
			if (a_rargno[2])
				o_argdm[a_rargno[0]] = 1'b1;
			else
				o_argm[a_rargno[1:0]] = 1'b1;
			if (a_argsz == `O_QUAD && !(a_octa && arg_aA))
				o_argm[a_rargno[1:0] + 2'd1] = 1'b1;
			if (a_octa && arg_aR) begin
				o_argm[a_rargno[1:0] + 2'd2] = 1'b1;
				o_argm[a_rargno[1:0] + 2'd3] = 1'b1;
			end
		end
		if (arg_aW)
			o_argpm = a_wargno ? 2'b10 : 2'b11;
	end
	function first_dep;
		input [3:0]	src;
		input		left;
		input		insetup;	/* ASETUP: cur_reg_num_save changes */
		input [3:0]	argm;
		input [1:0]	argdm, argpm;
		begin
			casez (src)
			4'b00??: first_dep = argm[src[1:0]];
			4'b010?: first_dep = argdm[src[0]];
			4'b011?: first_dep = argpm[src[0]];
			4'b1010: first_dep = left;
			4'b1011: first_dep = left && insetup;
			4'b1101: first_dep = left && |argpm;
			default: first_dep = 1'b0;
			endcase
		end
	endfunction
	/*
	 * A first step that reads the slot the operand's value goes into
	 * (arg[] or argd[], a_rargno) takes the value itself (o_fl, o_fr):
	 * q_val in ASETUP, arg_rv in ARGEND. (Not the further slots of a
	 * quadword or an octaword, nor the pointers: those still wait.)
	 */
	wire [3:0]	o_vsrc = a_rargno[2] ? { 3'b010, a_rargno[0] } :
			    { 2'b00, a_rargno[1:0] };
	wire		o_vok = state == `ASETUP ? arg_aR :
			    (arg_aR | arg_aA) && !(a_fpu && arg_aR);
	wire		o_fl = o_vok && s_left == o_vsrc;
	wire		o_fr = o_vok && s_right == o_vsrc;
	wire [31:0]	o_val = state == `ASETUP ? q_val : arg_rv;
	wire		u_first = !i_emul && a_last &&
			    (state == `ARGEND || a_quick) &&
			    !(first_dep(s_left, 1'b1, state == `ASETUP, o_argm,
				o_argdm, o_argpm) && !o_fl) &&
			    !(first_dep(s_right, 1'b0, state == `ASETUP, o_argm,
				o_argdm, o_argpm) && !o_fr);
	/*
	 * And the step after a microcode register write (S_WREG): its
	 * operands are selected in the clock the register is written, with
	 * no PREEXEC - unless it reads a register (cur_reg_num_save may name
	 * the one being written) or an IPR (RXDB is read once, in PREEXEC).
	 */
	wire		u_wreg = state == `S_WREG && wregstate == `WREG_PREEXEC &&
			    s_left != 4'b1010 && s_left != 4'b1011;
	/*
	 * A microcode step takes the register (civ) a clock after PREEXEC has
	 * read it: the way from its number through all of ipr_val ends in
	 * ipr_q, and does not go on through the operands' selection (it was
	 * the longest path of the CPU). ipr_ok: ipr_q is this step's.
	 */
	reg [31:0]	ipr_q;
	reg		ipr_ok;
	initial ipr_ok = 1'b0;
	wire		ipr_rd = state == `PREEXEC && s_left == 4'b1010 && !ipr_ok;
	always @(posedge clk) begin
		ipr_q <= ipr_val;
		ipr_ok <= ipr_rd;
	end

	/* PREEXEC waits for the register it reads to be written, for the
	   longword read, which it takes off the bus (x_end), or for an IPR
	   (ipr_q) */
	wire		u_pwr = (n_crv && (rp_we || u_rload)) ||
			    (n_rmd && u_mload && !x_end) || ipr_rd;
	/*
	 * And the step after a microcode memory reference (S_WRITEMEM2,
	 * S_READMEM2): its operands are selected in every clock the
	 * reference waits - nothing changes them meanwhile (u_pwait) - and it
	 * executes in the clock after the reference ends (u_post), with no
	 * PREEXEC; unless it reads an IPR (RXDB is read once, in PREEXEC).
	 * After a read, the longword read is taken off the bus as it comes
	 * (n_rmd), as rmem_dat takes it.
	 */
	wire		u_pwait = ((state == `S_WRITEMEM2 &&
			    wmemstate == `WMEM_PREEXEC) ||
			    (state == `S_READMEM2 && rmemstate == `RMEM_PREEXEC)) &&
			    s_left != 4'b1010;
	wire		u_post = u_pwait && cpu_acki;
	assign s_eload = (state == `PREEXEC && !u_pwr) || u_spec || u_first ||
			    u_wreg || u_pwait;

	wire [3:0]	vecoff;
	wire		intrq;
	assign vecoff =
		mcheck ? 1 :
		resopflt ? 2 :
		intrq ? 3 :
		0;
	/*
	 * An arithmetic trap at the end of an instruction (microcode entry 9):
	 * one requested through IPR_ARITH, or an integer overflow with
	 * PSL<IV> set.
	 */
	wire		trapreq;
	assign trapreq = !doing_intr && !cm_inst && (arith_code != 4'd0 ||
	    (i_intov && v_final && psw[`PSL_IV]));

	always @* begin
		case (state)
		`S_DECODE: begin
			/* with PSL<FPD> set: resume entry, or reserved instruction */
			s_stepoff = psl_fpd ? (i_fpdok ? i_stepoff + 12'd1 : 12'd6) :
			    i_stepoff;
			s_enable = 1;
		end
		`XFAULT: begin
			s_stepoff = xentry;
			s_enable = 1;
		end
		`ENDINST: begin
			/* the entry ENDINST may go to (see there) */
			s_stepoff = (trapreq && !anyfault) ? 12'd9 :
			    { 8'b0, vecoff };
			s_enable = anyfault | intrq | trapreq;
		end
		`S_FETCH: begin
			/* the trace fault (entry 10), if PSL<TP> is set */
			s_stepoff = 12'd10;
			s_enable = psl_tp;
		end
		`CM_NEXT: begin
			/* a compatibility mode instruction's routine, when the
			   operands are done */
			s_stepoff = `CM_TABLE + { 6'd0, cmd_cls };
			s_enable = 1;
		end
		`PREEXEC: begin
			/* the step after this one, or its target if it is an
			   unconditional goto (u_next; see u_skip) */
			s_stepoff = u_next;
			s_enable = !u_pwr;
		end
		`ASETUP, `ARGEND: begin
			/* the first step's operands now (u_first): the step
			   after it, or its target */
			s_stepoff = u_next;
			s_enable = u_first;
		end
		`S_WREG: begin
			/* the next step's operands now (u_wreg) */
			s_stepoff = u_next;
			s_enable = u_wreg;
		end
		`S_WRITEMEM2, `S_READMEM2: begin
			/* the reference ends, the next step executes (u_post) */
			s_stepoff = u_next;
			s_enable = u_post;
		end
		`EXEC: begin
			/* a conditional goto taken, a computed goto (destination
			   jmp), the word that is there again (an unconditional
			   goto's target was read already), or, back to back
			   (u_skip), the one after the next */
			s_stepoff = s_dest == 4'd14 ? alu_res[11:0] :
			    (wr_cond_ok && s_goto && u_cond) ? s_addr[11:0] :
			    u_seqok ? u_next : scounter;
			s_enable = alu_ack && !x_stall;
		end
		default: begin
			s_stepoff = 12'b0;
			s_enable = 0;
		end
		endcase
	end

	/*
	 * Deal with interrupt priority.
	 * Load the interrupt request lines into FFs here as well.
	 */
	reg [15:0]	hwint;
	wire [4:0]	intlvl;
	wire		intrq18, intrq14;
	wire		tx_intreq, rx_intreq;

	assign intrq14 = tx_intreq | rx_intreq | STX_INT_I;

	/*
	 * Hardware requests, IPL 10-1F: the highest level SBIA 0 requests
	 * (ABUS IPR RETURN: 14-17 the SBI REQ lines, 19, 1B, 1C, 1E its own),
	 * 18 the interval clock, 14 the console as well (its terminal's
	 * transmit and receive, and its RL02: vax_stx.v).
	 */
	always @(posedge clk)
		hwint <= (IO_IPL_I[4] ? (16'd1 << IO_IPL_I[3:0]) : 16'd0) |
		    { 7'b0, intrq18, 3'b0, intrq14, 4'b0 };

	/*
	 * The machine check frame (DEC STD 032 table B-26; the Fault
	 * Isolation Manual EK-8600S-MM-004, appendix K, defines each field),
	 * read by the microcode one longword at a time through IPR_MCFRAME,
	 * and by software through ESPA and ESPD: the microcode builds it in
	 * the E-box scratch pad, byte count at 17, EHM.STS (index 0) at 18,
	 * to CSES at 2D. The fields this processor has nothing for (parity
	 * and correction status) are 0; MDECC is the register as it reads;
	 * FBXERR, which the microcode reads from F-box registers, is all ones
	 * without an F-box (ACCS 0), and CSES, which only the console writes,
	 * when it corrects a control store, is all ones too, as EDKAX test 2
	 * expects them on an 8600.
	 */
	/* an I/O adapter's error: CP I/O buffer error or bad read data */
	wire		mc_iobuf = IO_MSTAT2_I[2] | IO_MSTAT2_I[14];
	reg [31:0]	mc_frame;
	wire		esp_frame = espa >= 8'h18 && espa <= 8'h2D;
	wire [4:0]	frame_idx = (ipr_regaddr == `IPR_ESPD) ?
			    espa[4:0] - 5'h18 : mc_idx;
	assign esp_dat = espa == 8'h17 ? 32'h00000058 :
			    esp_frame ? mc_frame : 32'd0;
	always @*
		case (frame_idx)
		5'd0:	mc_frame = mc_ehmsts;
		/* EVMQSAV: the E-box's last reference */
		5'd1:	mc_frame = mc_vmq;
		/* IVASAV: the virtual address of the operand */
		5'd8:	mc_frame = mc_ifetch ? 32'd0 : mc_va;
		/* EBCS: frame revision 1, PME, M-box fatal error, M-box
		   interrupt pending, memory write, I/O read */
		5'd2:	mc_frame = { 8'h00, 3'b001, ipr_pme, 4'h0, 2'b11, 11'h000,
			    mc_we, mc_iobuf & ~mc_we, 1'b0 };
		/* CSLINT: the interrupt requests pending - console halt, M-box
		   error, interval timer, console RL02, console transmit done
		   and receive -, the highest an internal one at IPL 1D */
		5'd4:	mc_frame = { 2'b00, halt_pend, 1'b0, 1'b1, intrq18,
			    STX_INT_I, tx_intreq, rx_intreq, 2'b00, 1'b1, 4'hD,
			    16'h0000 };
		5'd9:	mc_frame = mc_viba;	/* VIBASAV */
		/* ESASAV, ISASAV, CPC: the instruction */
		5'd10, 5'd11, 5'd12:	mc_frame = mc_pc;
		/* MSTAT1: destination I-buffer (fetch) or E-box, cycle CP
		   write (D) or CP read (E) */
		5'd13:	mc_frame = { mc_ifetch ? 2'b11 : 2'b10,
			    mc_we ? 4'hD : 4'hE, 26'd0 };
		5'd14:	mc_frame = IO_MSTAT2_I;
		5'd15:	mc_frame = mdecc_rd;
		5'd16:	mc_frame = { 19'b0, merg[9:6], ipr_mapen, 2'b0, merg[5:0] };
		5'd17:	mc_frame = 32'd3;	/* CSHCTL: both caches on */
		5'd18:	mc_frame = IO_MEAR_I;
		5'd20, 5'd21:	mc_frame = 32'hFFFFFFFF;	/* FBXERR, CSES */
		default: mc_frame = 32'd0;
		endcase

	always @(posedge clk)
		if ((ipr_write || state == `WRITEIPR) &&
		    ipr_regaddr == `IPR_MCFRAME)
			mc_idx <= ipr_regwdata[4:0];
	always @(posedge clk)
		if (rst)
			swint <= 16'd0;		/* initialization: none pending */
		else if ((ipr_write || state == `WRITEIPR) &&
		    (ipr_regaddr == `IPR_SISR))	// listen to IPR writes
			swint <= { ipr_regwdata[15:1], 1'b0 };

//reg lastintrq;
//always @(posedge clk) begin
//	if (lastintrq != intrq18)
//$fdisplay(32'h80000002, "INTRQ changed: last %x intr %x\n", lastintrq, intrq18);
//	lastintrq <= intrq18;
//end

	intrpt intrpt(
		.intl({ hwint, swint }),
		.ipl(psl_ipl),
		.intrq(intrq),
		.intlvl(intlvl)
	);

//reg intrqplain;
//always @(posedge clk) begin
//	if (intrqplain != intrq)
//$fdisplay(32'h80000002, "INTRQ plain: plain %x intr %x ipl %x\n", intrqplain, intrq, psl_ipl);
//	intrqplain <= intrq;
//end

//always @(posedge clk)
//if (curpc == 32'h0002B009 && state == `S_FETCH)
//$fdisplay(32'h80000002, "0002B009: r1 %x", general_reg[1]);

	/*
	 * The interval clock.
	 */
	wire	wrnicr, wriccs, wrtodr;
	wire	con_rebooting;		/* the console reboots (CRBT) */
	assign wrnicr = (ipr_write || state == `WRITEIPR) &&
	    (ipr_regaddr == `IPR_NICR);
	assign wriccs = (ipr_write || state == `WRITEIPR) &&
	    (ipr_regaddr == `IPR_ICCS);
	assign CSL_TODR_O = todr;
	assign wrtodr = (ipr_write || state == `WRITEIPR) &&
	    (ipr_regaddr == `IPR_TODR);

	intclk intclk(
		.clk(clk),
		.rst(rst),
		.intrq(intrq18),

		.icr(icr),
		.todr(todr),
		.wrnicr(wrnicr),
		.wriccs(wriccs),
		.wrtodr(wrtodr),
		.todr_ld(TODR_LD_I),
		.todr_in(TODR_I),
		.todr_hold(con_rebooting),
		.iprdb(ipr_regwdata),

		.err_o(iccs_err),
		.int_o(iccs_int),
		.ie_o(iccs_ie),
		.run_o(iccs_run)

	);

	/*
	 * The console registers RXCS, RXDB, TXCS and TXDB, the VAX 8600's
	 * (cons86.v): the console terminal's serial line (tto_tx, tti_rx), and
	 * the logical console. While halted the console monitor uses them as
	 * the terminal's line alone. RXDB is read when MFPR's microcode step
	 * takes the register (left operand ipr_val), or by the monitor.
	 */
	reg tx_intack, rx_intack;
	/* the console RL02's interrupt taken (PSL<13> written, the microcode's
	   intrq_14_2): vax_stx.v clears its request */
	reg stx_intack;
	/* cleared at power-up and by initialization too: one left set would
	   take every request away (MTPR to IPL writes only PSL<20:16>) */
	initial { tx_intack, rx_intack, stx_intack } = 3'b000;
	assign STX_IACK_O = stx_intack;
	wire con_rxdb_rd = halted ?
	    ipr_greg_read && CON_ADR_I[6:0] == `IPR_RXDB :
	    ipr_rd && ipr_regaddr == `IPR_RXDB;

	cons86 #(
		.REBOOT_CLKS(CRBT_CLKS)
	) cons86 (
		.clk(clk),
		.rst(rst),
		.con(halted),

		.adr(ipr_regaddr),
		.wdata(ipr_regwdata),
		.we(ipr_write || state == `WRITEIPR),
		.rxdb_rd(con_rxdb_rd),

		.rxcs(con_rxcs),
		.rxdb(con_rxdb),
		.txcs(con_txcs),

		.tx_intack(tx_intack),
		.rx_intack(rx_intack),
		.tx_intreq(tx_intreq),
		.rx_intreq(rx_intreq),

		.boot(con_boot),
		.reboot(con_reboot),
		.rebooting(con_rebooting),

		.csl(CSL_ON),
		.csl_hold(CSL_HOLD_I),
		.csl_chr(CSL_CHR_O),
		.csl_chrdy(CSL_CHRDY_O),
		.csl_chtake(CSL_CHTAKE_I),
		.csl_out(CSL_CHR_I),
		.csl_outwr(CSL_CHWR_I),
		.csl_outidle(CSL_CHIDLE_O),
		.csl_txdb(CSL_TXDB_O),
		.csl_txm(CSL_TXM_O),
		.csl_txev(CSL_TXEV_O),
		.csl_txdev(CSL_TXDEV_O),
		.csl_txid(CSL_TXID_I),
		.csl_txset(CSL_TXSET_I),
		.csl_dtr(CSL_DTR_O),
		.csl_rxfull(CSL_RXFULL_O),
		.csl_rxev(CSL_RXEV_O),
		.csl_rx(CSL_RX_I),
		.csl_rxset(CSL_RXSET_I),
		.csl_crbt(CSL_CRBT_O),

		.tto_tx(tto_tx),
		.tto_hold(tto_hold),
		.tti_rx(tti_rx)
	);

	/*
	 * A memory access ended in a translation fault (access-control
	 * violation or translation not valid). Normally: restore the state
	 * of the start of the instruction and dispatch through microcode
	 * entry 4. While an exception frame is being pushed: on the kernel
	 * stack this is a kernel-stack-not-valid abort (entry 5), on the
	 * interrupt stack the processor halts (SRM 5.6, Initiate Exception,
	 * notes 5 and 6). In an instruction that saves its progress with
	 * PSL<FPD>, its save routine runs first.
	 */
	/*
	 * A reference the MBox could not complete (instruction stream or
	 * data, read or write): the 8600's machine check (SCB 04), taken like
	 * a fault, with the PC and the PSL as at the start of the instruction
	 * and the registers its specifiers changed put back - the error
	 * handling microcode rolls the instruction back (Fault Isolation
	 * Manual M-03, M-04; the register log, see ibox_dirty); the frame
	 * says which reference failed. One while an exception or interrupt is
	 * being initiated, or while EHSR<05> says the VMS machine check
	 * handler has not finished with the last one, halts the processor
	 * with code 5, "non-E-box double error" (DEC STD 032 table B-24).
	 */
	task mchkfault;
		begin
			pf_flush = 1'b1;
			if (mc_hang) begin
				/* nothing answered the reference at all */
				haltpos <= `HALT_MCHECK;
				state <= `S_HALT;
			end else if (doing_intr) begin
				haltpos <= 8'h05;
				state <= `S_HALT;
			end else if (ehsr[5]) begin
				/* VMS entered: the machine check handler has not
				   finished with the last one (Fault Isolation Manual,
				   EHSR<05>); halt 5 with the instruction put back */
				xhalt <= 1;
				xhaltcode <= 8'h05;
				xrestore <= 1;
				state <= `XFAULT;
			end else begin
				mc_tog <= ~mc_tog;	/* EHSR: vector 8, VMS entered */
				xentry <= 12'd1;
				xrestore <= 1;
				xmc_rlog <= 1;	/* only the I-box's changes back */
				state <= `XFAULT;
			end
			ivalid <= 0;	/* an instruction fetch got no data */
		end
	endtask

	task mmfault;
		begin
			pf_flush = 1'b1;
			cpu_stb <= 0;
			cpu_write <= 0;
			cpu_pmem <= 0;
			cpu_wint <= 0;
			cpu_probe <= 0;
			cpu_xpush <= 0;
			if (cpu_xpush && psl_is) begin
				state <= `S_HALT;
				haltpos <= `HALT_ISNV;
			end else begin
				state <= `XFAULT;
				if (cpu_xpush) begin
					xentry <= 12'd5;
					xrestore <= 0;
				end else if (fpd_active) begin
					xentry <= fpd_vec;
					xrestore <= 0;
				end else begin
					xentry <= 12'd4;
					xrestore <= 1;
				end
			end
		end
	endtask

	/*
	 * Compatibility mode: a word reference to an odd address is the odd
	 * address abort (ARM 9, type code 6). It is taken before the
	 * reference is made, as a fault: the registers, PC and PSL as at the
	 * start of the instruction.
	 */
	task cmodd;
		begin
			cpu_stb <= 0;
			cpu_write <= 0;
			cpu_pmem <= 0;
			cpu_wint <= 0;
			cpu_probe <= 0;
			cpu_xpush <= 0;
			cm_code <= 3'd6;
			xentry <= `XE_CMODE;
			xrestore <= 1;
			state <= `XFAULT;
		end
	endtask
	wire		cm_odd = cm_inst && cpu_size == `O_WORD && cpu_addr[0];

	/*
	 * The byte at PC taken from the instruction buffer (S_FETCH, ASETUP,
	 * ARG_GETBWL): if it was the last byte of the buffer's longword and
	 * the prefetched longword is the next one, that becomes the buffer
	 * in the same clock, as it does when a displacement runs into it -
	 * the next byte is there without an S_FILLUP and a second try.
	 */
	wire		ib_next = curpc[1:0] == 2'b11 && pf_valid;
	task ibstep;
		begin
			curpc <= pc_plus_1;
			if (ib_next) begin
				inslword <= pf_word;
				itag <= pf_tag;
				pf_take = 1'b1;
			end
		end
	endtask

	/*
	 * The opcode at PC taken (S_FETCH, ENDINST, S_FILLUP): PC past it, and
	 * the longword it was in is the instruction buffer: that already, the
	 * prefetched one (w_pf), or a branch's target (f_bt).
	 */
	task opstep;
		begin
			if (isvalid)
				ibstep;
			else begin
				curpc <= pc_plus_1;
				if (w_pf) begin
					inslword <= pf_word;
					itag <= pf_tag;
					ivalid <= 1;
					pf_take = 1'b1;
				end else begin
					inslword <= bt_word;
					itag <= bt_tag;
					ivalid <= 1;
					bt_take = 1'b1;
					pf_newtag = 1'b1;
					/* the stream left the prefetched longword;
					   the one after the target's next (pf_bt) */
					pf_flush = 1'b1;
				end
			end
		end
	endtask

	/*
	 * ENDINST writes a register operand back in its own clock (ewb_we):
	 * the first (writeback) or, that one done, the second (writeback2),
	 * as S_WREG would have, byte and word into the register's low bits
	 * (cur_reg_val, as before), 16 bits in compatibility mode. If nothing
	 * is left to do (no second write back, no trap, no interrupt), the
	 * instruction ends in that clock as well.
	 */
	wire		ewb_ok = state == `ENDINST && !(resopflt | mcheck) &&
			    !anyfault;
	wire		ewb_0 = ewb_ok && writeback && argp_isreg[0];
	wire		ewb_1 = ewb_ok && !writeback && writeback2 &&
			    argp_isreg[1];
	assign		ewb_we = ewb_0 || ewb_1;
	assign		ewb_num = ewb_0 ? argp_regnum[0] : argp_regnum[1];
	wire [1:0]	ewb_size = ewb_0 ? argp_size[0] : argp_size[1];
	wire [31:0]	ewb_src = ewb_0 ? argd[0] : argd[1];
	reg [31:0]	ewb_m;
	always @*
		case (ewb_size)
		`O_BYTE: ewb_m = { cur_reg_val[31:8], ewb_src[7:0] };
		`O_WORD: ewb_m = { cur_reg_val[31:16], ewb_src[15:0] };
		default: ewb_m = ewb_src;
		endcase
	assign		ewb_val = cm_inst ? { 16'b0, ewb_m[15:0] } : ewb_m;
	/* after the first: the second, or a trap or an interrupt to take */
	wire		ewb_more0 = writeback2 || argp_size[0] == `O_QUAD ||
			    trapreq || intrq;
	wire		ewb_more1 = trapreq || intrq;
	/*
	 * ENDINST starts the next instruction itself (e_merge), doing what
	 * S_FETCH would in the next clock, when this one ends in this clock -
	 * no write back left but a register's, which is written now, no
	 * fault, trap or interrupt to take - without writing the PC (the
	 * next opcode is then in the instruction buffer if isvalid), and
	 * nothing S_FETCH must look at first: a console halt, single step,
	 * a trace fault (PSL<TP>), compatibility mode. oldpsl takes the PSL
	 * as ENDINST leaves it (e_oldpsl: the condition codes it sets now,
	 * PSL<FPD> cleared), and the shadow copy of the registers the
	 * register write back (gshadow).
	 */
	wire		e_pcw = (writeback && argp_isreg[0] &&
			    argp_regnum[0] == `REG_PC) ||
			    (!writeback && writeback2 && argp_isreg[1] &&
			    argp_regnum[1] == `REG_PC);
	wire		e_end = writeback ? (argp_isreg[0] && !ewb_more0) :
			    writeback2 ? (argp_isreg[1] && !ewb_more1) :
			    (!trapreq && !intrq);
	assign		e_merge = state == `ENDINST && !resopflt && !mcheck &&
			    e_end && !e_pcw && (isvalid || w_pf || f_bt) &&
			    !halt_pend && !step &&
			    !psl_tp && !psl_cm && !cm_inst && !doing_intr &&
			    !(rp_we && greg_wregnum == `REG_PC);
	wire		e_n = i_setnz ? Ntmp :
			    i_setcmpnz ? argd[0][31] ^ Vtmp : psw[`PSL_N];
	wire		e_z = (i_setnz | i_setcmpnz) ? Ztmp : psw[`PSL_Z];
	wire		e_v = i_setv ? Vtmp : i_clv ? 1'b0 : psw[`PSL_V];
	wire		e_c = i_setc ? Ctmp : i_clc ? 1'b0 : psw[`PSL_C];
	assign		e_oldpsl = { psl_cm, psl_tp, 2'd0, i_fpdok ? 1'b0 : psl_fpd,
			    psl_is, cur_mod, prv_mod, 1'b0, psl_ipl, 8'b0,
			    psw[7:4], e_n, e_z, e_v, e_c };

	/* the operands of the step in ucstep_data (PREEXEC, or EXEC back to
	   back) */
	reg [31:0]	op_left, op_right;
	always @* begin
		casez (s_left)
		4'b00??: op_left = arg[s_left[1:0]];
		4'b010?: op_left = argd[s_left[0]];
		4'b011?: op_left = argp_isreg[s_left[0]] ?
		    { 2'b11, 26'b0, argp_regnum[s_left[0]] } :
			argp[s_left[0]];
		4'b1000: op_left = psl;
		4'b1001: op_left = { 16'b0, s_const };
		4'b1010: op_left = ipr_q;
		/* compatibility mode: the register's low word */
		4'b1011: op_left = cm_inst ?
		    { 16'b0, cur_reg_val[15:0] } : cur_reg_val;
		4'b1100: op_left = rmem_dat;
		4'b1101: op_left =
		    { 11'b0, intlvl, tx_intreq, rx_intreq,
		      intrq, |cur_mod, STX_INT_I, 5'b0, argp_isreg[1],
		      argp_isreg[0], Ntmp, Ztmp, Vtmp, Ctmp };
		/* <20:16>: the highest interrupt level requested,
		   <15:14>: console transmit and receive requests,
		   <13>: interrupt pending, <12>: not in kernel mode,
		   <11>: the console RL02's request (vax_stx.v),
		   <5:4>: argp1, argp0 are registers (an address can
		   have bits 31:30 set too) */
		4'b1110: op_left = s_cpa ? cpu_addr : alu_upper_res;
		4'b1111: op_left = oldpc;
		default: op_left = 0;
		endcase

		casez (s_right)
		4'b00??: op_right = arg[s_right[1:0]];
		4'b010?: op_right = argd[s_right[0]];
		4'b011?: op_right = argp_isreg[s_right[0]] ?
		    { 2'b11, 26'b0, argp_regnum[s_right[0]] } :
			argp[s_right[0]];
		4'b1000: op_right = psl;
		4'b1001: op_right = { 16'b0, s_const };
		/* compatibility mode (cmdecode.v): cmr, cmr1 the
		   register field's register and R OR 1, cmbr what a
		   branch or SOB adds to PC, cmir the instruction */
		4'b1010: op_right = { 28'b0, cm_r };
		4'b1011: op_right = { 28'b0, cm_r1 };
		4'b1100: op_right = cmd_brdisp;
		4'b1101: op_right = { 16'b0, cm_ir };
		default: op_right = 0;
		endcase
	end

	/* verilator lint_off BLKSEQ */
	always @(posedge clk) begin
		pf_flush = 1'b0;
		pf_take = 1'b0;
		pf_newtag = 1'b0;
		pf_ipr = 1'b0;
		bt_set = 1'b0;
		bt_newtag = bt_tag;
		bt_take = 1'b0;
		bt_wflush = 1'b0;
		bus_next = 1'b0;
		gov_new <= state != `S_GOV;
		gov_di <= doing_intr;
		if (gov_on && doing_intr && !gov_di)
			gov_debt <= GOV_INT;
		/* a register written beside a step: done now (see rf_we); the PC,
		   as S_WREG writes it for the microcode: the instruction stream
		   starts afresh there, and its first longword is read at once, as
		   a branch's target is (bt_tag) */
		rp_we <= 1'b0;
		if (rp_we && greg_wregnum == `REG_PC) begin
			curpc <= greg_wbval;
			ivalid <= 0;
			pf_flush = 1'b1;
			if (!bt_stb) begin
				bt_set = 1'b1;
				bt_newtag = greg_wbval[31:2];
			end
		end
		/* a reference not waited for: its address is on the bus, then its
		   strobe, as in S_WRITEMEM or S_READMEM; and when it is over, as
		   in S_WRITEMEM2 and S_READMEM2 (a step may start the next one in
		   the same clock, below) */
		if (xm_st == 2'd1 && !pfb_stb) begin
			if (xm_we && pf_valid && (cpu_addr[31:2] == pf_tag ||
			    cpu_addr[31:2] + 30'd1 == pf_tag))
				pf_flush = 1'b1;
			if (xm_we && bt_valid && (cpu_addr[31:2] == bt_tag ||
			    cpu_addr[31:2] + 30'd1 == bt_tag))
				bt_wflush = 1'b1;
			cpu_write <= xm_we;
			cpu_stb <= 1;
			xm_st <= 2'd2;
		end
		if (x_end) begin
			cpu_write <= 0;
			cpu_stb <= 0;
			cpu_pmem <= 0;
			cpu_xpush <= 0;
			xm_st <= 2'd0;
			if (!xm_we && xm_rg) begin
				greg_wbdata <= CPU_DAT_I;
				greg_wregnum <= xm_rd;
				rp_we <= 1'b1;
			end
			if (!xm_we && !xm_rg)
				rmem_dat <= CPU_DAT_I;
		end
		if (rst) begin
			/*
			 * Processor initialization, as the SRM defines it: PSL
			 * 041F0000 - kernel mode, interrupt stack, IPL 1F - and
			 * nothing of an instruction in progress.
			 * rst comes at power-up, with the OSD reset and with every
			 * program the OSD loads, which may be while a program runs
			 * and has a memory cycle in flight; that cycle is dropped
			 * here. Left standing, it would run once the reset is over
			 * (a write landing in the program just loaded), and its
			 * acknowledge would be taken for the first instruction
			 * fetch after the console starts the CPU.
			 */
			state <= `S_HALT;
			haltpos <= `HALT_RESET;
			cpu_stb <= 0;
			cpu_write <= 0;
			cpu_pmem <= 0;
			cpu_wint <= 0;
			cpu_probe <= 0;
			cpu_xpush <= 0;
			xm_st <= 2'd0;
			rp_we <= 0;
			con_ack_o_reg <= 0;
			ipr_write <= 0;
			ivalid <= 0;
			ext_op <= 0;
			arg_wd <= 2'd0;
			arg_rd <= 0;
			arg_rm <= 0;
			OA_isreg <= 0;
			IA <= 0;
			spec_idx <= 0;
			doing_intr <= 0;
			resopflt <= 0;
			xhalt <= 0;
			writeback <= 0;
			writeback2 <= 0;
			fpd_active <= 0;
			delay_halt <= 0;
			psl_tp <= 0;
			psl_cm <= 0;
			cm_inst <= 0;
			psl_fpd <= 0;
			psl_is <= 1;
			cur_mod <= 2'd0;
			prv_mod <= 2'd0;
			psl_ipl <= 5'h1f;
			psw <= 8'd0;
			{ tx_intack, rx_intack, stx_intack } <= 3'b000;
			gov_on <= SPEED_I;
			gov_cm <= 0;
			gov_debt <= 11'd0;
		end else
		case (state)
		`S_HALT: begin
			pf_flush = 1'b1;
			manhalt <= 1;
			cm_inst <= 0;
			if (cont) begin
				state <= `S_FETCH;
				ivalid <= 0;
				resopflt <= 0;
				doing_intr <= 0;	/* a halt can come from microcode */
				ext_op <= 0;
				writeback <= 0;
				writeback2 <= 0;
				fpd_active <= 0;
			end
			if (CON_STB_I == 0)
				con_ack_o_reg <= 0;

			ipr_write <= 0;
			if (ipr_greg_read) begin
				con_dat_o_reg <= ipr_val;
				con_ack_o_reg <= 1;
			end else if (ipr_greg_write) begin
				ipr_write <= 1;
				con_ack_o_reg <= 1;
			end else if (ref_greg_read) begin
				casez (CON_ADR_I[4:0])
				5'h1f: con_dat_o_reg <= psl;
				5'h1e: con_dat_o_reg <= oldpc;
				5'h1d: con_dat_o_reg <=
				    { 23'b0, resopflt, haltpos };
				5'h1c: con_dat_o_reg <= inslword;
				5'h1b: con_dat_o_reg <= { itag, 1'b0, ivalid };
				5'b1100?: con_dat_o_reg <= argp[CON_ADR_I[0]];
				5'h14: con_dat_o_reg <= argd[0];
				5'b100??: con_dat_o_reg <= arg[CON_ADR_I[1:0]];
				5'h0?: con_dat_o_reg <= cur_reg_val;
				default: con_dat_o_reg <= 0;
				endcase
				con_ack_o_reg <= 1;
			end else if (ref_greg_write && CON_ADR_I[4]) begin
				/* the PSL (the 8600's DEPOSIT PSL); the stack
				   pointers stay where they are */
				if (CON_ADR_I[3:0] == 4'hF) begin
					{ psl_cm, psl_tp } <= CON_DAT_I[31:30];
					psl_fpd <= CON_DAT_I[27];
					psl_is <= CON_DAT_I[26];
					cur_mod <= CON_DAT_I[25:24];
					prv_mod <= CON_DAT_I[23:22];
					psl_ipl <= CON_DAT_I[20:16];
					psw <= CON_DAT_I[7:0];
				end
				con_ack_o_reg <= 1;
			end else if (ref_greg_write) begin
				greg_wregnum <= CON_ADR_I[3:0];
				greg_wbdata <= CON_DAT_I;
				con_ack_o_reg <= 1;
				state <= `S_WREG;
				wregstate <= `WREG_HALT;
			end
		end

		/* get next instruction from input stream */
		`S_FETCH: begin
			manhalt <= 0;
			gov_cm <= 0;
			if (CPU_ACK_I)
				cpu_stb <= 0;
			if (ext_op) begin
				/*
				 * The second byte of a two-byte opcode: the
				 * instruction has started at the FD byte (oldpc,
				 * oldpsl and TP are set).
				 */
				if (isvalid) begin
					cur_inst <= cur_byte;
					ibstep;
					state <= gov_on ? `S_GOV : `S_DECODE;
				end else begin
					state <= `S_FILLUP;
					fupstate <= `FUP_FETCH;
				end
			end else if (halt_pend) begin
				state <= `S_HALT;
				haltpos <= `HALT_CONSOLE;
			end else if (step && delay_halt) begin
				state <= `S_HALT;
				delay_halt <= 0;
				haltpos <= `HALT_STEP;
			end else if (psl_tp) begin
				/*
				 * Trace fault (SRM 5.x, SCB 28) before the next
				 * instruction is fetched: TP is cleared first, so
				 * the saved PSL has it clear; the saved PC is that of
				 * the instruction. Traps and interrupts have already
				 * been looked at (ENDINST), so they come first.
				 */
				psl_tp <= 0;
				doing_intr <= 1;
				scounter <= 12'd10;
				state <= `PREEXEC;
			end else if (psl_cm && gov_on && !gov_cm) begin
				/* a VAX 8600's speed: the wait first */
				gov_cm <= 1;
				state <= `S_GOV;
			end else if (psl_cm) begin
				/*
				 * A compatibility mode instruction: its word at
				 * PC, read as data (an odd PC is the odd address
				 * abort, S_READMEM). TP <- T as in VAX mode.
				 */
				cm_inst <= 1;
				oldpc <= curpc;
				oldpsl <= psl;
				psl_tp <= psw[`PSL_T];
				cpu_addr <= curpc;
				cpu_size <= `O_WORD;
				cm_step <= `CMS_IR;
				rmemstate <= `RMEM_CM;
				state <= `S_READMEM;
			end else if (isvalid || f_bt || w_pf) begin
if (debug) $fdisplay(32'h80000002, "FETCH: pc %x curbyte %x inslword %x pc+1 %x\r", curpc, cur_byte, inslword, pc_plus_1);
				/* put insbyte in decode reg */
				cur_inst <= f_byte;
				oldpc <= curpc;
				oldpsl <= psl;
				opstep;
				/* FD: a two-byte opcode, its second byte next */
				if (f_byte == 8'hFD)
					ext_op <= 1;
				else
					state <= gov_on ? `S_GOV : `S_DECODE;
				/* the instruction starts: TP <- T */
				psl_tp <= psw[`PSL_T];
			end else begin
				oldpc <= curpc;	/* for a fault on the opcode fetch */
				oldpsl <= psl;
				bus_next = 1'b1;
				state <= `S_FILLUP;
				fupstate <= `FUP_FETCH;
			end
		end

		/*
		 * A VAX 8600's speed (gov_on): what this instruction takes
		 * longer there, and what is still owed, is waited for.
		 */
		`S_GOV: begin
			gov_debt <= gov_sum[10:1] == 10'd0 ? 11'd0 :
			    gov_sum - 11'd2;
			if (gov_sum < 11'd4)
				state <= gov_cm ? `S_FETCH : `S_DECODE;
		end

		/*
		 * Instruction directives are available. Fetch argument
		 * directives if necessary.
		 */
		`S_DECODE: begin
if (debug) $fdisplay(32'h80000002, "S_DECODE: i_hasargs %d i_emul %d pc %x\r", i_hasargs, i_emul, curpc);
			acounter <= i_argoff;
			scounter <= i_stepoff;
			if (br_go) begin
				/* a branch: done here (see br_op). The buffer moves
				   on if the bytes taken ran into the prefetched
				   longword */
				oldpc <= br_take ? br_tgt :
				    curpc + { 30'd0, br_w, ~br_w };
				oldpsl <= psl;
				if (br_take) begin
					curpc <= br_tgt;
					bus_next = 1'b1;
					state <= `S_FILLUP;
					fupstate <= `FUP_FETCH;
				end else begin
					curpc <= curpc + { 30'd0, br_w, ~br_w } +
					    { 31'd0, br_next };
					state <= `S_FETCH;
					if (br_next) begin
						cur_inst <= br_nbyte;
						if (br_nbyte == 8'hFD)
							ext_op <= 1;
						else
							state <= gov_on ? `S_GOV :
							    `S_DECODE;
					end
					if (br_pf && (br_noff[2] || (br_next &&
					    br_noff[1:0] == 2'b11))) begin
						/* (the next byte's longword) */
						inslword <= pf_word;
						itag <= pf_tag;
						ivalid <= 1;
						pf_take = 1'b1;
					end
				end
			end else if (br_load) begin
				inslword <= pf_word;
				itag <= pf_tag;
				ivalid <= 1;
				pf_take = 1'b1;
			end else if (i_dohalt) begin
				if (cur_inst == 8'h00 && !ext_op && cur_mod == 2'd0) begin
					/* HALT in kernel mode; PC is past it */
					state <= `S_HALT;
					haltpos <= `HALT_KERNEL;
				end else begin
					/*
					 * HALT outside kernel mode (a privileged
					 * instruction), or an opcode this CPU does not
					 * have: reserved instruction fault, PC at the
					 * opcode (SRM 5.4).
					 */
					state <= `XFAULT;
					xentry <= 12'd7;
					xrestore <= 1;
				end
			end else if (psl_fpd) begin
				/*
				 * The instruction was stopped part way with its
				 * state in R0-R5: no operand decode, go to its
				 * resume entry (the step after its first one). Any
				 * other instruction: reserved instruction fault.
				 */
				state <= `PREEXEC;
				if (i_fpdok)
					scounter <= i_stepoff + 12'd1;
				else begin
					/*
					 * reserved instruction fault, PC at the
					 * opcode (one or two bytes back), TP cleared
					 */
					state <= `XFAULT;
					xentry <= 12'd7;
					xrestore <= 1;
				end
			end else if (i_hasargs == 0)
				state <= `S_HALT;
			else
				state <= `ASETUP;
		end

		/*
		 * Argument "loop".  acounter updated, argument directives
		 * available.
		 */
		`ASETUP: begin
if (debug) $fdisplay(32'h80000002, "ASETUP: a_argcode %x a_emul %d cur_byte %x a_arg %x IA %x acounter %d\r", a_argcode, a_emul, cur_byte, a_arg, IA, acounter);
if (debug) $fdisplay(32'h80000002, "ASETUPx: isvalid %x curpc %x inslword %x\r", isvalid, curpc, inslword);
			arg_rdbmsk <=
			    { {2{&cur_mux[6:5]}}, cur_mux[6], |cur_mux[6:5]};
			cur_reg_num_save <= cur_mux[3:0];
			getbwl_OA <= 0;
			bcnt <= 1;
			if ((a_emul || isvalid) && cur_mux[7:4] != 4'b0100)
				acounter <= acounter + 1;
			state <= `ARG_GETBWL;
			if (a_emul | isvalid) begin
				if (a_emul == 0)
					ibstep;
				curarg <= cur_mux;
				if (a_emul == 0 && resad_spec) begin
					/* reserved addressing mode fault: PC
					   and registers back to the start */
					state <= `XFAULT;
					xentry <= 12'd8;
					xrestore <= 1;
				end else if (a_quick) begin
					/* a literal or register operand, all of
					   it now (see a_quick) */
					if (arg_aR) begin
						if (a_rargno[2])
							argd[a_rargno[0]] <= q_val;
						else
							arg[a_rargno[1:0]] <= q_val;
					end
					if (arg_aW) begin
						if (a_wargno == 0) begin
							argp[0] <= OA;
							argp_isreg[0]  <= 1'b1;
							argp_regnum[0] <= cur_mux[3:0];
							argp_size[0] <= a_argsz;
							argp_ebox[0] <= a_emul;
							argp[1] <= OAu;
							argp_isreg[1] <= 1'b1;
							argp_regnum[1] <= cur_mux[3:0] + 4'd1;
							argp_size[1] <= a_argsz;
							argp_ebox[1] <= a_emul;
						end
						if (a_wargno == 1) begin
							argp[1] <= OA;
							argp_isreg[1] <= 1'b1;
							argp_regnum[1] <= cur_mux[3:0];
							argp_size[1] <= a_argsz;
							argp_ebox[1] <= a_emul;
						end
					end
					if (a_last == 0)
						state <= `ASETUP;
					else if (i_emul) begin
						state <= `MCODE;
						mcodectr <= 13;
						cur_reg_num_save <= `REG_SP;
					end else if (u_first) begin
						/* the first step's operands (this
						   operand's value: o_fl, o_fr) */
						alu_left <= o_fl ? o_val : op_left;
						alu_right <= o_fr ? o_val : op_right;
						scounter <= u_next;
						state <= `EXEC;
					end else
						state <= `PREEXEC;
				end else if (cur_mux[7:6] == 0) // literal
					state <= `ARG_READ;
				else if (cur_mux[7:4] == 4'b0100) begin
					/* the index times the operand size */
					IA <= a_octa ? cur_reg_val << 4 :
					    cur_reg_val << a_argsz;
					spec_idx <= 1;
if (debug) $fdisplay(32'h80000002, "ASETUP2: cur_reg_val %x a_argsz %x\r", cur_reg_val, a_argsz);
					state <= `ASETUP;
				end else if (cur_mux[7:4] == 4'b0101) begin
					OA_isreg <= 1;
					OA_regnum <= cur_mux[3:0];
			//		state <= `ARGEND;
					state <= `ARG_READ;
				end
			end else begin
				state <= `S_FILLUP;
				fupstate <= `FUP_ASETUP;
			end
		end

		`ARG_GETBWL: begin
if (debug)$fdisplay(32'h80000002, "ARG_GETBWL: pc %x arg_rdbmsk %x bcnt %x argsh %x\r",
	curpc, arg_rdbmsk, bcnt, arg_sh);
			if (arg_adec)
				getbwl_OA <= { 27'h7ffffff, neg_arg_size };
			if (arg_adec)
				arg_radd <= { 1'b1, neg_arg_size };
			if (arg_ainc)
				arg_radd <= { 1'b0, pos_arg_size };
			if (arg_aincd)
				arg_radd <= 6'd4;
			if (d_wait) begin
				/* (the prefetch is nearly there: d_wait) */
			end else if (g_imm) begin
				/* an immediate operand: the bytes at PC */
				OP <= disp_win[31:0];
				curpc <= curpc + { 29'd0, g_n };
				if (g_next || w_pf) begin
					inslword <= pf_word;
					itag <= pf_tag;
					pf_take = 1'b1;
				end
				state <= `ARGEND;
			end else if (g_ea) begin
				/* the address at once (see g_ea); a branch's
				   target to be fetched (bt_tag) */
				if (g_bt && !bt_stb) begin
					bt_set = 1'b1;
					bt_newtag = g_addr[31:2];
				end
				if (g_done) begin
					OP <= g_addr;
					OA <= g_addr;
					state <= `ARGEND;
				end else if (q_rd) begin
					/* its read at once (see q_rd) */
					indir_OA <= g_addr;
					OA <= g_addr;
					cpu_addr <= g_addr;
					cpu_size <= a_argsz;
					cpu_wint <= arg_aW;
					rmemstate <= `RMEM_ARG_READ;
					rd_ebox <= a_emul;
					arg_rd <= 1;
					bus_next = 1'b1;
					state <= `S_READMEM;
				end else begin
					indir_OA <= g_addr;
					state <= `ARG_READ;
				end
				if (g_disp) begin
					getbwl_OA <= disp_val;
					curpc <= curpc + { 29'd0, disp_n };
					if (disp_next || w_pf) begin
						inslword <= pf_word;
						itag <= pf_tag;
						pf_take = 1'b1;
					end
				end
				if (g_abs) begin
					curpc <= curpc + 32'd4;
					if (g_next || w_pf) begin
						inslword <= pf_word;
						itag <= pf_tag;
						pf_take = 1'b1;
					end
				end
			end else if (disp_ok) begin
				/* the whole displacement at once */
				getbwl_OA <= disp_val;
				curpc <= curpc + { 29'd0, disp_n };
				if (disp_next || w_pf) begin
					/* it ran into the prefetched longword
					   (or is in it): that is the
					   instruction buffer now */
					inslword <= pf_word;
					itag <= pf_tag;
					pf_take = 1'b1;
				end
				state <= `ARG_ADDTO;
			end else if (arg_sh[0]) begin
				if (arg_rdbmsk[0]) begin
if (debug)$fdisplay(32'h80000002, "ARG_GETBWL2: isvalid %x getbwl_OA %x cur_byte %x\r", isvalid, getbwl_OA, cur_byte);
					if (isvalid) begin
						getbwl_OA <= { cur_byte, getbwl_OA[31:8] };
						ibstep;
					end else begin
						state <= `S_FILLUP;
						fupstate <= `FUP_ARG_GETBWL;
					end
				end else begin
					getbwl_OA <= { {8{getbwl_OA[31]}}, getbwl_OA[31:8] };
				end
				if ((arg_rdbmsk[0] & isvalid) ||
				    arg_rdbmsk[0] == 0) begin
					arg_rdbmsk <= { 1'b0, arg_rdbmsk[3:1] };
					bcnt <= { bcnt[2:0], 1'b0 };
					if (bcnt[3])
						state <= `ARG_ADDTO;
				end
			end else if (arg_adec | arg_ainc | arg_aincd) begin
				/*
				 * -(Rn), (Rn)+, @(Rn)+: the register's update
				 * now, what ARG_ADDTO would do (the address is
				 * Rn, or Rn minus the size), and S_WREG ends the
				 * operand when it is not deferred.
				 */
				arg_indir_loop <= 0;
				addto_OA <= cur_reg_val +
				    (arg_adec ? { 27'h7ffffff, neg_arg_size } : 32'd0);
				greg_wbdata <= cur_reg_val +
				    { {26{q_radd[5]}}, q_radd };
				greg_wregnum <= cur_reg_num_save;
				wreg_emul <= a_emul;
				wregstate <= `WREG_ARG_INDIR;
				state <= `S_WREG;
			end else
				state <= `ARG_ADDTO;
		end

		`ARG_ADDTO: begin
if (debug)$fdisplay(32'h80000002, "ARG_ADDTO: getbwl_OA %x cur_reg_val %x cur_reg_num_save %d\r", getbwl_OA, cur_reg_val, cur_reg_num_save);
			arg_indir_loop <= 0;
			addto_OA <= getbwl_OA + cur_reg_val;
			wregstate <= `WREG_ARG_INDIR;
			if (arg_adec|arg_ainc|arg_aincd) begin
				greg_wbdata <= cur_reg_val +
				    { {26{arg_radd[5]}}, arg_radd };
				greg_wregnum <= cur_reg_num_save;
				wreg_emul <= a_emul;
				state <= `S_WREG;
			end else
				state <= `ARG_INDIR;
		end

		`ARG_INDIR: begin
if (debug)$fdisplay(32'h80000002, "ARG_INDIR: addto_OA %x indir %d", addto_OA, arg_indir);
			arg_indir_loop <= 1;
			indir_OA <= addto_OA;
			rmemstate <= `RMEM_ARG_INDIR;
			cpu_addr <= addto_OA;
			cpu_size <= `O_LONG;
			state <= `ARG_READ;
			if (arg_indir && arg_indir_loop == 0) begin
				bus_next = 1'b1;
				state <= `S_READMEM;
			end else begin
				if (arg_indir)
					indir_OA <= rmem_dat;
				if (q_ad) begin
					/* an address or write operand: done */
					OP <= arg_indir ? rmem_dat : addto_OA;
					OA <= arg_indir ? rmem_dat : addto_OA;
					state <= `ARGEND;
				end
				if (q_rd) begin
					/* the operand's read at once (see q_rd),
					   at the pointer just read or the
					   address worked out */
					OA <= arg_indir ? rmem_dat : addto_OA;
					cpu_addr <= arg_indir ? rmem_dat : addto_OA;
					cpu_size <= a_argsz;
					cpu_wint <= arg_aW;
					rmemstate <= `RMEM_ARG_READ;
					rd_ebox <= a_emul;
					arg_rd <= 1;
					bus_next = 1'b1;
					state <= `S_READMEM;
				end
			end
		end

		`ARG_READ: begin
if (debug)$fdisplay(32'h80000002, "ARG_READ: OA %x IA %x cur_byte %x curarg %x wd %d rd %d", OA, IA, cur_byte, curarg, arg_wd, arg_rd);
if (debug)$fdisplay(32'h80000002, "ARG_READ2: arg_read_add %x indir_OA %x lit %d R %d reg %d", arg_read_add, indir_OA, arg_lit, arg_aR, arg_reg);
			state <= `ARGEND;
			if (arg_wd == 2'd0 && !arg_rd)
				OA <= arg_read_add;
			if (arg_wd == 2'd1 && !arg_rd)
				OAu <= arg_read_add;
			if (arg_lit && arg_aR) begin
				OP <= { 24'b0, curarg};
				OPu <= 0;
				OP2 <= 0;
				OP3 <= 0;
			end else if (arg_reg && arg_aR) begin
				/* register mode: Rn, Rn+1, ... */
				case (arg_wd)
				2'd0: OP <= cur_reg_val;
				2'd1: OPu <= cur_reg_val;
				2'd2: OP2 <= cur_reg_val;
				default: OP3 <= cur_reg_val;
				endcase
				cur_reg_num_save <= cur_reg_num_save +1;
				if (arg_wd != arg_last_wd) begin
					arg_wd <= arg_wd + 2'd1;
					state <= `ARG_READ;
				end
			end else if (arg_aR) begin
				/*
				 * memory: the longwords one after the other. A
				 * modify operand is read with write intent - only
				 * the reads: this state comes back to take each
				 * longword read, and write intent left standing
				 * then went with the next reference, an instruction
				 * fetch on a read-only page of a program's text
				 * among them (a spurious access-control violation).
				 */
				cpu_size <= a_argsz;
				rmemstate <= `RMEM_ARG_READ;
				rd_ebox <= a_emul;
				if (!arg_rd) begin
					cpu_addr <= arg_read_add;
					cpu_wint <= arg_aW;
					arg_rd <= 1;
					bus_next = 1'b1;
					state <= `S_READMEM;
				end else begin
					case (arg_wd)
					2'd0: OP <= rmem_dat;
					2'd1: OPu <= rmem_dat;
					2'd2: OP2 <= rmem_dat;
					default: OP3 <= rmem_dat;
					endcase
					if (arg_wd != arg_last_wd) begin
						arg_wd <= arg_wd + 2'd1;
						cpu_addr <= arg_read_add + 32'd4;
						cpu_wint <= arg_aW;
						if (arg_wd == 2'd0)
							OAu <= arg_read_add + 32'd4;
						bus_next = 1'b1;
						state <= `S_READMEM;
					end
				end
			end else begin
				/* address or write operand: its address (of both
				   longwords of a quadword) */
				if (arg_wd == 2'd0)
					OP <= arg_read_add;
				else
					OPu <= arg_read_add;
				if (a_argsz == `O_QUAD && !a_octa && arg_wd == 2'd0) begin
					arg_wd <= 2'd1;
					state <= `ARG_READ; // OAu set
				end
			end
		end

		/*
		 * Store the argument results in their next slot.
		 */
		`ARGEND: begin
if (debug) $fdisplay(32'h80000002, "ARGEND: OP %x OPu %x OA %x arg_rv %x acounter %d isreg %d regnum %d \r", OP, OPu, OA, arg_rv, acounter, OA_isreg, OA_regnum);
if (debug) $fdisplay(32'h80000002, "ARGEND: a_rargno %d a_wargno %d arg_aR %d arg_aA %d arg_aW %d\r\n", a_rargno, a_wargno, arg_aR, arg_aA, arg_aW);
			if (arg_aR|arg_aA) begin
				/* a floating operand goes to the FPU (fpu_ld) */
				if (!(a_fpu && arg_aR)) begin
					if (a_rargno[2])
						argd[a_rargno[0]] <= arg_rv;
					else
						arg[a_rargno[1:0]] <= arg_rv;
					if (a_argsz == `O_QUAD && !(a_octa && arg_aA))
						arg[a_rargno[1:0]+1] <= OPu;
					/* an octaword: arg[0..3] */
					if (a_octa && arg_aR) begin
						arg[a_rargno[1:0]+2] <= OP2;
						arg[a_rargno[1:0]+3] <= OP3;
					end
				end
			end

			if (arg_aW) begin
				if (a_wargno == 0) begin
					argp[0] <= OA;
					argp_isreg[0]  <= OA_isreg;
					argp_regnum[0] <= OA_regnum;
					argp_size[0] <= a_argsz;
					argp_ebox[0] <= a_emul;
					argp[1] <= OAu;
					argp_isreg[1] <= OA_isreg;
					argp_regnum[1] <= OA_regnum + 1;
					argp_size[1] <= a_argsz;
					argp_ebox[1] <= a_emul;
				end
				if (a_wargno == 1) begin
					argp[1] <= OA;
					argp_isreg[1] <= OA_isreg;
					argp_regnum[1] <= OA_regnum;
					argp_size[1] <= a_argsz;
					argp_ebox[1] <= a_emul;
				end
			end
			if (a_last == 0)
				state <= `ASETUP;
			else if (i_emul) begin
				state <= `MCODE;
				mcodectr <= 13;
				cur_reg_num_save <= `REG_SP;
			end else if (u_first) begin
				/* the first step's operands (see u_first) */
				alu_left <= o_fl ? o_val : op_left;
				alu_right <= o_fr ? o_val : op_right;
				scounter <= u_next;
				state <= `EXEC;
			end else /* if (|scounter) */ begin
				state <= `PREEXEC;
//if (cur_inst == 8'hf0) $fdisplay(32'h80000002, "INSV pos %x size %x base %x src %x pc %x\r", arg[0], arg[1], arg[2], arg[3], oldpc);
//if (cur_inst == 8'hef) $fdisplay(32'h80000002, "EXTZV pos %x size %x base %x dest %x pc %x\r", arg[0], arg[1], argp[0], argp[1], oldpc);
//if (cur_inst == 8'hed) $fdisplay(32'h80000002, "CMPZV pos %x size %x base %x dest %x pc %x\r", arg[0], arg[1], argp[0], argp[1], oldpc);
//if (cur_inst == 8'hd8) $fdisplay(32'h80000002, "ADWC arg1 %x arg2 %x psl %x dest %x pc %x\r", arg[0], arg[1], psl, argp[0], oldpc);
//if (cur_inst == 8'h7b) $fdisplay(32'h80000002, "EDIV arg1 %x arg2 %x arg3 %x psl %x", arg[0], arg[1], arg[2], psl);
//if (cur_inst == 8'h7a) $fdisplay(32'h80000002, "EMUL arg1 %x arg2 %x arg3 %x psl %x", arg[0], arg[1], arg[2], psl);
//if (cur_inst == 8'h28) $fdisplay(32'h80000002, "MOVC3 arg1 %x arg2 %x arg3 %x psl %x", arg[0], arg[1], arg[2], psl);
//if (cur_inst == 8'h28) $fdisplay(32'h80000002, "MOVC3 R8 %x", general_reg[8]);
//if (cur_inst == 8'h2c) $fdisplay(32'h80000002, "MOVC5 arg1 %x arg2 %x arg3 %x arg4 %x argd0 %x psl %x", arg[0], arg[1], arg[2], arg_rv, argd[0], psl);
//if (cur_inst == 8'h2d) $fdisplay(32'h80000002, "CMPC5 arg1 %x arg2 %x arg3 %x arg4 %x argd0 %x psl %x", arg[0], arg[1], arg[2], arg_rv, argd[0], psl);
//if (cur_inst == 8'heb) $fdisplay(32'h80000002, "FFC arg1 %x arg2 %x argp0 %x argp1 %x isreg %d psl %x", arg[0], arg[1], argp[0], arg_rv, argp_isreg[0], psl);
			end
			arg_wd <= 2'd0;
			arg_rd <= 0;
			arg_rm <= 0;
			OA_isreg <= 0;
			IA <= 0;
			spec_idx <= 0;
		end

		`PREEXEC: begin
if (debug) $fdisplay(32'h80000002, "PREEXEC: op %d sleft %d sright %d scounter %d\r", s_op, s_left, s_right, scounter);
			if (!u_pwr) begin
				alu_left <= (n_rmd && u_mload) ? CPU_DAT_I :
				    op_left;
				alu_right <= op_right;
				scounter <= u_next;
				state <= `EXEC;
			end
		end

		`EXEC: if (!x_stall) begin
if (debug & alu_ack) $fdisplay(32'h80000002, "EXEC: left %x right %x dest %d eoi %d goto %d", alu_left, alu_right, s_dest, s_eoi, s_goto);
if (debug & alu_ack) $fdisplay(32'h80000002, "wb %d iwb %d wb2 %d iwb2 %d wrok %d aluz %d alun %d AN %d AZ %d AV %d AC %d", s_wback, i_wback, s_wback2, i_wback2, wr_cond_ok, alu_zero, alu_neg, alu_neg, alu_zero, alu_ovf, alu_cry);
if (debug & alu_ack) $fdisplay(32'h80000002, "EXEC2: stb %d ack %d enable %d stepoff %d wrcond %d wipr %d res %x\r", alu_stb, alu_ack, s_enable, s_stepoff, wr_cond_ok, s_wipr, alu_res);
//if (cur_inst == 8'hf0) $fdisplay(32'h80000002, "EXECSTEP: sc %d left %x right %x res %x xres %x\r", scounter-8'h01, alu_left, alu_right, alu_res, xxres);

			case (s_dest)
			0: ;
			1: { psl_cm, psl_tp, psl_fpd, psl_is, cur_mod, prv_mod,
			     psl_ipl, tx_intack, rx_intack, stx_intack, psw } <=
			    { alu_res[31], alu_res[30], alu_res[27], alu_res[26],
			      alu_res[25:24], alu_res[23:22], alu_res[20:16],
			      alu_res[15:13], alu_res[7:0] };
			2: argd[0] <= alu_res;
			3: argd[1] <= alu_res;
			4: arg[0] <= alu_res;
			5: arg[1] <= alu_res;
			6: arg[2] <= alu_res;
			7: arg[3] <= alu_res;
			8: begin
				argp[0] <= alu_res;
				argp_regnum[0] <= alu_res[3:0];
				argp_size[0] <= `O_LONG;
				argp_isreg[0] <= &alu_res[31:30];
				argp_ebox[0] <= 1'b1;
			end
			9: begin
				argp[1] <= alu_res;
				argp_regnum[1] <= alu_res[3:0];
				argp_size[1] <= `O_LONG;
				argp_isreg[1] <= &alu_res[31:30];
				argp_ebox[1] <= 1'b1;
			end
			10: begin
				cur_reg_num_save <= alu_res[3:0];
				ipr_addr <= alu_res[6:0];
				greg_wregnum <= alu_res[3:0];
			end
			11: begin
				/* compatibility mode: a 16-bit address */
				cpu_addr <= cm_inst ? { 16'b0, alu_res[15:0] } :
				    alu_res;
				cpu_size <= s_size;
			end
			13: begin
				fpd_vec <= alu_res[11:0];
				fpd_active <= 1;
			end
			12: begin
				/* (a step that only writes a register leaves the
				   data of a write under way alone) */
				if (!s_named) begin
					ipr_wdata <= alu_res;
					cpu_wdata <= alu_res;
				end
				greg_wbdata <= alu_res;
			end
			15: begin
				rmask <= alu_res[14:0];
				rm_low <= s_mlo;
			end
			default: ;
			endcase

			/* push, pop: the address, and the data is the ALU's or
			   (wdm) the longword read last */
			if (s_amode[0])
				cpu_addr <= cpu_addr - 32'd4;
			if (s_amode[1])
				cpu_addr <= cpu_addr + 32'd4;
			if (s_amode != 2'd0)
				cpu_size <= s_size;
			if (s_wdm)
				cpu_wdata <= u_mload ? CPU_DAT_I : rmem_dat;
			/* the mask's next register is taken */
			if (s_ersm || s_rd[5])
				rmask[rm_num] <= 1'b0;
			if (s_wreg && s_named && !s_rmem) begin
				greg_wregnum <= s_rd[5] ? rm_num : s_rd[3:0];
				rp_we <= u_rpok;
			end
			/* a reference not waited for */
			if (s_aref && s_nw && alu_ack) begin
				bus_next = 1'b1;
				xm_st <= 2'd1;
				xm_we <= s_wmem;
				xm_rg <= s_named;
				xm_rd <= s_rd[5] ? rm_num : s_rd[3:0];
				xm_mode <= cur_mod;
				cpu_pmem <= s_phys;
				cpu_xpush <= s_xpush;
			end

			alu_upper_res <= alu_ures; // used by EMUL

			if ((wr_cond_ok && s_wback) || (i_wback && !cm_inst)) begin
				writeback <= ~doing_intr;
			end
			if ((wr_cond_ok && s_wback2) || (i_wback2 && !cm_inst)) begin
				writeback2 <= ~doing_intr;
			end
			if (s_savv)
				Vtmp <= alu_ovf;
			if (s_savc)
				Ctmp <= alu_cry;
			if (s_savnz) begin
				Ntmp <= alu_neg;
				Ztmp <= alu_zero;
			end
			if (alu_ack) begin
`ifdef notyet
				case (sr_cyc)
				0: state <= `PREEXEC;
				1: state <= `ENDINST;
				2: state <= `READREG;
				3: state <= `WRITEREG;
				4: state <= `READMEM;
				5: state <= `WRITEMEM;
				6: state <= `READIPR;
				7: state <= `WRITEIPR;
				endcase



				if (wrmem)
					state <= `WRITEMEM;
				else if (rdmem)
					state <= `READMEM;
				else
`endif
				if (s_wreg && !s_rmem && !u_rpok) begin
					state <= `S_WREG;
					wregstate <= `WREG_PREEXEC;
				end else if (s_wmem && !s_nw) begin
					bus_next = 1'b1;
					state <= `S_WRITEMEM;
					wmemstate <= `WMEM_PREEXEC;
					cpu_pmem <= s_phys;
					cpu_xpush <= s_xpush;
				end else if (s_wipr) begin
					state <= mm_ipr || s_dest == 4'd10 ?
					    `IPRWAIT : `WRITEIPR;
				end else if (s_rmem && !s_nw) begin
					bus_next = 1'b1;
					state <= `S_READMEM;
					cpu_pmem <= s_phys;
					cpu_wint <= s_wint;
					cpu_probe <= s_probe;
					rmemstate <= `RMEM_PREEXEC;
				end else if (s_eoi) begin
					state <= `ENDINST;
				    /* regval for sizes less than long XXX */
					cur_reg_num_save <= argp_regnum[0];
				end else
					state <= `PREEXEC;
			end

			/* a conditional goto taken (an unconditional one's
			   target is in scounter already) */
			if (wr_cond_ok && s_goto && u_cond)
				scounter <= s_addr[11:0];
			/* computed goto: a microcode subroutine returns */
			if (s_dest == 4'd14)
				scounter <= alu_res[11:0];
			/* back to back: the next step's operands (u_spec),
			   this step's result for the slot it writes (u_fwdl,
			   u_fwdr), and unless a conditional goto is taken it
			   executes in the next clock (u_skip) */
			if (u_spec) begin
				alu_left <= u_fwdl ? alu_res : op_left;
				alu_right <= u_fwdr ? alu_res : op_right;
			end
			if (u_skip) begin
				scounter <= u_next;
				state <= `EXEC;
			end
			if (wr_cond_ok && s_resopflt)
				resopflt <= 1;

			/* copy third arg XXX */
			if (i_move2 && doing_intr == 0 && !cm_inst)
				argd[1] <= arg[2];
//if (resopflt)$fdisplay(32'h80000002, "EXEC: resopflt\r");
		end

		/*
		 * If any fault occurred take action, else write back (to reg)
		 * and set flags. Resulting value is always in arg[2].
		 */
		`ENDINST: begin
if (debug) $fdisplay(32'h80000002, "ENDINST: pc %x argd[0] %x argpsz[0] %d arg1p %x isreg %d regno %d wb %d\r", curpc, argd[0], argp_size[0], argp[0], argp_isreg[0], argp_regnum[0], writeback);
if (debug) $fdisplay(32'h80000002, "ENDINST: pc %x argd[1] %x argpsz[1] %d arg2p %x isreg %d regno %d wb %d\r", curpc, argd[1], argp_size[1], argp[1], argp_isreg[1], argp_regnum[1], writeback2);
//if (cur_inst == 8'hf0) $fdisplay(32'h80000002, "INSV END: argd0 %x argd1 %x\r", argd[0], argd[1]);
//if (cur_inst == 8'hef) $fdisplay(32'h80000002, "EXTZV END: argd0 %x argp0 %x pc %x\r", argd[0], argp[0], oldpc);
//if (cur_inst == 8'hed) $fdisplay(32'h80000002, "CMPZV END: argd0 %x argd1 %x pc %x\r", argd[0], argd[1], oldpc);
//if (cur_inst == 8'hd8) $fdisplay(32'h80000002, "ADWC END: argd0 %x tmpV %d pc %x\r", argd[0], Vtmp, oldpc);
//if (cur_inst == 8'h7b) $fdisplay(32'h80000002, "EDIV END: argd0 %x argd1 %x psl %x", argd[0], argd[1], psl);
//if (cur_inst == 8'h7a) $fdisplay(32'h80000002, "EMUL END: argd0 %x argd1 %x psl %x", argd[0], argd[1], psl);
//if (cur_inst == 8'h28) $fdisplay(32'h80000002, "MOVC3 END: R1 %x R3 %x psl %x", general_reg[1], general_reg[3], psl);
//if (cur_inst == 8'h2c) $fdisplay(32'h80000002, "MOVC5 END: R0 %x R1 %x R3 %x psl %x", general_reg[0], general_reg[1], general_reg[3], psl);
//if (cur_inst == 8'h2d) $fdisplay(32'h80000002, "CMPC5 END: R0 %x R1 %x R2 %x R3 %x psl %x", general_reg[0], general_reg[1], general_reg[2], general_reg[3], psl);
//if (cur_inst == 8'heb) $fdisplay(32'h80000002, "FFC END: argd1 %x psl %x", argd[1], psl);
			state <= `S_FETCH;
			doing_intr <= 0;
			ext_op <= 0;
			/* a compatibility mode instruction ends (but for its
			   write back, below) */
			cm_inst <= 0;

//if (doing_intr)
//$fdisplay(32'h80000002, "DOING INTR: i_setnz %d", i_setnz);

			fpd_active <= 0;
			if (resopflt|mcheck) begin
				/* a fault or an abort: TP cleared in the saved PSL */
				psl_tp <= 0;
				scounter <= { 8'b0, vecoff };
//$fdisplay(32'h80000002, "ENDINST: sc %d anyfault %d s_enable %d s_stepoff %d\r", mcheck ? 1 : resopflt ? 2 : 0, anyfault, s_enable, s_stepoff);
				state <= `PREEXEC;
				resopflt <= 0;
				writeback <= 0;
				writeback2 <= 0;
				doing_intr <= 1;
				if (resopflt && !mcheck && !doing_intr) begin
					/* a fault: PC and registers as at the start */
					xentry <= afault_code != 4'd0 ? 12'd9 :
					    rafault ? 12'd8 :
					    rifault ? 12'd7 : 12'd2;
					xrestore <= 1;
					state <= `XFAULT;
				end
			end else if (anyfault) begin
				haltpos <= 5;
				state <= `S_HALT;
			end else if (writeback) begin
				if (argp_isreg[0]) begin
					/* the register is written in this clock
					   (ewb_we); PC as S_WREG writes it */
					if (argp_regnum[0] == `REG_PC) begin
						curpc <= ewb_val;
						if (cur_inst == 8'h02) begin
							ivalid <= 0;
							pf_flush = 1'b1;
						end
					end
					cur_reg_num_save <= argp_regnum[1];
					if (ewb_more0)
						state <= `ENDINST;
				end else begin
					cpu_addr <= argp[0];
					cpu_wdata <= argd[0];
					cpu_size <= argp_size[0];
					wb_ebox <= argp_ebox[0];
					bus_next = 1'b1;
					state <= `S_WRITEMEM;
					wmemstate <= `WMEM_xENDINST;
				end
				writeback <= 0;
				if (argp_size[0] == `O_QUAD)
					writeback2 <= 1; // XXX hack
				/* (the instruction ends here if nothing is left) */
				cm_inst <= (argp_isreg[0] && !ewb_more0) ? 1'b0 :
				    cm_inst;
			end else if (writeback2) begin
				if (argp_isreg[1]) begin
					/* the register in this clock (ewb_we) */
					if (argp_regnum[1] == `REG_PC) begin
						curpc <= ewb_val;
						if (cur_inst == 8'h02) begin
							ivalid <= 0;
							pf_flush = 1'b1;
						end
					end
					cur_reg_num_save <= argp_regnum[1];
					if (ewb_more1)
						state <= `ENDINST;
				end else begin
					cpu_addr <= argp[1];
					cpu_wdata <= argd[1];
					cpu_size <= argp_size[1];
					wb_ebox <= argp_ebox[1];
					bus_next = 1'b1;
					state <= `S_WRITEMEM;
					wmemstate <= `WMEM_xENDINST;
				end
				writeback2 <= 0;
				cm_inst <= (argp_isreg[1] && !ewb_more1) ? 1'b0 :
				    cm_inst;
			end else if (trapreq) begin
				/*
				 * Arithmetic trap (SCB 34): the results are stored,
				 * the saved PC is that of the next instruction. Taken
				 * before interrupts and before the trace fault of the
				 * next instruction.
				 */
				doing_intr <= 1;
				scounter <= 12'd9;
				state <= `PREEXEC;
			end else if (intrq) begin
// $fdisplay(32'h80000002, "INTR: pc %x psl %x intlvl %x", oldpc, psl, intlvl);
//$display("INTR: pc %x psl %x intlvl %x\r", oldpc, psl, intlvl);
				doing_intr <= 1;
				scounter <= { 8'b0, vecoff };
				state <= `PREEXEC;
			end
			if (doing_intr == 0 && cm_inst) begin
				/*
				 * Compatibility mode: the condition codes from the
				 * flags the microcode saved, as cmdecode.v says.
				 */
				if (cmd_ccnz) begin
					psw[`PSL_N] <= Ntmp;
					psw[`PSL_Z] <= Ztmp;
				end
				case (cmd_ccv)
				2'd1: psw[`PSL_V] <= 0;
				2'd2: psw[`PSL_V] <= Vtmp;
				2'd3: psw[`PSL_V] <= Ntmp ^ Ctmp;
				default: ;
				endcase
				case (cmd_ccc)
				2'd1: psw[`PSL_C] <= 0;
				2'd2: psw[`PSL_C] <= Ctmp;
				2'd3: psw[`PSL_C] <= 1;
				default: ;
				endcase
			end else if (doing_intr == 0) begin
				if (i_fpdok)	/* an instruction that can resume has completed */
					psl_fpd <= 0;
				if (i_setcmpnz) begin
					psw[`PSL_N] <= argd[0][31] ^ Vtmp;
					psw[`PSL_Z] <= Ztmp;
				end
				if (i_setnz) begin
					psw[`PSL_N] <= Ntmp;
					psw[`PSL_Z] <= Ztmp;
				end
				if (i_clv)
					psw[`PSL_V] <= 0;
				if (i_setv)
					psw[`PSL_V] <= Vtmp;
				if (i_clc)
					psw[`PSL_C] <= 0;
				if (i_setc)
					psw[`PSL_C] <= Ctmp;
			end
			if (step)
				delay_halt <= 1;
			arg_wd <= 2'd0;
			arg_rd <= 0;
			arg_rm <= 0;
			OA_isreg <= 0;
			IA <= 0;
			if (e_merge) begin
				/* the next instruction starts now (see e_merge):
				   its opcode, as S_FETCH takes it */
				cur_inst <= f_byte;
				oldpc <= curpc;
				oldpsl <= e_oldpsl;
				opstep;
				if (f_byte == 8'hFD) begin
					ext_op <= 1;
					state <= `S_FETCH;
				end else
					state <= gov_on ? `S_GOV : `S_DECODE;
				psl_tp <= psw[`PSL_T];
			end
		end

		/*
		 * Push an emulate frame onto stack.
		 * cur_reg_num_save is 14 (stack)
		 * cur_reg_val contains stack pointer value.
		 */
		`MCODE: begin
if (debug) $fdisplay(32'h80000002, "MCODE: ctr %d mc_rv %x\r", mcodectr, mc_rv);
			mcodectr <= mcodectr - 1;
			greg_wregnum <= `REG_SP;
			greg_wbdata <= cur_reg_val - 4;
			cpu_addr <= cur_reg_val - 4;
			wregstate <= `WREG_WRITEMEM;
			wmemstate <= `WMEM_MCODE;
			state <= `S_WREG;
			cpu_wdata <= mc_rv;
			if (mcodectr == 1) begin
				curpc <= 32'hf0000000;
				state <= `S_FETCH;
			end
		end

		/*
		 * Set new stack based on ivec (in argd[0]).
		 */

		`S_FILLUP: begin
//if (debug) $fdisplay(32'h80000002, "FILLUP%d: addr %x acki %d isvalid %d dati %x\r\n", dcount, { curpc[31:2], 2'b00 }, cpu_acki, isvalid, CPU_DAT_I);
			if (f_fillr) begin
				/* the next opcode's longword is here already (the
				   prefetch, a branch's target, or a branch within
				   the buffer): decoded now */
				cur_inst <= f_byte;
				oldpc <= curpc;
				oldpsl <= psl;
				opstep;
				psl_tp <= psw[`PSL_T];
				if (f_byte == 8'hFD) begin
					ext_op <= 1;
					state <= `S_FETCH;
				end else
					state <= gov_on ? `S_GOV : `S_DECODE;
			end else if (pf_valid && pf_tag == curpc[31:2]) begin
				/* the prefetched longword: one clock */
				inslword <= pf_word;
				itag <= pf_tag;
				ivalid <= 1;
				pf_take = 1'b1;
				case (fupstate)
				`FUP_FETCH: state <= `S_FETCH;
				`FUP_ASETUP: state <= `ASETUP;
				`FUP_ARG_GETBWL: state <= `ARG_GETBWL;
				default: state <= `S_HALT;
				endcase
			end else if (bt_valid && bt_tag == curpc[31:2]) begin
				/* a branch's target, read while it ran */
				inslword <= bt_word;
				itag <= bt_tag;
				ivalid <= 1;
				bt_take = 1'b1;
				pf_newtag = 1'b1;
				pf_flush = 1'b1;
				case (fupstate)
				`FUP_FETCH: state <= `S_FETCH;
				`FUP_ASETUP: state <= `ASETUP;
				`FUP_ARG_GETBWL: state <= `ARG_GETBWL;
				default: state <= `S_HALT;
				endcase
			end else if (!pfb_stb) begin
				/* (a prefetch on the bus ends first: it may be
				   this longword, or the branch target's) */
				if (pf_valid)
					pf_flush = 1'b1;	/* the stream left it */
				/* Fetch new longword: a read, never with write intent */
				cpu_addr <= { curpc[31:2], 2'b00 };
				cpu_write <= 0;
				cpu_wint <= 0;
				cpu_stb <= 1;
				cpu_size <= `O_LONG;
				if (cpu_acki) begin
					inslword <= CPU_DAT_I;
					itag <= curpc[31:2];
					ivalid <= 1;
					cpu_stb <= 0;
					pf_newtag = 1'b1;
					if (f_fill) begin
						/* the next opcode in it: decoded now */
						cur_inst <= f_byte;
						oldpc <= curpc;
						oldpsl <= psl;
						curpc <= pc_plus_1;
						psl_tp <= psw[`PSL_T];
					end
					case (fupstate)
					`FUP_FETCH: if (f_fill && f_byte != 8'hFD)
						state <= gov_on ? `S_GOV : `S_DECODE;
					else begin
						state <= `S_FETCH;
						if (f_fill)
							ext_op <= 1;
					end
					`FUP_ASETUP: state <= `ASETUP;
					`FUP_ARG_GETBWL: state <= `ARG_GETBWL;
					default: state <= `S_HALT;
					endcase
				end
				if (mcheck)
					mchkfault;
				if (CPU_MMF_I)
					mmfault;
			end
		end

		`S_WREG: begin 
// $fdisplay(32'h80000002, "S_WREG: regnum %x wbdata %x\r\n", greg_wregnum, greg_wbdata);
			if (greg_wregnum == `REG_PC) begin
				curpc <= greg_wbval;	/* compatibility mode: 16 bits */
				/*
				 * REI and exception or interrupt dispatch (PC
				 * written by microcode) start fetching afresh:
				 * the instruction buffer may hold bytes of the old
				 * instruction stream at the same address (SRM 7.2).
				 * So does the prefetch; PC moved on past an
				 * immediate operand ((PC)+) keeps both.
				 */
				if (wregstate == `WREG_PREEXEC || cur_inst == 8'h02) begin
					ivalid <= 0;
					pf_flush = 1'b1;
				end
			end
			case (wregstate)
			`WREG_WRITEMEM: state <= `S_WRITEMEM;
			`WREG_PREEXEC: if (u_wreg) begin
				/* the next step's operands (see u_wreg) */
				alu_left <= op_left;
				alu_right <= op_right;
				scounter <= u_next;
				state <= `EXEC;
			end else
				state <= `PREEXEC;
			`WREG_FETCH: state <= `S_FETCH;
			`WREG_ARG_INDIR:
				/* -(Rn), (Rn)+ (not deferred): the operand's
				   read at once, or an address or write operand
				   done (q_rd, q_ad); else ARG_INDIR */
				if (!arg_indir && q_rd) begin
					indir_OA <= addto_OA;
					OA <= addto_OA;
					cpu_addr <= addto_OA;
					cpu_size <= a_argsz;
					cpu_wint <= arg_aW;
					rmemstate <= `RMEM_ARG_READ;
					rd_ebox <= a_emul;
					arg_rd <= 1;
					bus_next = 1'b1;
					state <= `S_READMEM;
				end else if (!arg_indir && q_ad) begin
					OP <= addto_OA;
					OA <= addto_OA;
					state <= `ARGEND;
				end else
					state <= `ARG_INDIR;
			`WREG_xENDINST: state <= `ENDINST;
			`WREG_CM: state <= `CM_MEM;
			default: state <= `S_HALT;
			endcase
		end

		/* an MTPR: no prefetch may be on the bus while the MMU's
		   registers or translation buffer change (IPR_WE_O) */
		`IPRWAIT: if (!pfb_stb) state <= `WRITEIPR;

		`WRITEIPR: begin
			if (mm_ipr) begin
				pf_flush = 1'b1;
				pf_ipr = 1'b1;
			end
			/* MTPR to IPL: PSL<20:16> */
			if (ipr_addr == `IPR_IPL)
				psl_ipl <= ipr_wdata[4:0];
			state <= s_eoi ? `ENDINST : `PREEXEC;
			if (ipr_addr == `IPR_DU || ipr_addr == `IPR_FPU)
				state <= `DUWAIT;
			if (ipr_addr == `IPR_HALT) begin
				/* microcode asks for a halt (IPR_HALT in ipr.vh) */
				doing_intr <= 0;
				if (ipr_wdata[8]) begin
					/* put the instruction back first */
					xhalt <= 1;
					xhaltcode <= ipr_wdata[7:0];
					xrestore <= 1;
					state <= `XFAULT;
				end else begin
					haltpos <= ipr_wdata[7:0];
					state <= `S_HALT;
				end
			end
// $fdisplay(32'h80000002, "WIPR: wdata %x ipr 0x%x pc %x", ipr_wdata, ipr_addr, oldpc);
		end

		/* a decimal or floating point unit command: wait until it is
		   done */
		`DUWAIT: if (!du_busy && !fpu_busy) state <= `PREEXEC;

		/* (S_WRITEMEM and S_READMEM wait for a prefetch on the bus) */
		`S_WRITEMEM: if (!pfb_stb) begin
			/* a write into the prefetched longword drops it, and
			   one into a branch's target the target */
			if (pf_valid && (cpu_addr[31:2] == pf_tag ||
			    cpu_addr[31:2] + 30'd1 == pf_tag))
				pf_flush = 1'b1;
			if (bt_valid && (cpu_addr[31:2] == bt_tag ||
			    cpu_addr[31:2] + 30'd1 == bt_tag))
				bt_wflush = 1'b1;
			cpu_write <= 1;
			cpu_stb <= 1;
			state <= `S_WRITEMEM2;
			if (cm_odd)
				cmodd;
		end

		`S_WRITEMEM2: if (CPU_MMF_I && !cpu_acki) begin
			mmfault;
		end else begin
			/* the next step's operands, while it waits (u_pwait) */
			if (u_pwait) begin
				alu_left <= op_left;
				alu_right <= op_right;
			end
			if (cpu_acki) begin
			cpu_write <= 0;
			cpu_stb <= 0;
			cpu_pmem <= 0;
			cpu_xpush <= 0;
//if (debug || cur_inst == 8'hed || cpu_addr == 32'h00000238 || cpu_addr == 32'h0000023c) $fdisplay(32'h80000002, "S_WRITEMEM2: addr %x dat %x pc %x size %d\r", cpu_addr, CPU_DAT_O, oldpc, cpu_size);
			case (wmemstate)
			`WMEM_MCODE: state <= `MCODE;
			`WMEM_PREEXEC: if (u_post) begin
				scounter <= u_next;
				state <= `EXEC;
			end else
				state <= `PREEXEC;
			`WMEM_xENDINST: state <= `ENDINST;
			default: state <= `S_HALT;
			endcase
			if (mcheck)
				mchkfault;
			end
		end

		`S_READMEM: if (!pfb_stb) begin
			cpu_write <= 0;
			cpu_stb <= 1;
			state <= `S_READMEM2;
			if (cm_odd)
				cmodd;
		end

		`S_READMEM2: if (CPU_MMF_I && !cpu_acki) begin
			mmfault;
		end else begin
			/* the next step's operands, while it waits (u_pwait); the
			   longword read as it comes (n_rmd) */
			if (u_pwait) begin
				alu_left <= n_rmd ? CPU_DAT_I : op_left;
				alu_right <= op_right;
			end
			if (cpu_acki) begin
if (debug) $fdisplay(32'h80000002, "S_READMEM2: addr %x dat %x pc %x size %d", cpu_addr, CPU_DAT_I, oldpc, cpu_size);
//if (cpu_addr > 32'h00ffffff && cpu_addr[31:4] != 28'h20001f7) $display("S_READMEM2: addr %x pc %x", cpu_addr, curpc);
			rmem_dat <= CPU_DAT_I;
			cpu_stb <= 0;
			cpu_pmem <= 0;
			cpu_wint <= 0;
			cpu_probe <= 0;
			case (rmemstate)
			`RMEM_ARG_INDIR: state <= `ARG_INDIR;
			`RMEM_PREEXEC: if (u_post) begin
				scounter <= u_next;
				state <= `EXEC;
			end else
				state <= `PREEXEC;
			`RMEM_ARG_READ:
				/* a read operand of up to a longword, not
				   indexed, not the FPU's: ARGEND takes it from
				   rmem_dat (arg_rm), no second ARG_READ */
				if (arg_wd == 2'd0 && arg_last_wd == 2'd0 &&
				    !spec_idx && !a_fpu) begin
					arg_rm <= 1;
					state <= `ARGEND;
				end else
					state <= `ARG_READ;
			`RMEM_xARGEND: state <= `ARGEND;
			`RMEM_xENDINST: state <= `ENDINST;
			`RMEM_CM: state <= `CM_MEM;
			default: state <= `S_HALT;
			endcase
			if (mcheck)
				mchkfault;
			end
		end

		/*
		 * Enter microcode for a fault: memory management (entry 4),
		 * reserved operand (2), kernel stack not valid (5), or the save
		 * routine of an instruction that can stop with PSL<FPD> set.
		 * xrestore: back to the start of the instruction first.
		 */
		`XFAULT: begin
			pf_flush = 1'b1;
			scounter <= xentry;
			state <= `PREEXEC;
			doing_intr <= 1;
			xmc_rlog <= 0;
			ext_op <= 0;
			writeback <= 0;
			writeback2 <= 0;
			resopflt <= 0;
			fpd_active <= 0;
			arg_wd <= 2'd0;
			arg_rd <= 0;
			arg_rm <= 0;
			OA_isreg <= 0;
			IA <= 0;
			spec_idx <= 0;
			cm_inst <= 0;
			if (xrestore) begin
				curpc <= oldpc;
				{ psl_cm, psl_fpd, psl_is, cur_mod, prv_mod, psl_ipl,
				  psw } <= { oldpsl[31], oldpsl[27:22], oldpsl[20:16],
				  oldpsl[7:0] };
			end
			/* a fault: TP is cleared in the saved PSL */
			psl_tp <= 0;
			if (xhalt) begin
				/* a microcode halt with the instruction put back */
				xhalt <= 0;
				haltpos <= xhaltcode;
				doing_intr <= 0;
				state <= `S_HALT;
			end
		end

		/*
		 * Compatibility mode: the instruction word has been read, PC
		 * passes it. An instruction that faults does so now, with
		 * nothing done; else its operands, phase by phase (CM_NEXT).
		 */
		`CM_DECODE: begin
			cm_ph <= 3'd0;
			state <= `CM_NEXT;
			if (cmd_flt) begin
				cm_code <= cmd_fcode;
				xentry <= `XE_CMODE;
				xrestore <= 1;
				state <= `XFAULT;
			end
		end

		/*
		 * The operand phases: 0 the register field before the operands
		 * (XOR), 1 operand A, 2 operand B, 3 the register field after
		 * them, 4 into the microcode.
		 */
		`CM_NEXT: begin
			cm_ph <= cm_ph + 3'd1;
			case (cm_ph)
			3'd0: if (cmd_r == 2'd1) begin
				cur_reg_num_save <= cm_r;
				state <= `CM_REG;
			end
			3'd1: if (cmd_a != 2'd0) begin
				cm_slot <= 0;
				cm_spec <= cm_aspec;
				cm_acc <= `CMA_READ;
				cm_sb <= cmd_bsz;
				cur_reg_num_save <= cm_map(cm_aspec[2:0]);
				state <= `CM_SPEC;
			end
			3'd2: if (cmd_b != 2'd0) begin
				cm_slot <= 1;
				cm_spec <= cm_bspec;
				cm_acc <= cmd_bacc;
				cm_sb <= cmd_bsz;
				cur_reg_num_save <= cm_map(cm_bspec[2:0]);
				state <= `CM_SPEC;
			end
			3'd3: if (cmd_r == 2'd2) begin
				cur_reg_num_save <= cm_r;
				state <= `CM_REG;
			end
			default: begin
				/* the instruction's routine (cmdecode.v, cls); its
				   references are data (cm_ifetch) */
				scounter <= `CM_TABLE + { 6'd0, cmd_cls };
				cm_step <= `CMS_VAL;
				state <= `PREEXEC;
			end
			endcase
		end

		/* the register field: arg3 <- R, arg4 <- R OR 1 */
		`CM_REG: begin
			arg[2] <= { {16{cur_reg_val[15]}}, cur_reg_val[15:0] };
			cur_reg_num_save <= cm_r1;
			state <= `CM_REG2;
		end
		`CM_REG2: begin
			arg[3] <= { {16{cur_reg_val[15]}}, cur_reg_val[15:0] };
			state <= `CM_NEXT;
		end

		/*
		 * An operand specifier (ARM 9, "General registers and
		 * addressing modes"); cur_reg_val is its register. The
		 * register updates of (Rn)+ and -(Rn) are made at once, so
		 * that a later specifier sees them; a fault puts them back.
		 */
		`CM_SPEC: begin
			cm_isreg <= 0;
			case (cm_spec[5:3])
			3'd0: begin			/* Rn */
				cm_isreg <= 1;
				cm_val <= cm_sb ?
				    { {24{cur_reg_val[7]}}, cur_reg_val[7:0] } :
				    { {16{cur_reg_val[15]}}, cur_reg_val[15:0] };
				state <= `CM_SEND;
			end
			3'd1: begin			/* (Rn) */
				cm_ea <= cur_reg_val[15:0];
				state <= `CM_OPND;
			end
			3'd2, 3'd3: begin		/* (Rn)+, @(Rn)+ */
				cm_ea <= cur_reg_val[15:0];
				greg_wregnum <= cm_srn;
				greg_wbdata <= { 16'b0, cur_reg_val[15:0] +
				    (cm_spec[3] ? 16'd2 : cm_inc) };
				cm_step <= cm_spec[3] ? `CMS_PTR : `CMS_EA;
				wregstate <= `WREG_CM;
				state <= `S_WREG;
			end
			3'd4, 3'd5: begin		/* -(Rn), @-(Rn) */
				cm_ea <= cur_reg_val[15:0] -
				    (cm_spec[3] ? 16'd2 : cm_inc);
				greg_wregnum <= cm_srn;
				greg_wbdata <= { 16'b0, cur_reg_val[15:0] -
				    (cm_spec[3] ? 16'd2 : cm_inc) };
				cm_step <= cm_spec[3] ? `CMS_PTR : `CMS_EA;
				wregstate <= `WREG_CM;
				state <= `S_WREG;
			end
			default: begin			/* X(Rn), @X(Rn) */
				cm_base <= cur_reg_val[15:0] +
				    (cm_srn == 4'hF ? 16'd2 : 16'd0);
				cpu_addr <= { 16'b0, curpc[15:0] };
				cpu_size <= `O_WORD;
				cm_step <= `CMS_IDX;
				rmemstate <= `RMEM_CM;
				state <= `S_READMEM;
			end
			endcase
		end

		/* a reference or register update for the instruction is done */
		`CM_MEM: case (cm_step)
			`CMS_IR: begin			/* the instruction word */
				cm_ir <= rmem_dat[15:0];
				curpc <= { 16'b0, curpc[15:0] + 16'd2 };
				state <= `CM_DECODE;
			end
			`CMS_EA:			/* (Rn)+, -(Rn) */
				state <= `CM_OPND;
			`CMS_PTR: begin			/* @(Rn)+, @-(Rn): the pointer */
				cpu_addr <= { 16'b0, cm_ea };
				cpu_size <= `O_WORD;
				cm_step <= `CMS_DEF;
				rmemstate <= `RMEM_CM;
				state <= `S_READMEM;
			end
			`CMS_DEF: begin			/* the operand's address */
				cm_ea <= rmem_dat[15:0];
				state <= `CM_OPND;
			end
			`CMS_IDX: begin			/* the index word: PC past it */
				curpc <= { 16'b0, curpc[15:0] + 16'd2 };
				if (cm_spec[3]) begin	/* @X(Rn): the pointer */
					cpu_addr <= { 16'b0, cm_xea };
					cpu_size <= `O_WORD;
					cm_step <= `CMS_DEF;
					rmemstate <= `RMEM_CM;
					state <= `S_READMEM;
				end else begin
					cm_ea <= cm_xea;
					state <= `CM_OPND;
				end
			end
			default: begin			/* CMS_VAL: the operand */
				cm_val <= cm_sb ?
				    { {24{rmem_dat[7]}}, rmem_dat[7:0] } :
				    { {16{rmem_dat[15]}}, rmem_dat[15:0] };
				state <= `CM_SEND;
			end
			endcase

		/*
		 * The operand's address is known: read it (a modify operand
		 * with write intent), or leave it for the write back, or (JMP,
		 * JSR) the address is the operand.
		 */
		`CM_OPND: begin
			cm_val <= { 16'b0, cm_ea };
			state <= `CM_SEND;
			if (cm_acc == `CMA_READ || cm_acc == `CMA_MODIFY) begin
				cpu_addr <= { 16'b0, cm_ea };
				cpu_size <= cm_sb ? `O_BYTE : `O_WORD;
				cpu_wint <= (cm_acc == `CMA_MODIFY);
				cm_step <= `CMS_VAL;
				rmemstate <= `RMEM_CM;
				state <= `S_READMEM;
			end
		end

		/*
		 * The operand is done: A to arg1; B to arg2, its location to
		 * argp0 (MOVB to a register writes the whole word).
		 */
		`CM_SEND: begin
			if (!cm_slot)
				arg[0] <= cm_val;
			else begin
				arg[1] <= cm_val;
				argp[0] <= { 16'b0, cm_ea };
				argp_isreg[0] <= cm_isreg;
				argp_regnum[0] <= cm_srn;
				argp_size[0] <= (cm_sb && !(cm_isreg && cmd_movb)) ?
				    `O_BYTE : `O_WORD;
			end
			state <= `CM_NEXT;
		end

		default: begin state <= `S_HALT; haltpos <= `HALT_BUG; end
		endcase

		/* a reference not waited for that the MMU refuses, or the MBox
		   cannot complete: taken now, whatever step is running (nothing
		   it does in this clock stays) */
		if (!rst && xm_st[1]) begin
			if (CPU_MMF_I && !cpu_acki) begin
				xm_st <= 2'd0;
				rp_we <= 1'b0;
				mmfault;
			end else if (mcheck) begin
				/* (every register back: the steps after the
				   reference may have written some already) */
				xm_st <= 2'd0;
				rp_we <= 1'b0;
				mchkfault;
				xmc_rlog <= 0;
			end
		end

		/* ---------------------------------------- instruction prefetch */
		/* a branch's target: dropped with the prefetch, when the CPU
		   writes into it, and when the next instruction starts */
		bt_flush = pf_flush || bt_wflush || state == `S_DECODE;
		/* the bus is free for a prefetch of either kind; the branch
		   target's goes first */
		bt_start = !rst && bt_want && !pfb_stb && !bt_flush &&
		    !bus_next && !doing_intr &&
		    pf_hold == 2'd0 && !halted && !psl_cm && !cm_inst &&
		    !cpu_stb && xm_st != 2'd1 &&
		    state != `S_FILLUP && state != `S_READMEM &&
		    state != `S_WRITEMEM && state != `S_HALT &&
		    state != `IPRWAIT && state != `WRITEIPR && state != `XFAULT;
		/* (as the prefetched longword is taken, the next one starts:
		   pf_take) */
		pf_start = !rst && !pfb_stb && (!pf_valid || pf_take) &&
		    !pf_fail && !pf_flush && !bus_next && !doing_intr &&
		    pf_hold == 2'd0 && ivalid && !halted && !psl_cm && !cm_inst &&
		    !cpu_stb && xm_st != 2'd1 &&
		    (state != `S_FILLUP || pf_take) &&
		    state != `S_READMEM &&
		    state != `S_WRITEMEM && state != `S_HALT &&
		    state != `IPRWAIT && state != `WRITEIPR && state != `XFAULT &&
		    !bt_start;
		/* a branch's target taken as the instruction buffer (bt_take):
		   the prefetch of the old stream goes, and the longword after
		   the target's is read at once */
		pf_bt = !rst && bt_take && !pfb_stb && !bus_next &&
		    pf_hold == 2'd0 && !halted && !psl_cm && !cm_inst &&
		    !cpu_stb && state != `S_READMEM && state != `S_WRITEMEM &&
		    state != `S_HALT && state != `IPRWAIT && state != `WRITEIPR &&
		    state != `XFAULT;
		if (rst) begin
			bt_want <= 1'b0;
			bt_stb <= 1'b0;
			bt_valid <= 1'b0;
			bt_err <= 1'b0;
			bt_drop <= 1'b0;
		end else begin
			if (bt_stb) begin
				/* as the prefetch: an error or a fault drops it */
				if (IO_ERR_I)
					bt_err <= 1'b1;
				if (CPU_ACK_I || CPU_MMF_I) begin
					bt_stb <= 1'b0;
					bt_err <= 1'b0;
					bt_drop <= 1'b0;
					if (!bt_drop && !bt_flush && CPU_ACK_I &&
					    !CPU_MMF_I && !bt_err && !IO_ERR_I) begin
						bt_word <= CPU_DAT_I;
						bt_valid <= 1'b1;
					end
				end else if (bt_flush)
					bt_drop <= 1'b1;
			end else if (bt_flush) begin
				bt_valid <= 1'b0;
				bt_want <= 1'b0;
			end else begin
				if (bt_take)
					bt_valid <= 1'b0;
				if (bt_start) begin
					bt_stb <= 1'b1;
					bt_want <= 1'b0;
				end
			end
			/* a new target (never while a read is on the bus: its
			   address is bt_tag) */
			if (bt_set) begin
				bt_tag <= bt_newtag;
				bt_mode <= cur_mod;
				/* (a read of an older one starting now reads
				   this one: bt_tag is its address) */
				bt_want <= ~bt_start;
				bt_valid <= 1'b0;
			end
		end
		if (rst) begin
			pf_stb <= 1'b0;
			pf_valid <= 1'b0;
			pf_err <= 1'b0;
			pf_drop <= 1'b0;
			pf_fail <= 1'b0;
			pf_hold <= 2'd0;
		end else begin
			if (pf_ipr)
				pf_hold <= 2'd3;	/* the MMU takes it a clock later */
			else if (pf_hold != 2'd0)
				pf_hold <= pf_hold - 2'd1;
			if (pf_stb) begin
				/* the MBox cannot complete it: end it as a
				   machine check would (cpu_mcheck), no more */
				if (IO_ERR_I)
					pf_err <= 1'b1;
				if (CPU_ACK_I || CPU_MMF_I) begin
					pf_stb <= 1'b0;
					pf_err <= 1'b0;
					pf_drop <= 1'b0;
					if (!pf_drop && !pf_flush) begin
						if (CPU_ACK_I && !CPU_MMF_I && !pf_err &&
						    !IO_ERR_I) begin
							pf_word <= CPU_DAT_I;
							pf_valid <= 1'b1;
						end else
							pf_fail <= 1'b1;
					end
				end else if (pf_flush)
					pf_drop <= 1'b1;
			end else if (pf_flush) begin
				pf_valid <= 1'b0;
				pf_fail <= 1'b0;
				if (pf_bt) begin
					pf_tag <= bt_tag1;
					pf_mode <= cur_mod;
					pf_stb <= 1'b1;
				end
			end else begin
				if (pf_take)
					pf_valid <= 1'b0;
				if (pf_take || pf_newtag)
					pf_fail <= 1'b0;
				if (pf_start) begin
					/* the longword after the buffer's (which is
					   the one being taken, if pf_take) */
					pf_tag <= pf_take ? pf_tag1 : itag1;
					pf_mode <= cur_mod;
					pf_stb <= 1'b1;
				end
			end
		end
	end
	/* verilator lint_on BLKSEQ */

endmodule
