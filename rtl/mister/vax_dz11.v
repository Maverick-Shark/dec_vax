//============================================================================
//  vax_dz11.v - a DZ11 asynchronous multiplexer (eight lines) on the
//  DW780's Unibus, as DEC describes it in the DZ11 User's Guide
//  (EK-DZ110-UG-002) and Technical Manual (EK-DZ110-TM-002). Line 0 is a
//  real serial line (the MiSTer UART, vax_system.v). Lines 1-7 are the
//  terminals of vax_dzmb.v, which hands characters over instead of bits:
//  one takes as long as its bits would on the line, and arrives with them
//  as the line's own LPR has them, so the terminal at the other end is
//  always set as the VAX has set the line.
//
//  Registers at BASE (760100, the first DZ11 of 4.3BSD's, NetBSD's and
//  VMS's configurations), vector VEC (300: receiver, 304: transmitter),
//  BR5:
//
//    +0 CSR   <15> TRDY, <14> TIE, <13> SA, <12> SAE, <10:8> TLINE,
//             <7> RDONE, <6> RIE, <5> MSE, <4> CLR, <3> MAINT. CLR fires
//             a 15 us master clear: the silo, the UARTs (receivers off,
//             transmitters idle), the CSR, the line enables and the break
//             bits are cleared, and CLR reads 1 until it is over. DTR and
//             the modem status are left alone.
//    +2 RBUF  (read) <15> DATA VALID, <14> OVRN, <13> FE, <12> PE, <10:8>
//             the line, <7:0> the character (bits above its length 0).
//             Every read takes the character out of the silo (64 deep).
//       LPR   (write, words only) <12> RCVR ON, <11:8> the speed, <7>
//             odd parity, <6> parity enable, <5> two stop bits (1.5 for
//             5-bit characters: two here), <4:3> the length, 5-8 bits,
//             <2:0> the line.
//    +4 TCR   <15:8> DTR (only INIT clears it), <7:0> line enable.
//    +6 MSR   (read) <15:8> carrier (CO), <7:0> ring (RI): line 0's
//             carrier is co0, and it has no ring.
//       TDR   (write) <15:8> break, <7:0> TBUF, the character for TLINE.
//
//  Transmitting. Each line's UART has a holding register and a shift
//  register: a line is ready when it is enabled and its holding register
//  is empty, which it is again as soon as the character goes to the
//  shift register, so a line sends back to back. The scanner (MSE set)
//  looks for a ready line, the one after the last it found first; it
//  shows it in TLINE with TRDY, and stops there until TBUF is written
//  (the character goes to that line) or the line is disabled. A new
//  line comes 1.9 us after that at the soonest (the manual's figure).
//
//  Receiving. A character a line's UART receives (its receiver on, RCVR
//  ON) waits in the UART until the receiver scanner (MSE set) moves it
//  into the silo; a second one before that overruns: the first is lost
//  and the second goes on with OVRN. The silo shows its first character
//  in RBUF with RDONE; a read takes it out and clears RDONE, which comes
//  back when the next character reaches the output (1 us here), so
//  every character makes its own RDONE. SA is set by the 16th character
//  into the silo since RBUF was last read; reading RBUF clears it.
//
//  MAINT turns every line around: each transmitter's serial output is
//  its own receiver's input (it still goes out on the line too); break
//  then has no effect.
//
//  Interrupts on BR5, one for each time a condition becomes true, as
//  DEC's DC003 interrupt chip gives them: the receiver at VEC when RIE
//  and (SAE ? SA : RDONE), the transmitter at VEC + 4 when TIE and TRDY,
//  the receiver first when both are waiting. Clearing the enable takes
//  its request back. (4.3BSD's dzprobe takes one transmitter interrupt
//  and returns with TRDY still set.)
//
//  Speeds (code: baud): 0 50, 1 75, 2 110, 3 134.5, 4 150, 5 300, 6 600,
//  7 1200, 8 1800, 9 2000, 10 2400, 11 3600, 12 4800, 13 7200, 14 9600;
//  15 is "not used" on the DZ11: 19200 here, which 4.3BSD's driver asks
//  for EXTA.
//
//  Lines 1-7, the other end: a character that has gone out of line lt_line
//  is lt_ch, with lt_stb for a clock (none while the line sends a break).
//  Characters to receive wait there, one for each line that has lr_v; the
//  receiver of line lr_line takes lr_ch with lr_ack when it is free for
//  the next, and has it a frame's time later. lr_ch<8> is a break: a
//  character 0 with a framing error. What comes while RCVR ON is off is
//  lost, at the line's speed.
//
//  Based on Akio Itoh's arty_dz11.v, the DZ11 of his Arty S7 port of this
//  core (itoh5588/dec_vax, branch arty-s7): its registers and bus side,
//  line 0's UART and the interrupt requests. Changed here after DEC's
//  manuals: the master clear (15 us, the line enables and breaks, CLR
//  reads 1), the UARTs' holding registers and overrun, RDONE for every
//  character, the scanner's 1.9 us, every line's own speed and format,
//  the maintenance loop, break on line 0, the modem lines of line 0.
//
//  Copyright (c) 2026 Akio Itoh (arty_dz11.v)
//  Part of the MiSTer port of r-vax (VAX CPU in Verilog by Anders Magnusson).
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_dz11 #(
	parameter        CLK_HZ = 50000000,
	parameter [17:0] BASE   = 18'o760100,
	parameter [15:0] VEC    = 16'o300
) (
	input             clk,
	input             rst,

	// the Unibus, device side (vax_uba.v)
	input      [17:0] ub_a,
	input       [1:0] ub_c,
	input      [15:0] ub_d,
	input             ub_msyn,
	output reg        ub_ssyn,
	output reg [15:0] ub_rd,
	output      [3:0] ub_br,
	input       [3:0] ub_bg,
	output reg        ub_intr,
	output reg [15:0] ub_vec,
	input             ub_init,

	// line 0
	output            txd,
	input             rxd,
	output            dtr0,          // its DTR (TCR<8>)
	input             co0,           // its carrier (MSR<8>)

	// lines 1-7, a character at a time
	output reg        lt_stb,
	output reg  [2:0] lt_line,
	output reg  [7:0] lt_ch,
	input       [7:1] lr_v,
	output      [2:0] lr_line,
	input       [8:0] lr_ch,
	output            lr_ack,
	input       [7:1] co,            // carrier (MSR<15:9>)
	input       [7:1] ri,            // ring (MSR<7:1>)

	// what every line is set to: the speeds (code, four bits a line),
	// RCVR ON, the line enables, the breaks and DTR
	output     [63:0] lines
);

	// ------------------------------------------------------------ timing
	localparam integer T_SSYN = CLK_HZ / 4000000;          // 250 ns to SSYN
	localparam integer T_CLR  = CLK_HZ / 1000000 * 15;     // master clear
	localparam integer T_SCAN = CLK_HZ / 1000000 * 19 / 10;// 1.9 us
	localparam integer T_FALL = CLK_HZ / 1000000;          // silo: 1 us

	function [19:0] bitclks;                // clocks a bit
		input [3:0] code;
		case (code)
		4'd0:  bitclks = CLK_HZ / 50;
		4'd1:  bitclks = CLK_HZ / 75;
		4'd2:  bitclks = CLK_HZ / 110;
		4'd3:  bitclks = (CLK_HZ * 2) / 269;
		4'd4:  bitclks = CLK_HZ / 150;
		4'd5:  bitclks = CLK_HZ / 300;
		4'd6:  bitclks = CLK_HZ / 600;
		4'd7:  bitclks = CLK_HZ / 1200;
		4'd8:  bitclks = CLK_HZ / 1800;
		4'd9:  bitclks = CLK_HZ / 2000;
		4'd10: bitclks = CLK_HZ / 2400;
		4'd11: bitclks = CLK_HZ / 3600;
		4'd12: bitclks = CLK_HZ / 4800;
		4'd13: bitclks = CLK_HZ / 7200;
		4'd14: bitclks = CLK_HZ / 9600;
		default: bitclks = CLK_HZ / 19200;
		endcase
	endfunction

	function [15:0] bitturns;               // a bit, in turns of 16 clocks
		input [3:0] code;
		case (code)
		4'd0:  bitturns = (CLK_HZ / 16 +   25) / 50;
		4'd1:  bitturns = (CLK_HZ / 16 +   37) / 75;
		4'd2:  bitturns = (CLK_HZ / 16 +   55) / 110;
		4'd3:  bitturns = (CLK_HZ /  8 +  134) / 269;
		4'd4:  bitturns = (CLK_HZ / 16 +   75) / 150;
		4'd5:  bitturns = (CLK_HZ / 16 +  150) / 300;
		4'd6:  bitturns = (CLK_HZ / 16 +  300) / 600;
		4'd7:  bitturns = (CLK_HZ / 16 +  600) / 1200;
		4'd8:  bitturns = (CLK_HZ / 16 +  900) / 1800;
		4'd9:  bitturns = (CLK_HZ / 16 + 1000) / 2000;
		4'd10: bitturns = (CLK_HZ / 16 + 1200) / 2400;
		4'd11: bitturns = (CLK_HZ / 16 + 1800) / 3600;
		4'd12: bitturns = (CLK_HZ / 16 + 2400) / 4800;
		4'd13: bitturns = (CLK_HZ / 16 + 3600) / 7200;
		4'd14: bitturns = (CLK_HZ / 16 + 4800) / 9600;
		default: bitturns = (CLK_HZ / 16 + 9600) / 19200;
		endcase
	endfunction

	// bits in a frame: start, 5-8 data, parity, 1 or 2 stop
	function [3:0] framebits;
		input [1:0] len;
		input       pen;
		input       stop2;
		framebits = 4'd7 + {2'd0, len} + {3'd0, pen} + {3'd0, stop2};
	endfunction

	function par;                           // even parity of the used bits
		input [7:0] c;
		input [1:0] len;
		case (len)
		2'd0: par = ^c[4:0];
		2'd1: par = ^c[5:0];
		2'd2: par = ^c[6:0];
		default: par = ^c[7:0];
		endcase
	endfunction

	function [7:0] lmask;                   // the bits of a character
		input [1:0] len;
		case (len)
		2'd0: lmask = 8'h1F;
		2'd1: lmask = 8'h3F;
		2'd2: lmask = 8'h7F;
		default: lmask = 8'hFF;
		endcase
	endfunction

	// ------------------------------------------------------------ registers
	reg        tie, sae, rie, mse, maint;
	reg        trdy;
	reg  [2:0] tline;
	reg        sa;
	reg  [4:0] sacnt;                       // characters since RBUF read
	reg  [7:0] lenab, dtr, brk;
	reg [9:0]  clr_t;                       // master clear: clocks left
	wire       clring = clr_t != 10'd0;

	// the line parameters (LPR)
	reg  [3:0] spd [0:7];
	reg  [1:0] len [0:7];
	reg  [7:0] pen, odd, stop2, rcvon;

	// ------------------------------------------------------------ the bus
	wire        sel = ub_msyn && (ub_a[17:3] == BASE[17:3]);
	reg   [4:0] s_t;
	wire        wr  = ub_c[1];              // DATO, DATOB
	wire        wlo = wr && (!ub_c[0] || !ub_a[0]);
	wire        whi = wr && (!ub_c[0] ||  ub_a[0]);
	wire        cyc = sel && !ub_ssyn && s_t == T_SSYN[4:0];  // this clock
	wire  [1:0] reg_n = ub_a[2:1];

	// TDR: the character for TLINE, this clock
	wire        tbuf_wr = cyc && reg_n == 2'd3 && wlo && trdy && !clring;
	wire  [7:0] tbuf    = ub_d[7:0];

	// ------------------------------------------------------------ transmitters
	// line k: holding register thr[k] (full: thf[k]), shift register busy
	// tsb[k]; line 0 shifts out on txd
	reg  [7:0] thr [0:7];
	reg  [7:0] thf;
	reg  [7:0] tsb;

	// line 0's shifter
	reg [11:0] t0_sh;
	reg  [3:0] t0_n;
	reg [19:0] t0_t;
	reg        t0_d;                        // the serial output
	assign txd  = (brk[0] && !maint) ? 1'b0 : t0_d;
	assign dtr0 = dtr[0];

	// the frame of a character, LSB first: start, data, parity, stops (1s)
	function [11:0] frame;
		input [7:0] c;
		input [1:0] l;
		input       pe;
		input       od;
		reg  [11:0] f;
		begin
			f = 12'hFFF;
			case (l)
			2'd0: f[5:0] = {c[4:0], 1'b0};
			2'd1: f[6:0] = {c[5:0], 1'b0};
			2'd2: f[7:0] = {c[6:0], 1'b0};
			default: f[8:0] = {c[7:0], 1'b0};
			endcase
			if (pe)
				f[4'd6 + {2'd0, l}] = par(c, l) ^ od;
			frame = f;
		end
	endfunction

	// ------------------------------------------------------------ receivers
	// line k's UART: the character received rhr[k], ready rdr[k], with its
	// overrun, framing and parity error bits
	reg  [7:0] rhr [0:7];
	reg  [7:0] rdr, ror, rfe, rpe;

	// line 0's receiver: from rxd, or from its own transmitter (MAINT)
	reg  [2:0] rx_s;
	wire       rx_in = maint ? t0_d : rx_s[2];
	reg        rx_on;                       // in a frame
	reg        rx_mark;                     // the line was marking since
	reg [19:0] rx_t;
	reg  [3:0] rx_i;                        // 0 start, 1.. data, parity, stop
	reg  [7:0] rx_c;
	reg        rx_p;
	wire [3:0] rx_db = {2'b00, len[0]} + 4'd5;

	// ------------------------------------------------------------ lines 1-7
	// Their transmitters and receivers take the time of their bits in one
	// engine, which looks at each of them every sixteen clocks: slot<3> the
	// receiver, <2:0> the line. What it keeps of each: the bits left of the
	// frame, the turns left of this one, the character (<8>: a break).
	reg   [3:0] slot;
	wire  [2:0] sk   = slot[2:0];
	(* ramstyle = "MLAB, no_rw_check" *) reg [28:0] lst [0:15];
	wire [28:0] ls   = lst[slot];
	wire  [3:0] ls_n = ls[28:25];
	wire [15:0] ls_t = ls[24:9];
	reg   [7:0] rsb;                        // receiving (tsb: sending)
	wire        srun = !(rst || ub_init || clring) && sk != 3'd0;
	wire        sbsy = slot[3] ? rsb[sk] : tsb[sk];
	wire        sget = srun && !sbsy &&     // a character to begin with
	                   (slot[3] ? lr_v[sk] :
	                    thf[sk] && !(tbuf_wr && tline == sk));
	wire        snxt = ls_t <= 16'd1;       // the bit's last turn
	wire        send = srun && sbsy && snxt && ls_n == 4'd0;    // the frame's
	wire [15:0] sbit = bitturns(spd[sk]);
	wire  [3:0] sfrm = framebits(len[sk], pen[sk], stop2[sk]) - 4'd1;
	always @(posedge clk)
		lst[slot] <= sget ? {sfrm, sbit, slot[3] ? lr_ch : {1'b0, thr[sk]}} :
		             snxt ? {ls_n - 4'd1, sbit, ls[8:0]} :
		                    {ls_n, ls_t - 16'd1, ls[8:0]};
	// received: from the line, or with MAINT from the line's transmitter
	wire        sdep = send && rcvon[sk] && (slot[3] ^ maint);
	wire  [7:0] schr = ls[7:0] & lmask(len[sk]);
	assign lr_line = sk;
	assign lr_ack  = sget && slot[3];
	assign lines   = {spd[7], spd[6], spd[5], spd[4], spd[3], spd[2], spd[1],
	                  spd[0], rcvon, lenab, brk, dtr};

	// ------------------------------------------------------------ the silo
	reg [13:0] silo [0:63];                 // {OVRN, FE, PE, line, char}
	reg [13:0] s_head;                      // silo[s_rp], a clock later
	reg  [5:0] s_wp, s_rp;
	reg  [6:0] s_n;
	reg        rdone;
	reg  [6:0] fall_t;                      // RDONE comes back after it
	reg  [2:0] rscan;                       // the receiver scanner

	always @(posedge clk)
		s_head <= silo[s_rp];

	// ------------------------------------------------------------ interrupts
	wire rx_cond = rie && (sae ? sa : rdone);
	wire tx_cond = tie && trdy;
	reg  rx_cond_q, tx_cond_q;
	reg  rx_req, tx_req;
	reg  bg_wait;
	assign ub_br = (rx_req || tx_req) ? 4'b0010 : 4'b0000;   // BR5

	// the transmitter scanner
	reg  [2:0] tscan;
	reg  [6:0] scan_t;                      // the 1.9 us
	wire [7:0] tready = lenab & ~thf;

	wire [15:0] csr_r = {trdy, tie, sa, sae, 1'b0, tline, rdone, rie, mse,
	                     clring, maint, 3'b000};
	wire [15:0] rbuf_r = rdone ? {1'b1, s_head[13:11], 1'b0, s_head[10:0]}
	                           : 16'd0;
	wire [15:0] msr_r = {co, co0, ri, 1'b0};

	integer k;

	initial begin
		ub_ssyn = 1'b0; ub_intr = 1'b0; ub_rd = 16'd0; ub_vec = 16'd0;
		tie = 1'b0; sae = 1'b0; rie = 1'b0; mse = 1'b0; maint = 1'b0;
		trdy = 1'b0; tline = 3'd0; sa = 1'b0; sacnt = 5'd0;
		lenab = 8'd0; dtr = 8'd0; brk = 8'd0; clr_t = 10'd0;
		pen = 8'd0; odd = 8'd0; stop2 = 8'd0; rcvon = 8'd0;
		thf = 8'd0; tsb = 8'd0; rsb = 8'd0; slot = 4'd0;
		lt_stb = 1'b0; lt_line = 3'd0; lt_ch = 8'd0;
		t0_d = 1'b1; t0_n = 4'd0; t0_t = 20'd0;
		t0_sh = 12'hFFF;
		rdr = 8'd0; ror = 8'd0; rfe = 8'd0; rpe = 8'd0;
		rx_s = 3'b111; rx_on = 1'b0; rx_mark = 1'b0; rx_t = 20'd0;
		rx_i = 4'd0; rx_c = 8'd0; rx_p = 1'b0;
		s_wp = 6'd0; s_rp = 6'd0; s_n = 7'd0; rdone = 1'b0; fall_t = 7'd0;
		s_head = 14'd0;
		rscan = 3'd0; rx_cond_q = 1'b0; tx_cond_q = 1'b0;
		rx_req = 1'b0; tx_req = 1'b0; bg_wait = 1'b0;
		tscan = 3'd0; scan_t = 7'd0; s_t = 5'd0;
		for (k = 0; k < 8; k = k + 1) begin
			spd[k] = 4'd14; len[k] = 2'd3; thr[k] = 8'd0; rhr[k] = 8'd0;
		end
	end

	// within the clock only (blocking, on purpose)
	reg       pop;                          // RBUF read this clock
	reg [7:0] rnew;                         // lines that received this clock
	reg       s_ins;                        // a character into the silo

	reg rx_done;                            // line 0: a character
	reg [7:0] rx_ch;
	reg rx_fe, rx_pe;

	/* verilator lint_off BLKSEQ */
	always @(posedge clk) begin
		ub_intr <= 1'b0;
		pop      = 1'b0;
		rnew     = 8'd0;
		slot    <= slot + 4'd1;
		lt_stb  <= send && !slot[3] && !brk[sk];
		lt_line <= sk;
		lt_ch   <= schr;

		// -------------------------------------------- bus cycles
		if (rst || ub_init || !sel) begin
			ub_ssyn <= 1'b0;
			s_t     <= 5'd0;
		end else if (!ub_ssyn) begin
			if (s_t != T_SSYN[4:0])
				s_t <= s_t + 5'd1;
			else begin
				ub_ssyn <= 1'b1;
				case (reg_n)
				2'd0: ub_rd <= csr_r;
				2'd1: ub_rd <= rbuf_r;
				2'd2: ub_rd <= {dtr, lenab};
				default: ub_rd <= msr_r;
				endcase
				if (!wr && reg_n == 2'd1 && rdone)
					pop = 1'b1;
			end
		end

		if (rst || ub_init) begin
			// ---------------------------------------- INIT
			tie <= 1'b0; sae <= 1'b0; rie <= 1'b0; mse <= 1'b0;
			maint <= 1'b0; trdy <= 1'b0; tline <= 3'd0; sa <= 1'b0;
			sacnt <= 5'd0; lenab <= 8'd0; dtr <= 8'd0; brk <= 8'd0;
			clr_t <= 10'd0; rcvon <= 8'd0;
			thf <= 8'd0; tsb <= 8'd0; rsb <= 8'd0; t0_d <= 1'b1;
			rdr <= 8'd0; ror <= 8'd0;
			s_wp <= 6'd0; s_rp <= 6'd0; s_n <= 7'd0; rdone <= 1'b0;
			fall_t <= 7'd0; rscan <= 3'd0;
			rx_cond_q <= 1'b0; tx_cond_q <= 1'b0;
			rx_req <= 1'b0; tx_req <= 1'b0; bg_wait <= 1'b0;
			tscan <= 3'd0; scan_t <= 7'd0;
		end else if (clring) begin
			// ---------------------------------------- master clear
			clr_t <= clr_t - 10'd1;
			tie <= 1'b0; sae <= 1'b0; rie <= 1'b0; mse <= 1'b0;
			maint <= 1'b0; trdy <= 1'b0; tline <= 3'd0; sa <= 1'b0;
			sacnt <= 5'd0; lenab <= 8'd0; brk <= 8'd0; rcvon <= 8'd0;
			thf <= 8'd0; tsb <= 8'd0; rsb <= 8'd0; t0_d <= 1'b1;
			rdr <= 8'd0; ror <= 8'd0;
			s_wp <= 6'd0; s_rp <= 6'd0; s_n <= 7'd0; rdone <= 1'b0;
			fall_t <= 7'd0; rscan <= 3'd0;
			rx_req <= 1'b0; tx_req <= 1'b0;
			tscan <= 3'd0; scan_t <= 7'd0;
			if (cyc && reg_n == 2'd2 && whi)
				dtr <= ub_d[15:8];
		end else begin
			// ---------------------------------------- register writes
			if (cyc && wr)
				case (reg_n)
				2'd0: begin                     // CSR
					if (wlo) begin
						rie   <= ub_d[6];
						mse   <= ub_d[5];
						maint <= ub_d[3];
						if (ub_d[4])
							clr_t <= T_CLR[9:0];
					end
					if (whi) begin
						tie <= ub_d[14];
						sae <= ub_d[12];
					end
				end
				2'd1: if (!ub_c[0]) begin       // LPR, words only
					rcvon[ub_d[2:0]] <= ub_d[12];
					spd[ub_d[2:0]]   <= ub_d[11:8];
					odd[ub_d[2:0]]   <= ub_d[7];
					pen[ub_d[2:0]]   <= ub_d[6];
					stop2[ub_d[2:0]] <= ub_d[5];
					len[ub_d[2:0]]   <= ub_d[4:3];
				end
				2'd2: begin                     // TCR
					if (wlo) lenab <= ub_d[7:0];
					if (whi) dtr   <= ub_d[15:8];
				end
				default: begin                  // TDR
					if (whi) brk <= ub_d[15:8];
				end
				endcase

			// ---------------------------------------- transmitters
			if (tbuf_wr) begin
				thr[tline] <= tbuf;
				thf[tline] <= 1'b1;
			end

			// line 0: the holding register to the shifter
			if (!tsb[0]) begin
				if (thf[0] && !(tbuf_wr && tline == 3'd0)) begin
					t0_sh  <= frame(thr[0], len[0], pen[0], odd[0]) >> 1;
					t0_d   <= 1'b0;             // the start bit
					t0_n   <= framebits(len[0], pen[0], stop2[0]) - 4'd1;
					t0_t   <= bitclks(spd[0]);
					tsb[0] <= 1'b1;
					thf[0] <= 1'b0;
				end
			end else if (t0_t > 20'd1)
				t0_t <= t0_t - 20'd1;
			else if (t0_n == 4'd0) begin
				tsb[0] <= 1'b0;                 // the last stop bit is out
				t0_d   <= 1'b1;
			end else begin
				t0_d  <= t0_sh[0];
				t0_sh <= {1'b1, t0_sh[11:1]};
				t0_n  <= t0_n - 4'd1;
				t0_t  <= bitclks(spd[0]);
			end

			// lines 1-7
			if (sget) begin
				if (slot[3]) rsb[sk] <= 1'b1;
				else begin
					tsb[sk] <= 1'b1;
					thf[sk] <= 1'b0;
				end
			end
			if (send) begin
				if (slot[3]) rsb[sk] <= 1'b0;
				else tsb[sk] <= 1'b0;
			end
			if (sdep) begin
				rnew[sk] = 1'b1;
				rhr[sk] <= schr;
				rdr[sk] <= 1'b1;
				ror[sk] <= rdr[sk];
				rfe[sk] <= ls[8];
				rpe[sk] <= ls[8] && pen[sk] && odd[sk];
			end

			// ---------------------------------------- line 0's receiver
			if (rx_done && rcvon[0]) begin
				rnew[0] = 1'b1;
				rhr[0] <= rx_ch;
				rdr[0] <= 1'b1;
				ror[0] <= rdr[0];
				rfe[0] <= rx_fe;
				rpe[0] <= rx_pe;
			end

			// ---------------------------------------- the silo
			// the receiver scanner: one line a clock into the silo (a
			// line that receives this very clock waits for the next turn)
			s_ins = mse && rdr[rscan] && !rnew[rscan] &&
			        (s_n != 7'd64 || pop);
			if (mse)
				rscan <= rscan + 3'd1;
			if (s_ins) begin
					silo[s_wp] <= {ror[rscan], rfe[rscan], rpe[rscan],
					               rscan, rhr[rscan]};
					s_wp <= s_wp + 6'd1;
					rdr[rscan] <= 1'b0;
					ror[rscan] <= 1'b0;
					if (!pop && sacnt != 5'd16) begin
						sacnt <= sacnt + 5'd1;
						if (sacnt == 5'd15)
							sa <= 1'b1;
					end
			end
			// RDONE: the output of the silo; after a read, and for a
			// character into an empty silo, the next comes T_FALL later
			if (pop) begin
				s_rp   <= s_rp + 6'd1;
				rdone  <= 1'b0;
				fall_t <= T_FALL[6:0];
				sa     <= 1'b0;
				sacnt  <= 5'd0;
			end else if (s_ins && s_n == 7'd0)
				fall_t <= T_FALL[6:0];
			else if (fall_t != 7'd0)
				fall_t <= fall_t - 7'd1;
			else if (s_n != 7'd0)
				rdone <= 1'b1;
			s_n <= s_n + (s_ins ? 7'd1 : 7'd0) - (pop ? 7'd1 : 7'd0);

			// ---------------------------------------- the scanner
			if (!mse) begin
				trdy   <= 1'b0;
				scan_t <= 7'd0;
			end else if (trdy) begin
				if (tbuf_wr || !lenab[tline]) begin
					trdy   <= 1'b0;             // served, or disabled
					scan_t <= T_SCAN[6:0];
				end
			end else if (scan_t != 7'd0)
				scan_t <= scan_t - 7'd1;
			else begin
				tscan <= tscan + 3'd1;
				if (tready[tscan]) begin
					trdy  <= 1'b1;
					tline <= tscan;
				end
			end

			// ---------------------------------------- interrupts
			rx_cond_q <= rx_cond;
			tx_cond_q <= tx_cond;
			if (rx_cond && !rx_cond_q) rx_req <= 1'b1;
			if (tx_cond && !tx_cond_q) tx_req <= 1'b1;
			if (!rie) rx_req <= 1'b0;       // the enable off: taken back
			if (!tie) tx_req <= 1'b0;
			if (!ub_bg[1])
				bg_wait <= 1'b0;
			if ((rx_req || tx_req) && ub_bg[1] && !bg_wait) begin
				ub_intr <= 1'b1;
				bg_wait <= 1'b1;
				if (rx_req) begin
					ub_vec <= VEC;
					rx_req <= 1'b0;
				end else begin
					ub_vec <= VEC + 16'd4;
					tx_req <= 1'b0;
				end
			end
		end
	end
	/* verilator lint_on BLKSEQ */

	// ------------------------------------------------------------ line 0's receiver
	// a frame starts with a falling edge after the line was marking; the
	// bits are sampled in their middles
	always @(posedge clk) begin
		rx_s    <= {rx_s[1:0], rxd};
		rx_done <= 1'b0;
		if (rst || ub_init || clring || !rcvon[0]) begin
			rx_on   <= 1'b0;
			rx_mark <= 1'b0;
		end else if (!rx_on) begin
			if (rx_in)
				rx_mark <= 1'b1;
			else if (rx_mark) begin
				rx_on <= 1'b1;
				rx_t  <= bitclks(spd[0]) >> 1;
				rx_i  <= 4'd0;
				rx_c  <= 8'd0;
			end
		end else if (rx_t > 20'd1)
			rx_t <= rx_t - 20'd1;
		else begin
			rx_t <= bitclks(spd[0]);
			rx_i <= rx_i + 4'd1;
			if (rx_i == 4'd0) begin
				if (rx_in)
					rx_on <= 1'b0;          // a glitch, not a start bit
			end else if (rx_i <= rx_db)
				rx_c[rx_i - 4'd1] <= rx_in;
			else if (pen[0] && rx_i == rx_db + 4'd1)
				rx_p <= rx_in;
			else begin                      // the (first) stop bit
				rx_on   <= 1'b0;
				rx_mark <= rx_in;
				rx_done <= 1'b1;
				rx_ch   <= rx_c;
				rx_fe   <= !rx_in;
				rx_pe   <= pen[0] && (par(rx_c, len[0]) ^ odd[0] ^ rx_p);
			end
		end
	end

endmodule

`default_nettype wire
