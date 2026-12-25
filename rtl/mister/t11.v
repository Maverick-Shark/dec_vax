//============================================================================
//  t11.v - the console processor: a PDP-11 with the DCT11's instructions, and
//  a second set of registers.
//
//  The VAX 8600's console module (L0201) is built around a DCT11, the
//  "T-11": a PDP-11 on a chip, with the base instruction set plus SOB, XOR,
//  SXT, MTPS, MFPS, RTT and MFPT, and none of EIS, memory management or bus
//  time-outs. This one runs the same programs (DEC's RT-11 and the console
//  program), and its instructions are as documented in the DCT11-AA User's
//  Guide (EK-DCT11-UG): SWAB clears V; JMP and JSR to a register trap to 4,
//  the other codes the chip does not have to 10; SOB, XOR and MFPT (4 in
//  R0) are there, MARK is not.
//
//  Two contexts share it, each with its own R0-R7 and condition codes:
//
//    context 0  the T-11: DEC's software. Its HALT stops it (halt0), as its
//               interrupts, its memory map and its registers in the I/O
//               page are all a matter of what is around it (vax_csl.v).
//    context 1  the module's firmware, which plays the hardware that
//               vax_csl.v does not build out of logic. It starts at 0 when
//               rst ends. WAIT leaves the machine to context 0 until ev1 is
//               set; while ev1 is set context 1 goes on. It takes no
//               interrupts, but start1, for a clock, makes it start at 0
//               again when the instruction under way is done.
//
//  The contexts change between instructions only, in one clock.
//
//  The disk controller (vax_uda.v) has another of these processors, without
//  DEC's software: context 1 runs the UDA50's firmware, context 0 that of
//  the terminal on the screen (vt_term.v).
//
//  In context 1, MFPI and MTPI reach the other context, as they reach the
//  previous mode's space on a bigger PDP-11: the operand of MFPI is taken
//  from context 0's registers (mode 0) or memory (alt) and pushed on context
//  1's stack, MTPI pops a word and writes it there. The address itself is
//  made with context 1's registers.
//
//  Bus: adr, we, be, dout, alt and fetch stand while stb is on, until the
//  clock with ack, which brings din for a read. The next access can follow
//  at once.
//
//  A register-to-register instruction takes 5 clocks with a memory that
//  answers in the second clock, a memory reference 2 or 3 more: 4 to 8
//  million instructions a second at 50 MHz, some ten times the T-11.
//
//  Written for the MiSTer port of r-vax.
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module t11 (
	input             clk,
	input             rst,

	// scheduling, looked at between instructions
	input             go0,          // context 0 may run
	input             ev1,          // there is work for context 1
	input             start1,       // one clock: context 1 starts again at 0
	output reg        ctx,          // the running context
	output reg        halt0,        // context 0 ran a HALT (one clock)

	// context 0's interrupt request: priority (0: none) and vector
	input       [2:0] irq_pri,
	input       [7:2] irq_vec,
	// context 0's priority, written by context 1 (a start from the PROM)
	input             psw0_we,
	input       [7:0] psw0_wd,
	output      [7:0] psw0_q,

	output reg [15:0] adr,
	output reg        stb,
	output reg        we,
	output      [1:0] be,
	output     [15:0] dout,
	output reg        alt,          // context 1 reaches context 0's memory
	output            fetch,        // the access reads an instruction
	input             ack,
	input      [15:0] din
);

	localparam [4:0]
	    S_RST   = 5'd0,             // context 1's PC := 0
	    S_FETCH = 5'd1,             // between instructions
	    S_IF    = 5'd2,             // the instruction comes
	    S_DEC   = 5'd3,             // decode; first operand's address
	    S_EA    = 5'd4,             // second operand's address
	    S_IND   = 5'd5,             // the address comes from memory
	    S_IX    = 5'd6,             // the index word comes
	    S_IX2   = 5'd7,             // address := register + index
	    S_RD    = 5'd8,             // the operand comes
	    S_EXE   = 5'd9,
	    S_WR    = 5'd10,            // the result goes to memory
	    S_PUSH  = 5'd11,            // SP := SP - 2, write TMP there
	    S_PUSHW = 5'd12,
	    S_POP   = 5'd13,            // read from SP, SP := SP + 2
	    S_POPW  = 5'd14,
	    S_J1    = 5'd15,            // JSR: TMP := the linkage register
	    S_J2    = 5'd16,            //      the linkage register := PC
	    S_J3    = 5'd17,            //      PC := SRC
	    S_T1    = 5'd18,            // trap: TMP := PSW
	    S_T2    = 5'd19,            //       TMP := PC
	    S_T3    = 5'd20,            //       read the vector
	    S_PCW   = 5'd21,            // PC := TMP
	    S_PSR   = 5'd22,            // the PSW comes
	    S_RTS   = 5'd23,            // the linkage register := TMP
	    S_SOB   = 5'd24;            // SOB's branch

	reg   [4:0] state;
	reg  [15:0] ir, src, tmp;
	reg         srcph;              // the operand on its way is the source
	reg         stage;              // which push or pop of a sequence
	reg   [7:2] vec;
	reg   [7:0] psw0;
	reg   [3:0] cc1;                // context 1's N Z V C
	reg         idle0, idle1;       // in WAIT
	reg         tt;                 // the trace trap comes before the next
	                                // instruction
	assign psw0_q = psw0;

	wire  [3:0] cc = ctx ? cc1 : psw0[3:0];
	wire        fN = cc[3], fZ = cc[2], fV = cc[1], fC = cc[0];

	// ------------------------------------------------------------- decoding
	wire  [2:0] op3 = ir[14:12];
	wire        dbl  = op3 != 3'd0 && op3 != 3'd7;
	wire        x7   = op3 == 3'd7 && !ir[15];
	wire        ixor = x7 && ir[11:9] == 3'd4;
	wire        isob = x7 && ir[11:9] == 3'd7;
	wire        g0   = op3 == 3'd0;
	wire        ibr  = g0 && !ir[11] && (ir[15] || ir[10:8] != 3'd0);
	wire        misc = ir[15:6] == 10'd0;           // 0000NN
	wire        ijmp = ir[15:6] == 10'd1;           // 0001DD
	wire        irts = ir[15:3] == 13'o00020;       // 00020R
	wire        icc  = ir[15:5] == 11'b00000000101; // 00024N-00027N
	wire        iswab = ir[15:6] == 10'd3;          // 0003DD
	wire        ijsr = ir[15:9] == 7'o004;          // 004RDD
	wire        iemt = ir[15:9] == 7'o104;          // 104NNN
	wire        s5   = g0 && ir[11:9] == 3'd5;      // .05NDD
	wire        s6   = g0 && ir[11:9] == 3'd6;      // .06NDD
	wire        shft = s6 && !ir[8];                // ROR ROL ASR ASL
	wire        imtps = s6 && ir[8:6] == 3'd4 && ir[15];
	wire        imfpi = s6 && ir[8:6] == 3'd5 && !ir[15] && ctx;
	wire        imtpi = s6 && ir[8:6] == 3'd6 && !ir[15] && ctx;
	wire        isxt = s6 && ir[8:6] == 3'd7 && !ir[15];
	wire        imfps = s6 && ir[8:6] == 3'd7 && ir[15];
	wire        sngl = s5 || shft || imtps || isxt || imfps || iswab;
	wire        isub = ir[15:12] == 4'o16;
	wire        byt  = ir[15] && !isub;             // a byte instruction
	wire        imov = op3 == 3'd1, icmp = op3 == 3'd2, ibit = op3 == 3'd3;
	wire        ibic = op3 == 3'd4, ibis = op3 == 3'd5, iadd = op3 == 3'd6;
	wire        iclr = s5 && ir[8:6] == 3'd0;
	wire        itst = s5 && ir[8:6] == 3'd7;

	// the operand is only written: it is not read first
	wire        noread = imov || iclr || isxt || imfps || ijmp || ijsr || imtpi;
	// nothing is written back
	wire        nowrite = icmp || ibit || itst || imtps;

	// ----------------------------------------------- the operand addressed
	wire        srcnow = state == S_DEC && (dbl || ixor);
	wire  [2:0] mode = ixor && srcnow ? 3'd0 : srcnow ? ir[11:9] : ir[5:3];
	wire  [2:0] rn   = srcnow ? ir[8:6] : ir[2:0];
	wire  [2:0] rn_r = srcph  ? ir[8:6] : ir[2:0];
	wire        m7_r = srcph  ? ir[9]   : ir[3];    // mode 7, not 6
	wire        dreg = ir[5:3] == 3'd0;
	wire        ea   = state == S_EA ||
	                   (state == S_DEC && (dbl || ixor || sngl || ijsr ||
	                                       ijmp || imfpi));
	wire        inc1 = ea && byt && rn < 3'd6 &&
	                   (mode == 3'd2 || mode == 3'd4);

	// ---------------------------------------------------- branch condition
	reg         taken;
	always @*
		case ({ ir[15], ir[10:9] })
		3'b000: taken = 1'b1;           // BR (BNE is 001, below)
		3'b001: taken = fZ;             // BNE, BEQ
		3'b010: taken = fN ^ fV;        // BGE, BLT
		3'b011: taken = fZ | (fN ^ fV); // BGT, BLE
		3'b100: taken = fN;             // BPL, BMI
		3'b101: taken = fC | fZ;        // BHI, BLOS
		3'b110: taken = fV;             // BVC, BVS
		3'b111: taken = fC;             // BCC, BCS
		endcase
	wire        branch = taken ~^ ir[8];

	// ----------------------------------------------------------- registers
	(* ramstyle = "MLAB, no_rw_check" *) reg [15:0] rf [0:15];
	integer i;
	initial for (i = 0; i < 16; i = i + 1) rf[i] = 16'd0;

	reg   [2:0] ra, wa;
	reg         rc, wc, rw;
	wire [15:0] rq = rf[{ rc, ra }];

	always @* begin
		rc = ctx;
		case (state)
		S_DEC, S_EA: begin
			// MFPI R: context 0's register
			ra = (state == S_DEC && (isob || irts)) ?
			         (isob ? ir[8:6] : ir[2:0]) :
			     (ea && mode < 3'd6) ? rn : 3'd7;
			if (imfpi && mode == 3'd0)
				rc = 1'b0;
		end
		S_IX2:          ra = rn_r;
		S_PUSH, S_POP:  ra = 3'd6;
		S_J1:           ra = ir[8:6];
		default:        ra = 3'd7;
		endcase
	end

	// ----------------------------------------------------------------- ALU
	localparam [2:0] B_SRC = 3'd0, B_TMP = 3'd1, B_INC = 3'd2, B_DEC = 3'd3,
	                 B_BR = 3'd4, B_SOB = 3'd5;
	localparam [1:0] A_RF = 2'd0, A_TMP = 2'd1, A_ADR = 2'd2, A_PSW = 2'd3;
	reg   [1:0] asel;
	reg   [2:0] bsel;
	reg         xi, xz, yi, yz, yo, cin;
	reg         logic_op;
	reg   [1:0] lop;                // 0 and, 1 and not, 2 or, 3 xor

	always @* begin
		// registers: + or - 1 or 2 (or + 0), the default
		asel = A_RF;
		bsel = B_INC;
		xi = 1'b0; xz = 1'b0; yi = 1'b0; yz = 1'b0; yo = 1'b0; cin = 1'b0;
		logic_op = 1'b0;
		lop = 2'd0;
		case (state)
		S_RST: begin xz = 1'b1; yz = 1'b1; end
		S_DEC, S_EA:
			if (ea) begin
				if (mode == 3'd0) yz = 1'b1;
				else if (mode == 3'd4 || mode == 3'd5) bsel = B_DEC;
			end else if (ibr) bsel = B_BR;
			else if (isob) bsel = B_DEC;
			else yz = 1'b1;
		S_IX2: bsel = B_TMP;
		S_PUSH: bsel = B_DEC;
		S_SOB: bsel = B_SOB;
		S_J1, S_J2, S_T2: yz = 1'b1;
		S_J3: begin xz = 1'b1; bsel = B_SRC; end
		S_T1: begin asel = A_PSW; yz = 1'b1; end
		S_PCW, S_RTS: begin asel = A_TMP; yz = 1'b1; end
		S_EXE: begin
			asel = A_TMP;
			bsel = B_SRC;
			if (ijmp || ijsr) begin
				asel = A_ADR; yz = 1'b1;
			end else if (imfps) begin
				asel = A_PSW; yz = 1'b1;
			end else if (imov || imtpi)
				xz = 1'b1;
			else if (icmp) begin
				xi = 1'b1; cin = 1'b1;
			end else if (iadd) begin
				yi = isub; cin = isub;
			end else if (dbl || ixor) begin
				logic_op = 1'b1;
				lop = ixor ? 2'd3 : ibis ? 2'd2 : ibic ? 2'd1 : 2'd0;
			end else if (s5) begin
				case (ir[8:6])
				3'd0: begin xz = 1'b1; yz = 1'b1; end   // CLR
				3'd1: begin xi = 1'b1; yz = 1'b1; end   // COM
				3'd2: begin yz = 1'b1; cin = 1'b1; end  // INC
				3'd3: yo = 1'b1;                        // DEC
				3'd4: begin xi = 1'b1; yz = 1'b1; cin = 1'b1; end
				3'd5: begin yz = 1'b1; cin = fC; end    // ADC
				3'd6: begin yo = 1'b1; cin = !fC; end   // SBC
				3'd7: yz = 1'b1;                        // TST
				endcase
			end else if (isxt) begin
				xz = 1'b1; yo = fN; yz = !fN;
			end else
				yz = 1'b1;
		end
		default: ;
		endcase
	end

	wire [15:0] a = asel == A_RF ? rq : asel == A_TMP ? tmp :
	                asel == A_ADR ? adr : { 8'd0, psw0[7:4], cc };
	reg  [15:0] b;
	always @*
		case (bsel)
		B_SRC:   b = src;
		B_TMP:   b = tmp;
		B_INC:   b = inc1 ? 16'h0001 : 16'h0002;
		B_DEC:   b = (inc1 || isob && state == S_DEC) ? 16'hFFFF : 16'hFFFE;
		B_BR:    b = { {7{ir[7]}}, ir[7:0], 1'b0 };
		default: b = { 9'h1FF, ~ir[5:0], 1'b1 };        // with cin: -2 n
		endcase

	wire [15:0] x = (xz ? 16'd0 : a) ^ {16{xi}};
	wire [15:0] y = yo ? 16'hFFFF : yz ? 16'd0 : b ^ {16{yi}};
	wire [16:0] sum = { 1'b0, x } + { 1'b0, y } +
	                  { 16'd0, cin | (bsel == B_SOB) };
	wire        c8  = sum[8] ^ x[8] ^ y[8];         // carry out of bit 7
	wire [15:0] lgc = lop == 2'd0 ? (a & b) : lop == 2'd1 ? (a & ~b) :
	                  lop == 2'd2 ? (a | b) : (a ^ b);

	// shifts: ir<7:6> ROR ROL ASR ASL
	wire        shin = ir[7] ? (!ir[6] && (byt ? tmp[7] : tmp[15])) : fC;
	wire [15:0] shr = byt ? { 8'd0, shin, tmp[7:1] } : { shin, tmp[15:1] };
	wire [15:0] shl = { tmp[14:0], shin };

	wire [15:0] res = state == S_EXE && iswab ? { tmp[7:0], tmp[15:8] } :
	                  state == S_EXE && shft  ? (ir[6] ? shl : shr) :
	                  logic_op ? lgc : sum[15:0];
	// what goes to a register: a byte leaves the high byte alone, but MOVB
	// and MFPS extend the sign
	wire        bres = state == S_EXE && byt;
	wire  [7:0] rhi = !bres ? res[15:8] :
	                  (imov || imfps) ? {8{res[7]}} : tmp[15:8];

	// condition codes
	wire        rn7  = (byt || iswab) ? res[7] : res[15];
	wire        rz   = res[7:0] == 8'd0 && (byt || iswab || res[15:8] == 8'd0);
	wire        cout = byt ? c8 : sum[16];
	wire        xs   = byt ? x[7] : x[15];
	wire        ys   = byt ? y[7] : y[15];
	wire        ovf  = xs == ys && rn7 != xs;
	wire        shc  = ir[6] ? (byt ? tmp[7] : tmp[15]) : tmp[0];
	reg   [3:0] ncc;
	always @* begin
		ncc = { rn7, rz, 1'b0, fC };            // logic, MOV, XOR, MFPS
		if (icmp || isub) ncc = { rn7, rz, ovf, !cout };
		else if (iadd) ncc = { rn7, rz, ovf, cout };
		else if (iswab) ncc = { rn7, rz, 2'b00 };
		else if (isxt) ncc = { fN, !fN, 1'b0, fC };
		else if (shft) ncc = { rn7, rz, rn7 ^ shc, shc };
		else if (s5)
			case (ir[8:6])
			3'd0: ncc = 4'b0100;                    // CLR
			3'd1: ncc = { rn7, rz, 2'b01 };         // COM
			3'd2, 3'd3: ncc = { rn7, rz, ovf, fC }; // INC, DEC
			3'd4, 3'd6: ncc = { rn7, rz, ovf, !cout }; // NEG, SBC
			3'd5: ncc = { rn7, rz, ovf, cout };     // ADC
			3'd7: ncc = { rn7, rz, 2'b00 };         // TST
			endcase
	end

	// --------------------------------------------------- the next context
	reg         again;              // start1, until the next S_FETCH
	wire        want1 = ev1 || !idle1;
	wire        irq   = irq_pri > psw0[7:5];
	wire        run0  = go0 && !halt0;
	wire        start = state == S_FETCH && !again && ctx == want1 &&
	                    (ctx || (run0 && !tt && !irq && !idle0));

	assign fetch = state == S_IF;
	assign dout  = byt && state == S_WR ? { tmp[7:0], tmp[7:0] } : tmp;
	assign be    = byt && (state == S_WR || state == S_RD) ?
	                   { adr[0], !adr[0] } : 2'b11;

	// register write
	always @* begin
		rw = 1'b0;
		wc = ctx;
		wa = ra;
		case (state)
		S_RST: begin rw = 1'b1; wc = 1'b1; wa = 3'd7; end
		S_FETCH: rw = start;
		S_DEC, S_EA:
			if (ea) rw = mode != 3'd0 && mode != 3'd1;
			else if (ibr) rw = branch;
			else if (isob) rw = 1'b1;
			else if (irts) begin rw = 1'b1; wa = 3'd7; end
			else if (misc && ir[5:0] == 6'd7) begin wa = 3'd0; rw = 1'b1; end
		S_EXE: begin
			wa = (ijmp || ijsr) ? 3'd7 : ir[2:0];
			if (imtpi) wc = 1'b0;
			rw = ijmp || (dreg && !nowrite && !ijsr);
		end
		S_PUSH, S_POP: rw = 1'b1;
		S_J2: begin rw = 1'b1; wa = ir[8:6]; end
		S_J3, S_PCW, S_SOB: rw = 1'b1;
		S_RTS: begin rw = 1'b1; wa = ir[2:0]; end
		default: ;
		endcase
	end
	wire        mfpt = state == S_DEC && misc && ir[5:0] == 6'd7;
	always @(posedge clk)
		if (rw)
			rf[{ wc, wa }] <= mfpt ? 16'd4 : { rhi, res[7:0] };

	// ---------------------------------------------------- the sequencer
	// an operand's address is known: read it, or go on
	wire        rdnext = srcnow || !noread;
	wire        rdnext_r = srcph || !noread;
	wire [15:0] opd = byt ? { 8'd0, adr[0] ? din[15:8] : din[7:0] } : din;

	initial begin
		state = S_RST;
		ctx = 1'b1;
		stb = 1'b0;
		we = 1'b0;
		alt = 1'b0;
		halt0 = 1'b0;
		idle0 = 1'b0;
		idle1 = 1'b0;
		tt = 1'b0;
		again = 1'b0;
		psw0 = 8'hE0;
		cc1 = 4'd0;
	end

	always @(posedge clk) begin
		halt0 <= 1'b0;
		if (psw0_we)
			psw0 <= psw0_wd;
		case (state)
		S_RST: state <= S_FETCH;

		S_FETCH: begin
			alt <= 1'b0;
			if (again) begin
				again <= 1'b0;
				ctx <= 1'b1;
				idle1 <= 1'b0;
				state <= S_RST;
			end else if (ctx != want1)
				ctx <= want1;
			else if (start) begin
				adr <= rq;
				stb <= 1'b1;
				we <= 1'b0;
				state <= S_IF;
				if (ctx)
					idle1 <= 1'b0;
				else
					tt <= psw0[4];
			end else if (!ctx && run0 && (tt || irq)) begin
				vec <= tt ? 6'o03 : irq_vec;            // 14 octal
				tt <= 1'b0;
				idle0 <= 1'b0;
				state <= S_T1;
			end
		end

		S_IF: if (ack) begin
			ir <= din;
			stb <= 1'b0;
			state <= S_DEC;
		end

		S_DEC, S_EA: begin
			stage <= 1'b0;
			if (ea) begin
				srcph <= srcnow;
				adr <= (mode == 3'd4 || mode == 3'd5) ? sum[15:0] : rq;
				case (mode)
				3'd0: begin
					if (srcnow) src <= rq; else tmp <= rq;
					state <= srcnow ? S_EA : imfpi ? S_PUSH : S_EXE;
					if (ijmp || ijsr) begin
						vec <= 6'o01;           // trap to 4
						state <= S_T1;
					end
				end
				3'd1, 3'd2, 3'd4: begin
					stb <= rdnext;
					alt <= imfpi;
					state <= rdnext ? S_RD : S_EXE;
				end
				3'd3, 3'd5: begin
					stb <= 1'b1;
					state <= S_IND;
				end
				3'd6, 3'd7: begin
					stb <= 1'b1;
					state <= S_IX;
				end
				endcase
			end else if (ibr)
				state <= S_FETCH;
			else if (isob)
				state <= sum[15:0] != 16'd0 ? S_SOB : S_FETCH;
			else if (irts || imtpi)
				state <= S_POP;
			else if (icc) begin
				state <= S_FETCH;
				if (ctx)
					cc1 <= ir[4] ? cc1 | ir[3:0] : cc1 & ~ir[3:0];
				else
					psw0[3:0] <= ir[4] ? cc | ir[3:0] : cc & ~ir[3:0];
			end else if (iemt) begin
				vec <= ir[8] ? 6'o07 : 6'o06;           // 34, 30
				state <= S_T1;
			end else if (misc)
				case (ir[5:0])
				6'd0: begin                             // HALT
					halt0 <= !ctx;
					state <= S_FETCH;
				end
				6'd1: begin                             // WAIT
					if (ctx) idle1 <= 1'b1; else idle0 <= 1'b1;
					state <= S_FETCH;
				end
				6'd2, 6'd6: state <= S_POP;             // RTI, RTT
				6'd3: begin vec <= 6'o03; state <= S_T1; end    // BPT
				6'd4: begin vec <= 6'o04; state <= S_T1; end    // IOT
				6'd5, 6'd7: state <= S_FETCH;           // RESET, MFPT
				default: begin vec <= 6'o02; state <= S_T1; end
				endcase
			else begin                              // reserved: trap to 10
				vec <= 6'o02;
				state <= S_T1;
			end
		end

		S_IND: if (ack) begin
			adr <= din;
			stb <= rdnext_r;
			alt <= imfpi;
			state <= rdnext_r ? S_RD : S_EXE;
		end

		S_IX: if (ack) begin
			tmp <= din;
			stb <= 1'b0;
			state <= S_IX2;
		end

		S_IX2: begin
			adr <= sum[15:0];
			stb <= m7_r || rdnext_r;
			alt <= imfpi && !m7_r;
			state <= m7_r ? S_IND : rdnext_r ? S_RD : S_EXE;
		end

		S_RD: if (ack) begin
			stb <= 1'b0;
			alt <= 1'b0;
			if (srcph) src <= opd; else tmp <= opd;
			state <= srcph ? S_EA : imfpi ? S_PUSH : S_EXE;
		end

		S_EXE: begin
			if (ijsr)
				src <= sum[15:0];
			else
				tmp <= res;
			if (!ijmp && !ijsr && !imtps && !imtpi) begin
				if (ctx) cc1 <= ncc; else psw0[3:0] <= ncc;
			end
			if (imtps) begin
				if (ctx) cc1 <= tmp[3:0];
				else psw0 <= { tmp[7:5], psw0[4], tmp[3:0] };
			end
			if (ijsr)
				state <= S_J1;
			else if (ijmp || dreg || nowrite)
				state <= S_FETCH;
			else begin
				stb <= 1'b1;
				we <= 1'b1;
				alt <= imtpi;
				state <= S_WR;
			end
		end

		S_WR: if (ack) begin
			stb <= 1'b0;
			we <= 1'b0;
			alt <= 1'b0;
			state <= S_FETCH;
		end

		S_PUSH: begin
			adr <= sum[15:0];
			stb <= 1'b1;
			we <= 1'b1;
			state <= S_PUSHW;
		end
		S_PUSHW: if (ack) begin
			stb <= 1'b0;
			we <= 1'b0;
			stage <= 1'b1;
			state <= trapping ? (stage ? S_T3 : S_T2) :
			         imfpi ? S_FETCH : S_J2;
		end

		S_POP: begin
			adr <= rq;
			stb <= 1'b1;
			state <= stage ? S_PSR : S_POPW;
		end
		S_POPW: if (ack) begin
			stb <= 1'b0;
			tmp <= din;
			if (imtpi) src <= din;
			stage <= 1'b1;
			state <= trapping ? S_PCW : imtpi ? S_EA :
			         irts ? S_RTS : S_PCW;
		end

		S_J1: begin tmp <= sum[15:0]; state <= S_PUSH; end
		S_J2: state <= S_J3;
		S_J3: state <= S_FETCH;

		S_T1: begin stage <= 1'b0; tmp <= sum[15:0]; state <= S_PUSH; end
		S_T2: begin tmp <= sum[15:0]; state <= S_PUSH; end
		S_T3: begin
			adr <= { 8'd0, vec, 2'b00 };
			stb <= 1'b1;
			state <= S_POPW;
		end
		S_PCW: begin
			if (trapping) begin
				adr[1] <= 1'b1;
				stb <= 1'b1;
				state <= S_PSR;
			end else
				state <= S_POP;                 // RTI, RTT: the PSW
		end
		S_PSR: if (ack) begin
			stb <= 1'b0;
			if (ctx) cc1 <= din[3:0]; else psw0 <= din[7:0];
			// RTI: a trace trap comes at once; RTT: after the next one
			tt <= !ctx && !trapping && ir[2:0] == 3'd2 && din[4];
			state <= S_FETCH;
		end

		S_RTS: state <= S_FETCH;
		S_SOB: state <= S_FETCH;
		default: state <= S_FETCH;
		endcase

		if (start1)
			again <= 1'b1;
		if (rst) begin
			state <= S_RST;
			ctx <= 1'b1;
			stb <= 1'b0;
			we <= 1'b0;
			alt <= 1'b0;
			idle0 <= 1'b0;
			idle1 <= 1'b0;
			tt <= 1'b0;
			again <= 1'b0;
			psw0 <= 8'hE0;
		end
	end

	// a trap or interrupt sequence is on, not the instruction in ir
	reg trapping;
	initial trapping = 1'b0;
	always @(posedge clk)
		if (rst || state == S_FETCH || state == S_RST) trapping <= 1'b0;
		else if (state == S_T1) trapping <= 1'b1;

endmodule

`default_nettype wire
