/*
 * cons86.v - the VAX 8600 console registers RXCS, RXDB, TXCS and TXDB as
 * the console program presents them to the CPU while it runs (program I/O
 * mode): four lines behind one pair of transmit and receive registers, each
 * byte tagged with the line it goes to or comes from.
 *
 * Written for the MiSTer port of r-vax, after:
 *   - VAX Hardware Handbook, Volume 1 (1986), chapter 10, "VAX Privileged
 *     Registers", the VAX 8600 console registers: the formats of RXCS,
 *     RXDB, TXCS and TXDB, the line identification codes, and the logical
 *     console's requests and answers;
 *   - VAX 8600/8650 Console Software Specification (EY-4818E-DX-0001),
 *     chapter 10 (program I/O mode: the console multiplexes the CPU's bytes
 *     through TXDB to the enabled lines and passes bytes for the CPU through
 *     RXDB with their line's ID), 5.8 (CPU reboot requests), 9.1 (the COLD
 *     and WARM flags).
 *
 *   TXCS  <19:16> transmit enable mask, one bit per line, written only
 *               when <15> (write mask now) is set in the same write
 *         <11:8>  the line that is ready for a byte (F: none enabled)
 *         <7>     ready, <6> interrupt enable
 *   TXDB  <7:0>   a byte for the line TXCS<11:8> names
 *   RXCS  <19:16> data terminal ready, one bit per line, <7> done,
 *         <6> interrupt enable
 *   RXDB  <19:16> carrier, <11:8> the line the byte comes from,
 *         <7:0>   the byte
 *
 *   Lines: 0 console terminal, 1 remote services port, 2 environmental
 *   monitoring module (EMM), 3 logical console.
 *
 * Here:
 *   0  the console terminal: r-vax's serial line (constx, consrx) to the
 *      on-screen terminal and the MiSTer UART.
 *   1  the remote services port has no modem: always ready, its bytes are
 *      dropped, no carrier.
 *   2  there is no EMM: always ready, its bytes are dropped, no answers.
 *   3  the logical console: the requests below, answered at once.
 *   The CT, EMM and logical console lines are wired, not modem lines: RXDB
 *   reports their carrier (<16>, <18>, <19>) whatever RXCS<19:16> says.
 *
 * Logical console requests (a byte to line 3) and their answers (bytes from
 * line 3, the request's code first):
 *   02      reboot the CPU: the console halts it ("CPU reboot requested").
 *           The 8600's console then boots it again if its restart switch
 *           allows that; here the switch is at HALT: the processor stays
 *           halted, with the console halt code, and is booted again from
 *           the OSD.
 *   03, 04  clear the console's WARM (restart) / COLD (bootstrap) flag.
 *   10, 11  the WARM / COLD flag: 10 or 11, then 00 or 01.
 *   12      the microcode version: 12, then the version, low byte first.
 *   13      the memory array configuration: 13, the slots in use, one bit
 *           a slot (<0> slot 1), then the array types, slots 1-4 and
 *           slots 5-8, two bits a slot (01 a 16 MB array, 10 a 4 MB one):
 *           13, 03, 05, 00, the 32 MB as two 16 MB arrays in slots 1 and
 *           2. (The reference simulator sends the number of arrays first;
 *           DEC's EDKAX, test 6, reads that byte as the slot mask the
 *           8600's console sends and checks it against the types.)
 *   30      the snapshot files: 30, then 00 (neither is valid).
 *   31, 32  invalidate a snapshot file: there are none.
 *   70      cancel: answers not yet taken are dropped.
 *   20 (a console command string, used by diagnostics such as EDKAX) needs
 *   the console's command language and is not here: it gets no answer.
 * The console sets COLD when it begins a bootstrap (the OSD's Boot entry,
 * input boot).
 *
 * A write to CRBT reboots the console (Console Software Specification
 * 3.4.2, 5.10, 10.1.2): the T-11 prints "?Console Reboot Initiated" on the
 * console terminal and boots the console program again; that finds the CPU
 * running, goes back to program I/O mode and tells the CPU so through the
 * logical console: 40, "console reboot successful". In between nothing
 * serves the CPU: TXCS offers no line, typed characters wait, answers not
 * yet taken are gone, and TODR, which the console's kernel adds 1 to every
 * 10 ms, stands still (rebooting: intclk.v) until the console program,
 * running again, takes the time of year from its TOY clock - DEC's EDKAX
 * (test 4) checks that it stops. The reboot forces COLD and WARM off (9,
 * SET FLAGS). Here it takes REBOOT_CLKS clocks, 2 s; the 8600's console
 * took longer, loading its program from the RL02 again.
 *
 * The answers wait in a queue of eight bytes; the logical console takes a
 * request only while four more fit, which no request needs to wait for
 * unless the CPU stops reading. They go into RXDB as soon as it is empty,
 * before the console terminal's next character. What a program leaves
 * unread stays for the next reader; processor initialization drops it.
 *
 * TXCS<11:8> and <7> say which line the console offers the next byte to.
 * After a byte is written, or the mask, the console offers the first ready
 * enabled line in the order logical console, EMM, remote port, console
 * terminal (DEC's description gives no order). With no line enabled it
 * offers ID F, "no lines currently enabled", and sets <7> with it, with an
 * interrupt if enabled, as it does for a line: the CPU writes a new mask
 * only while <7> is set, and VMS's port driver, finding it clear, leaves
 * the mask for its transmit interrupt routine to write at the next
 * interrupt, which then has to come (VMS stops the console line with a mask
 * of 0 and starts it again with a new one at the next output; the
 * reference simulator works the same way). A byte written for ID F goes
 * nowhere and changes nothing. Processor initialization
 * clears the interrupt enables and RXCS and leaves the console terminal
 * enabled, as the console program has it for the programs that, like VMB,
 * write TXDB without setting the mask.
 *
 * While the CPU is halted (con) the console monitor has the registers: they
 * are the console terminal's line alone, as the 8600 console talks to its
 * terminal directly in console I/O mode, and the CPU's view of them waits,
 * unchanged, until the CPU runs again.
 *
 * Interrupts (IPL 14, SCB F8 receive and FC transmit, as before): requested
 * when RXCS<7> or TXCS<7> sets with its interrupt enable, or the enable is
 * set with it, and taken away by the CPU's acknowledge.
 *
 * SPDX-License-Identifier: BSD-2-Clause
 */

