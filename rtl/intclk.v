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
/*
 * Interval clock logic.
 *
 * NICR (WO) keeps the starting point for the counter.
 * ICR (RO) counts up each microsecond until it wraps, then reloads from NICR.
 * ICCS (RW) keeps control/status bits;
 *	ERR (31) - clock overrun
 *	INT (7)	 - interrupt
 *	IE  (6) - interrupt enable
 *	SGL (5)	 - single step
 *	XFR (4) - load ICR
 *	RUN (0)	 - get auto increment
 *
 * wrnicr_i and wriccs_i are only set one clock cycle.
 */

`define	ERR	31
`define	INT	7
`define	IE	6
`define	SGL	5
`define	XFR	4
`define	RUN	0

module intclk(
	input		clk,
	input		rst,		/* processor initialization */
	output		intrq,

	output reg [31:0] icr, // ICR
	output [31:0]	todr,	// TODR

	input		wrnicr,
	input		wriccs,
	input		wrtodr,
	input		todr_ld,	/* the time-of-year at power-up (vax_toy.v) */
	input [31:0]	todr_in,
	input		todr_hold,	/* the console reboots (cons86.v) */

	input [31:0]	iprdb,

	output		err_o,
	output		int_o,
	output		ie_o,
	output		run_o
);

parameter CLKINIT =	8'h4f;	// 50MHz clock to microseconds: 79..128 = 50 states
parameter TODRCNTINIT =	15'h18f1; // 10 ms clock: 6385..16384 = 10000 us

	reg [31:0]	nicr;
	reg		running, error, inten, intreq;

	/* load NICR */
	always @(posedge clk)
		if (wrnicr)
			nicr <= iprdb;

	/* set ICCS bits; initialization clears RUN and IE (SRM) */
	always @(posedge clk) begin
		if (rst) begin
			running <= 1'b0;
			inten <= 1'b0;
		end else if (wriccs) begin
			running <= iprdb[`RUN];
			inten <= iprdb[`IE];
//$fdisplay(32'h80000002, "WRICCS: run %d ie %d xfr %d" , iprdb[`RUN], iprdb[`IE], iprdb[`XFR]);
		end

	end

	/*
	 * clock divider, counts up until bit7 set, then reloads
	 * with CLKINIT value.  Result is a microsecond clock.
	 */
	reg [7:0]	clkcnt;
	wire		uspulse;
	always @(posedge clk)
		if (clkcnt[7])
			clkcnt <= CLKINIT;
		else
			clkcnt <= clkcnt + 1;
	assign uspulse = clkcnt[7] & running;

	/*
	 * Counts to 10000, then increases TODR. This is a 10ms clock. It
	 * runs whatever the CPU does, and a processor initialization leaves
	 * it alone. At power-up it is 0, as the 8600's TOY clock with its
	 * battery run down; MiSTer's real-time clock then sets it once
	 * (todr_ld, vax_toy.v), as the battery would have kept it.
	 *
	 * The 8600's TODR is a longword in the console's memory that its
	 * kernel adds 1 to every 10 ms (Console Software Specification 1.1,
	 * 10.1.3). While the console reboots (todr_hold) nothing does: the
	 * CPU finds TODR standing still at what it was. The time of year goes
	 * on meanwhile (toy, the console's TOY clock), and TODR has it again
	 * when the console program runs again.
	 */
	reg [31:0]	toy, todr_held;
	reg		held;
	initial begin
		toy = 32'd0;
		held = 1'b0;
	end
	reg [14:0]	todrcnt;
	always @(posedge clk) begin
		if (todr_ld)
			toy <= todr_in;
		else if (wrtodr)
			toy <= iprdb;
		else if (clkcnt[7]) begin
			if (todrcnt[14]) begin
				todrcnt <= TODRCNTINIT;
				toy <= toy + 1;
			end else
				todrcnt <= todrcnt + 1;
		end
		held <= todr_hold;
		if (wrtodr)
			todr_held <= iprdb;
		else if (todr_hold && !held)
			todr_held <= toy;
	end
	assign todr = held ? todr_held : toy;

	/*
	 * Interval count register (SRM 8.x, interval clock): incremented
	 * every microsecond while RUN is set, or once by writing SGL with RUN
	 * clear. When an increment overflows, ICR is reloaded from NICR and
	 * INT is set (ERR too if INT still is). XFR loads ICR from NICR, which
	 * is not an overflow: ICR = FFFFFFFF interrupts at the next increment.
	 */
	wire [32:0]	nexticr;
	wire		icrstep, icrovf;
	assign nexticr = { 1'b0, icr } + 1;
	assign icrstep = uspulse || (wriccs && iprdb[`SGL] && !running);
	assign icrovf = icrstep && nexticr[32] && !(wriccs && iprdb[`XFR]);
	always @(posedge clk) begin
		if (wriccs && iprdb[`XFR])
			icr <= nicr;
		else if (icrstep)
			icr <= nexticr[32] ? nicr : nexticr[31:0];
	end

	/*
	 * Interrupts
	 */
	always @(posedge clk) begin
		if (wriccs && iprdb[`ERR])
			error <= 0;
		if (wriccs && iprdb[`INT])
			intreq <= 0;
		if (icrovf) begin
			intreq <= 1;
			if (intreq)
				error <= 1;
		end
		if (rst) begin
			/* no interval clock interrupt pending */
			intreq <= 0;
			error <= 0;
		end
	end

	assign intrq = intreq & inten;
	assign ie_o = inten;
	assign err_o = error;
	assign int_o = intreq;
	assign run_o = running;

endmodule
