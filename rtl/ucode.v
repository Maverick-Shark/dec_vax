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

`define	IHASARGS	8
`define	IEMUL		9
`define	SETADDV		10
`define	USE8		11
`define	WBACK		12
`define	USE16		13

/* 16/19 nmatches psw bits */
`define	CCC		16
`define	CCV		17
`define	CCZ		18
`define	CCN		19

`define	MOVE2		20
`define	WBACK2		21
`define	SETCMPNZ	25
`define	SETNZ		26
`define	CLV		27
`define	CLC		28
`define	SETC		35
`define	SETV		36
`define	INTOV		29	/* integer overflow (V set) traps if PSL<IV> */
`define	FPDOK		14	/* may resume with PSL<FPD> set (no operand decode) */
/* 47-58 is step offset */

`define	DOHALT		63

module ucode(
	input			clk,

	/* instruction ROM: the opcode, <8> set for a two-byte (FD xx) one */
	input			i_enable,
	input [8:0]		i_opcode,

	output [8:0]		i_argoff,
	output			i_hasargs,
	output			i_emul,

	output			i_dohalt,

	output			i_wback,
	output			i_use8,
	output			i_use16,

	output			i_setcmpnz,
	output			i_setnz,
	output			i_clv,
	output			i_clc,
	output			i_setc,
	output			i_setv,
	output			i_intov,

	output			i_move2,
	output			i_wback2,

	output			i_fpdok,
	output [9:0]		i_time,		/* a VAX 8600's speed (cpu.v, gov_on) */

	output [11:0]		i_stepoff,

	/* Microcode step ROM */
	input			s_enable,
	input [11:0]		s_stepoff,
	input			s_eload,	/* the word read is executed next */

	output [3:0]		s_left,
	output [3:0]		s_right,
	output [3:0]		s_op,
	output [3:0]		s_fop,		/* the op of the word read */

	output			s_eoi,
	output			s_zcond,
	output			s_nzcond,
	output			s_wback,
	output			s_savc,
	output			s_ncond,
	output			s_nncond,
	output			s_wback2,
	output			s_goto,
	output			s_savnz,
	output			s_rmem,
	output			s_wipr,
	output			s_wmem,
	output			s_wreg,
	output [3:0]		s_dest,
	output			s_savv,
	output			s_use8,
	output			s_use16,
	output			s_resopflt,
	output			s_phys,
	output [1:0]		s_size,
	output			s_wint,
	output			s_probe,
	output			s_xpush,
	output			s_cmsz,		/* ALU at the compatibility mode operand size */
	/* (the names below: mkucode.awk, "the microcode step ROM") */
	output			s_sync,		/* no reference may be in progress */
	output			s_wdm,		/* store data: the longword read */
	output			s_mlo,		/* the register mask, lowest first */
	output [5:0]		s_rd,		/* the register a step writes */
	output [1:0]		s_amode,	/* the reference's address: 1 4 below, 2 4 above */
	output			s_nw,		/* the reference is not waited for */
	output			s_ersm,		/* its left operand: the mask's register */

	output [15:0]		s_const,
	output [15:0]		s_addr,
	/* the word read: the register its crv reads, and whether its ures is
	   the reference's address */
	output [5:0]		s_rs,
	output			s_cpa,
	/* the word read (its operands being selected): an unconditional
	   goto, and its target */
	output			s_nugoto,
	output [11:0]		s_naddr,

	/* Argument ROM */
	input			a_enable,
	input [8:0]		a_argoff,

	output [2:0]		a_argcode,
	output [1:0]		a_argsz,
	output [2:0]		a_rargno,
	output 			a_wargno,

	output			a_emul,
	output			a_last,
	output			a_octa,		/* 16 bytes (octaword, H_floating) */
	output			a_fpu,		/* a floating operand: read into an FPU slot */
	output [2:0]		a_fmt,		/* its format: 0 F, 1 D, 2 G, 3 H */
	output [7:0]		a_arg
);

parameter	I_ROM_WIDTH = 64;
parameter	I_ROM_ADDRS = 512;
parameter	A_ROM_WIDTH = 64;
parameter	A_ROM_ADDRS = 512;
parameter	S_ROM_WIDTH = 88;
parameter	S_ROM_ADDRS = 4096;

	(* ramstyle = "M10K" *)
	reg [I_ROM_WIDTH-1:0] ucinsn_rom [I_ROM_ADDRS-1:0];
	reg [I_ROM_WIDTH-1:0] ucinsn_data;
`ifdef MISTER
	initial $readmemh("rtl/uc-insn.hex", ucinsn_rom, 0, I_ROM_ADDRS-1);
`else
	initial $readmemh("uc-insn.hex", ucinsn_rom, 0, I_ROM_ADDRS-1);
`endif

	(* ramstyle = "M10K" *)
	reg [A_ROM_WIDTH-1:0] ucargs_rom [A_ROM_ADDRS-1:0];
	reg [A_ROM_WIDTH-1:0] ucargs_data;
`ifdef MISTER
	initial $readmemh("rtl/uc-args.hex", ucargs_rom, 0, A_ROM_ADDRS-1);
`else
	initial $readmemh("uc-args.hex", ucargs_rom, 0, A_ROM_ADDRS-1);
`endif

	(* ramstyle = "M10K" *)
	reg [S_ROM_WIDTH-1:0] ucstep_rom [S_ROM_ADDRS-1:0];
	reg [S_ROM_WIDTH-1:0] ucstep_data;
`ifdef MISTER
	initial $readmemh("rtl/uc-step.hex", ucstep_rom, 0, S_ROM_ADDRS-1);