`timescale 1ns / 1ps
`default_nettype none
`include "ipr.vh"

module cons86 #(
	/* answer to the logical console's microcode version request: the 8600
	   console reported the version of the microcode files it had loaded;
	   this is the reference simulator's */
	parameter [15:0] UCODE_VER = 16'h0001,
	/* how long a console reboot (CRBT) takes, in clocks: 2 s at 50 MHz */
	parameter [27:0] REBOOT_CLKS = 28'd100000000
) (
	input		clk,
	input		rst,		/* processor initialization */
	input		con,		/* the CPU is halted: the console monitor */

	/* the CPU's IPR bus: register, write data, write strobe (one clock
	   for MTPR); rxdb_rd: RXDB has been read (MFPR, or the monitor) */
	input [6:0]	adr,
	input [31:0]	wdata,
	input		we,
	input		rxdb_rd,

	output [31:0]	rxcs,
	output [31:0]	rxdb,
	output [31:0]	txcs,

	input		tx_intack,
	input		rx_intack,
	output reg	tx_intreq,
	output reg	rx_intreq,

	input		boot,		/* the console begins a bootstrap */
	output reg	reboot,		/* CPU reboot request, one clock */
	output		rebooting,	/* the console reboots (CRBT): TODR
					   stands still */

	/*
	 * The VAX 8600's own console (rtl/mister/vax_csl.v), while csl is
	 * set: DEC's console program serves the lines, and the registers here
	 * are what the CPU shares with it, as in the 8600's CBUS RAM. A byte
	 * written to TXDB, or a new mask, waits in csl_txdb and csl_txm
	 * (csl_txev) with TXCS<7> clear, until csl_txset offers a line again;
	 * csl_rxset puts a byte into RXDB, and csl_rxev says when the CPU has
	 * taken it. The terminal's serial line is the console's.
	 */
	input		csl,
	input		csl_hold,	/* TODR stands still */
	output [7:0]	csl_chr,	/* a character typed */
	output		csl_chrdy,
	input		csl_chtake,
	input [7:0]	csl_out,	/* a character to show */
	input		csl_outwr,
	output		csl_outidle,
	output reg [7:0] csl_txdb,
	output [3:0]	csl_txm,
	output reg	csl_txev,
	output reg	csl_txdev,
	input [3:0]	csl_txid,
	input		csl_txset,
	output [3:0]	csl_dtr,
	output		csl_rxfull,
	output reg	csl_rxev,
	input [15:0]	csl_rx,
	input		csl_rxset,
	output reg	csl_crbt,

	output		tto_tx,
	input		tto_hold,	/* the terminal has no room */
	input		tti_rx
);
	/* the monitor has the registers: not with the 8600's console */
	wire		mon = con && !csl;
	localparam [3:0] ID_CT = 4'd0, ID_RS = 4'd1, ID_EMM = 4'd2, ID_LC = 4'd3,
	    ID_NONE = 4'hF;

	wire wr_txcs = we && adr == `IPR_TXCS;
	wire wr_txdb = we && adr == `IPR_TXDB;
	wire wr_rxcs = we && adr == `IPR_RXCS;
	wire wr_crbt = we && adr == `IPR_CRBT;

	/* TXCS: the mask, the line offered (tx_id, tx_rdy), the enable */
	reg	[3:0]	tx_mask, tx_id;
	reg		tx_rdy, tx_ie;

	/* ------------------------------------------------- console reboot */
	localparam [4:0] RB_LEN = 5'd29;
	localparam [8*29-1:0] RB_TEXT = { 8'h0D, 8'h0A,
	    "?Console Reboot Initiated", 8'h0D, 8'h0A };
	reg		rb;		/* the console is rebooting */
	reg	[27:0]	rb_cnt;
	reg	[4:0]	rb_msg;		/* the next byte of its message */
	initial begin
		rb = 1'b0;
		rb_cnt = 28'd0;
		rb_msg = RB_LEN;
	end
	wire		rb_start = !con && !csl && wr_crbt;
	wire		rb_done = rb && rb_cnt == 28'd0;
	assign rebooting = csl ? csl_hold : rb;

	/* ------------------------------------------------- console terminal */
	wire		ct_txrdy;
	/*
	 * TXCS<7>: the line offered can take the byte. The console terminal
	 * can be busy again by then: the monitor prints on it while the CPU is
	 * halted, so a program that goes on after the monitor's G sees the
	 * terminal ready only when it is.
	 */
	wire		tx_ready = tx_rdy && !rb &&
			    (csl || tx_id != ID_CT || ct_txrdy);
	/* the monitor writes the terminal directly; the CPU through line 0;
	   the 8600's console, for itself and for the CPU */
	wire		ct_wr = csl ? csl_outwr :
			    wr_txdb && (con || (tx_ready && tx_id == ID_CT));
	assign csl_outidle = ct_txrdy;

	/* the console's own message when it reboots */
	wire		rb_wr = rb && !con && rb_msg != RB_LEN && ct_txrdy;
	wire [7:0]	rb_byte = RB_TEXT[8 * (RB_LEN - 5'd1 - rb_msg) +: 8];

	constx ct_tx (
		.clk(clk),
		.rst(rst),
		.iprdb(csl ? csl_out : rb_wr ? rb_byte : wdata[7:0]),
		.wrtxdb(ct_wr || rb_wr),
		.hold(tto_hold),
		.rdy(ct_txrdy),
		.tto_tx(tto_tx)
	);

	always @(posedge clk)
		if (rst) begin
			rb <= 1'b0;
			rb_msg <= RB_LEN;
		end else if (rb_start) begin
			/* again if it was already rebooting: the PROM takes the
			   interrupt in its command loop too */
			rb <= 1'b1;
			rb_cnt <= REBOOT_CLKS;
			rb_msg <= 5'd0;
		end else begin
			if (rb) begin
				rb_cnt <= rb_cnt - 28'd1;
				if (rb_done)
					rb <= 1'b0;
			end
			if (rb_wr)
				rb_msg <= rb_msg + 5'd1;
		end

	wire		ct_rxdone;
	wire [7:0]	ct_rxdata;
	wire		ct_take;	/* the terminal's character is taken */

	consrx ct_rx (
		.clk(clk),
		.rst(rst),
		.rdrxdb(ct_take),
		.rdy(ct_rxdone),
		.rxdb(ct_rxdata),
		.tti_rx(tti_rx)
	);

	/* ---------------------------------------------- the logical console */
	reg		cold, warm;
	initial begin
		cold = 1'b0;
		warm = 1'b0;
	end

	reg	[7:0]	lcq [0:7];	/* answers not yet in RXDB */
	reg	[2:0]	lcq_wp, lcq_rp;
	reg	[3:0]	lcq_n;
	wire		lc_room = lcq_n <= 4'd4;	/* an answer of 4 fits */

	wire		lc_wr = !con && !csl && wr_txdb && tx_ready &&
			    tx_id == ID_LC;
	wire [7:0]	lc_fn = wdata[7:0];

	/* the answer to this clock's request: n bytes a0, a1, a2, a3 */
	reg	[2:0]	an;
	reg	[7:0]	a0, a1, a2, a3;
	reg		lc_flush;
	always @* begin
		an = 3'd0;
		a0 = 8'h00;
		a1 = 8'h00;
		a2 = 8'h00;
		a3 = 8'h00;
		lc_flush = 1'b0;
		if (lc_wr)
			case (lc_fn)
			8'h10: begin an = 3'd2; a0 = 8'h10; a1 = { 7'd0, warm }; end
			8'h11: begin an = 3'd2; a0 = 8'h11; a1 = { 7'd0, cold }; end
			8'h12: begin an = 3'd3; a0 = 8'h12; a1 = UCODE_VER[7:0];
			    a2 = UCODE_VER[15:8]; end
			8'h13: begin an = 3'd4; a0 = 8'h13; a1 = 8'h03;
			    a2 = 8'h05; a3 = 8'h00; end
			8'h30: begin an = 3'd2; a0 = 8'h30; a1 = 8'h00; end
			8'h70: lc_flush = 1'b1;
			default: ;
			endcase
		else if (rb_start)
			lc_flush = 1'b1;
		else if (rb_done) begin
			an = 3'd1;
			a0 = 8'h40;	/* console reboot successful */
		end
	end

	/* an answer byte goes into RXDB (before the terminal's next one) */
	reg		rx_done;
	wire		lc_pop = !con && !rx_done && lcq_n != 4'd0 && !lc_flush;

	always @(posedge clk) begin
		if (rst || lc_flush) begin
			lcq_wp <= 3'd0;
			lcq_rp <= 3'd0;
			lcq_n <= 4'd0;
		end else if (lc_pop) begin
			lcq_rp <= lcq_rp + 3'd1;
			lcq_n <= lcq_n - 4'd1;
		end
		/* a flush and the new answer can come in the same clock */
		if (!rst && an != 3'd0) begin
			lcq[(lc_flush ? 3'd0 : lcq_wp)] <= a0;
			lcq[(lc_flush ? 3'd0 : lcq_wp) + 3'd1] <= a1;
			lcq[(lc_flush ? 3'd0 : lcq_wp) + 3'd2] <= a2;
			lcq[(lc_flush ? 3'd0 : lcq_wp) + 3'd3] <= a3;
			lcq_wp <= (lc_flush ? 3'd0 : lcq_wp) + an;
			lcq_n <= (lc_flush ? 4'd0 : lcq_n) - { 3'd0, lc_pop } +
			    { 1'b0, an };
		end
	end

	always @(posedge clk) begin
		reboot <= lc_wr && lc_fn == 8'h02;
		if (boot)
			cold <= 1'b1;
		else if ((lc_wr && lc_fn == 8'h04) || rb_start)
			cold <= 1'b0;
		if ((lc_wr && lc_fn == 8'h03) || rb_start)
			warm <= 1'b0;
	end

	/* --------------------------------------------- transmit: TXCS, TXDB */
	/* lines that can take a byte now */
	wire [3:0]	cand = tx_mask & { lc_room, 1'b1, 1'b1, ct_txrdy };

	always @(posedge clk)
		if (rst) begin
			tx_mask <= 4'b0001;	/* the console terminal */
			tx_id <= ID_NONE;
			tx_rdy <= 1'b0;
			tx_ie <= 1'b0;
		end else if (!mon) begin
			if (csl && csl_txset) begin
				tx_id <= csl_txid;
				tx_rdy <= 1'b1;
			end else if (wr_txcs) begin
				tx_ie <= wdata[6];
				if (wdata[15]) begin
					/* a new mask: the console offers a line again */
					tx_mask <= wdata[19:16];
					tx_rdy <= 1'b0;
				end
			end else if (wr_txdb) begin
				/* the byte went to line tx_id (or nowhere if not
				   ready); for ID F the console has nothing to do */
				if (tx_id != ID_NONE)
					tx_rdy <= 1'b0;
			end else if (!tx_rdy && !rb && !csl) begin
				if (cand[3]) begin
					tx_id <= ID_LC;
					tx_rdy <= 1'b1;
				end else if (cand[2]) begin
					tx_id <= ID_EMM;
					tx_rdy <= 1'b1;
				end else if (cand[1]) begin
					tx_id <= ID_RS;
					tx_rdy <= 1'b1;
				end else if (cand[0]) begin
					tx_id <= ID_CT;
					tx_rdy <= 1'b1;
				end else if (tx_mask == 4'd0) begin
					tx_id <= ID_NONE;
					tx_rdy <= 1'b1;
				end
			end
		end

	initial { csl_txev, csl_txdev, csl_rxev, csl_crbt } = 4'd0;
	always @(posedge clk) begin
		csl_txev <= csl && ((wr_txcs && wdata[15]) || wr_txdb);
		csl_txdev <= csl && wr_txdb;
		csl_rxev <= csl && (wr_rxcs || rxdb_rd);
		csl_crbt <= csl && wr_crbt;
		if (wr_txdb)
			csl_txdb <= wdata[7:0];
	end
	assign csl_txm = tx_mask;

	/* ----------------------------------------------- receive: RXCS, RXDB */
	reg	[3:0]	rx_car;		/* the carriers (the 8600's console) */
	reg	[3:0]	rx_dtr, rx_id;
	reg	[7:0]	rx_data;
	reg		rx_ie, ct_take_d;

	/* the terminal's character comes into RXDB (the CPU's), or the
	   monitor reads it */
	wire		ct_load = !con && !csl && !rb && !rx_done && !lc_pop &&
			    ct_rxdone && !ct_take_d;
	assign ct_take = csl ? csl_chtake : con ? rxdb_rd : ct_load;
	assign csl_chr = ct_rxdata;
	assign csl_chrdy = ct_rxdone;
	assign csl_dtr = rx_dtr;
	assign csl_rxfull = rx_done;

	always @(posedge clk) begin
		ct_take_d <= ct_take;
		if (rst) begin
			rx_done <= 1'b0;
			rx_ie <= 1'b0;
			rx_dtr <= 4'd0;
		end else if (!mon) begin
			if (wr_rxcs) begin
				rx_ie <= wdata[6];
				rx_dtr <= wdata[19:16];
			end
			if (rxdb_rd)
				rx_done <= 1'b0;
			if (csl && csl_rxset) begin
				rx_done <= 1'b1;
				{ rx_car, rx_id, rx_data } <= csl_rx;
			end else if (lc_pop) begin
				rx_done <= 1'b1;
				rx_id <= ID_LC;
				rx_data <= lcq[lcq_rp];
			end else if (ct_load) begin
				rx_done <= 1'b1;
				rx_id <= ID_CT;
				rx_data <= ct_rxdata;
			end
		end
	end

	/* ------------------------------------------------------- interrupts */
	reg		tx_last, rx_last;
	always @(posedge clk)
		if (rst) begin
			tx_intreq <= 1'b0;
			rx_intreq <= 1'b0;
			tx_last <= 1'b0;
			rx_last <= 1'b0;
		end else if (!mon) begin
			if (tx_ready && tx_ie && !tx_last)
				tx_intreq <= 1'b1;
			else if (tx_intack)
				tx_intreq <= 1'b0;
			tx_last <= tx_ready && tx_ie;
			if (rx_done && rx_ie && !rx_last)
				rx_intreq <= 1'b1;
			else if (rx_intack)
				rx_intreq <= 1'b0;
			rx_last <= rx_done && rx_ie;
		end

	/* ------------------------------------------------------- read values */
	assign txcs = mon ? { 24'd0, ct_txrdy, 7'd0 } :
	    { 12'd0, tx_mask, 4'd0, tx_id, tx_ready, tx_ie, 6'd0 };
	assign rxcs = mon ? { 24'd0, ct_rxdone, 7'd0 } :
	    { 12'd0, rx_dtr, 8'd0, rx_done, rx_ie, 6'd0 };
	assign rxdb = mon ? { 24'd0, ct_rxdata } :
	    { 12'd0, csl ? rx_car : 4'b1101, 4'd0, rx_id, rx_data };

endmodule