`else
	initial $readmemh("uc-step.hex", ucstep_rom, 0, S_ROM_ADDRS-1);
`endif

	always @(posedge clk)
		if (i_enable)
			ucinsn_data <= ucinsn_rom[i_opcode];

	always @(posedge clk)
		if (a_enable)
			ucargs_data <= ucargs_rom[a_argoff];

	always @(posedge clk)
		if (s_enable)
			ucstep_data <= ucstep_rom[s_stepoff];

	/*
	 * Two stages. ucstep_data is the word read: its operand fields
	 * (s_left, s_right, s_const) select the ALU's operands. ucstep_e holds
	 * the rest of the word being executed, taken when its operands are
	 * selected (s_eload); so while one step executes, the RAM can read the
	 * next and the CPU select that one's operands (cpu.v, EXEC).
	 */
	reg [47:0]	ucstep_e;	/* bits 55:12 and 3:0 of the word */
	reg [8:0]	ucstep_x;	/* bits 86:78 */
	reg		ucstep_m;	/* crv is the register mask's (rm) */
	always @(posedge clk)
		if (s_eload) begin
			ucstep_e <= { ucstep_data[55:12], ucstep_data[3:0] };
			ucstep_x <= ucstep_data[86:78];
			ucstep_m <= ucstep_data[77];
		end
	wire [55:0]	ue = { ucstep_e[47:4], 8'd0, ucstep_e[3:0] };

	assign s_op = ue[3:0];
	assign s_fop = ucstep_data[3:0];
	assign s_right = ucstep_data[7:4];
	assign s_left = ucstep_data[11:8];
	assign s_wipr = ue[12];		// 12-14 wipr,wmem,wreg,rmem
	assign s_wmem = ue[13];		// 15-17 cond+enab
	assign s_wreg = ue[14];
	assign s_eoi = ue[15];
	assign s_zcond = ue[16];
	assign s_nzcond = ue[17];
	assign s_wback = ue[18];
	assign s_savc = ue[19];
	assign s_ncond = ue[20];
	assign s_nncond = ue[21];
	assign s_wback2 = ue[22];
	assign s_goto = ue[23];
	assign s_savnz = ue[24];
	assign s_rmem = ue[25];
	assign s_dest = ue[29:26];
	assign s_savv = ue[30];
	assign s_use8 = ue[31];
	assign s_resopflt = ue[32];
	assign s_use16 = ue[33];
	assign s_phys = ue[34];
	assign s_size = ue[36:35];
	assign s_wint = ue[37];		// read with write (modify) intent
	assign s_probe = ue[38];	// translate/check only (PROBEx, TBCHK)
	assign s_xpush = ue[39];	// exception/interrupt frame push
	assign s_addr = { 4'b0, ue[51:40] };	// goto: 4096 steps
	assign s_cmsz = ue[52];		// ALU at the compat mode operand size
	assign s_sync = ue[53];		// waits for the reference in progress
	assign s_wdm = ue[54];		// store data: the longword read
	assign s_mlo = ue[55];		// the register mask: lowest first
	assign s_rd = ucstep_x[5:0];	// the register written: <5:4> 1 this one
	assign s_amode = ucstep_x[7:6];	// 1 push, 2 pop: the address -4, +4
	assign s_nw = ucstep_x[8];	// the reference is not waited for
	assign s_ersm = ucstep_m;
	assign s_const = ucstep_data[71:56];
	assign s_rs = ucstep_data[77:72];
	assign s_cpa = ucstep_data[87];
	assign s_nugoto = ucstep_data[23] && !ucstep_data[16] &&
	    !ucstep_data[17] && !ucstep_data[20] && !ucstep_data[21] &&
	    ucstep_data[29:26] != 4'd14;
	assign s_naddr = ucstep_data[51:40];

	assign i_argoff = { ucinsn_data[15], ucinsn_data[7:0] };
	assign i_hasargs = ucinsn_data[`IHASARGS];
	assign i_emul = ucinsn_data[`IEMUL];
	assign i_dohalt = ucinsn_data[`DOHALT];
	assign i_wback = ucinsn_data[`WBACK];
	assign i_use8 = ucinsn_data[`USE8];
	assign i_use16 = ucinsn_data[`USE16];

	assign i_setcmpnz = ucinsn_data[`SETCMPNZ];
	assign i_setnz = ucinsn_data[`SETNZ];
	assign i_clv = ucinsn_data[`CLV];
	assign i_clc = ucinsn_data[`CLC];
	assign i_setc = ucinsn_data[`SETC];
	assign i_setv = ucinsn_data[`SETV];
	assign i_intov = ucinsn_data[`INTOV];

	assign i_move2 = ucinsn_data[`MOVE2];
	assign i_wback2 = ucinsn_data[`WBACK2];

	assign i_fpdok = ucinsn_data[`FPDOK];
	assign i_stepoff = ucinsn_data[58:47];
	assign i_time = ucinsn_data[46:37];

	assign a_argcode = ucargs_data[2:0];
	assign a_argsz = ucargs_data[4:3];
	assign a_emul = ucargs_data[5];
	assign a_last = ucargs_data[6];
	assign a_octa = ucargs_data[7];
	assign a_arg = ucargs_data[15:8];
	assign a_rargno = ucargs_data[18:16];
	assign a_wargno = ucargs_data[19];
	assign a_fpu = ucargs_data[20];
	assign a_fmt = ucargs_data[23:21];

endmodule
