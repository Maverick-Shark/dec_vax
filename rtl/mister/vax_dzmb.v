//============================================================================
//  vax_dzmb.v - the other end of the DZ11's lines 1-7: a mailbox in the
//  HPS's DDR3.
//
//  What hung on an 8600's DZ11 was terminals. Here a program on the HPS
//  (tools/net/decvax_tty.c) has them, one for each telnet session it takes,
//  and the characters go through the DDR3 the FPGA and the HPS share, beside
//  the DEUNA's frames (vax_ethmb.v).
//
//  64 KB at physical address 1FF10000 of the HPS, which its Linux leaves
//  alone; quadwords, the low byte first. A counter is a byte for each line,
//  line 0's in <7:0> (line 0 is not here, and its byte stays as it is):
//
//    0000 MAGIC  "VXTTY001", written again at every look
//    0008 GEN    one more each time the core puts the mailbox up
//    0010 TXW    characters put into each line's transmit ring
//    0018 TXR    characters the HPS has taken out of it
//    0020 RXW    characters the HPS has put into each line's receive ring
//    0028 RXR    characters taken out of it
//    0030 LINE   how the VAX has the lines, line 0 too, written at every
//                look: <7:0> DTR, <15:8> break, <23:16> line enable (TCR),
//                <31:24> RCVR ON, <63:32> the speeds, four bits a line
//    0038 MODEM  from the HPS: <7:0> carrier, <15:8> ring
//    1000        the transmit rings, 200 bytes (hex) for each line: 256
//                characters of 16 bits, <7:0>
//    2000        the receive rings, the same; <8> a break
//
//  A ring holds the difference of its two counters, 255 at most; the entry
//  goes in before its counter. Each side writes only its own words, but for
//  two: MODEM the core clears when it puts the mailbox up, and MAGIC the HPS
//  may clear, to see whether the core is still there: it stays in the memory
//  when another core is loaded.
//
//  A character the DZ11 has sent goes into the DDR3 at once, or is lost when
//  its line's ring is full: nobody takes them. Every T_POLL clocks this looks
//  for characters to receive, one for each line that has none waiting, and at
//  the carriers.
//
//  XOFF is obeyed here, by the end of its last bit: the VAX sends it when it
//  has room for a few characters more, and the program on the HPS may have
//  put more than those into the ring. Nothing is received after it until an
//  XON, or until the line's carrier goes.
//
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_dzmb #(
	parameter [15:0] T_POLL = 16'd10000       // clocks between looks: 200 us
) (
	input  wire        clk,
	input  wire        rst,                // power-up

	// the DZ11 (vax_dz11.v)
	input  wire        lt_stb,
	input  wire  [2:0] lt_line,
	input  wire  [7:0] lt_ch,
	output wire  [7:1] lr_v,
	input  wire  [2:0] lr_line,
	output wire  [8:0] lr_ch,
	input  wire        lr_ack,
	output reg   [7:1] co,
	output reg   [7:1] ri,
	input  wire [63:0] lines,

	// the DDR3, a quadword at a time (vax_ddrarb.v)
	input  wire        ddr_busy,
	output wire [28:0] ddr_addr,
	input  wire [63:0] ddr_dout,
	input  wire        ddr_dout_ready,
	output reg         ddr_rd,
	output reg  [63:0] ddr_din,
	output reg   [7:0] ddr_be,
	output reg         ddr_we
);

	localparam [63:0] MAGIC = 64'h5658_5454_5930_3031;   // VXTTY001

	// quadwords of the mailbox
	localparam [12:0] W_MAGIC = 13'h000, W_GEN = 13'h001, W_TXW = 13'h002,
	                  W_TXR = 13'h003, W_RXW = 13'h004, W_RXR = 13'h005,
	                  W_LINE = 13'h006, W_MODEM = 13'h007;

	reg  [12:0] w;                           // the quadword of a reference
	assign ddr_addr = { 16'h1FF1, w };       // 1FF10000 / 8
	reg  [63:0] q;                           // what was read, or to write
	reg   [2:0] ln;                          // the line in hand

	// a character of each line on its way out (tv), and one on its way in
	// (rv), which the line gets if it has not sent an XOFF
	localparam [7:0] XON = 8'h11, XOFF = 8'h13;
	reg   [7:1] rv, off;
	assign      lr_v = rv & ~off;
	always @(posedge clk) begin
		off <= off & co;
		if (lt_stb && lt_ch == XOFF) off[lt_line] <= co[lt_line];
		if (lt_stb && lt_ch == XON)  off[lt_line] <= 1'b0;
	end
	initial off = 7'd0;
	(* ramstyle = "MLAB, no_rw_check" *) reg [7:0] tc [0:7];
	(* ramstyle = "MLAB, no_rw_check" *) reg [8:0] rc [0:7];
	reg   [7:1] tv;
	wire  [7:0] tc_q = tc[ln];
	assign      lr_ch = rc[lr_line];
	always @(posedge clk)
		if (lt_stb) tc[lt_line] <= lt_ch;

	// this side's counters: <3> 0 the transmit rings' (TXW), 1 the receive
	// rings' (RXR)
	(* ramstyle = "MLAB, no_rw_check" *) reg [7:0] cnt [0:15];
	reg         dir;
	wire  [7:0] c = cnt[{dir, ln}];
	wire  [7:0] qb = q[{ln, 3'd0} +: 8];     // the line's byte in q
	reg         c_we;
	reg   [7:0] c_wd;
	always @(posedge clk)
		if (c_we) cnt[{dir, ln}] <= c_wd;

	reg         r_we;                        // a character into rc
	wire [15:0] re = ddr_dout[{c[1:0], 4'd0} +: 16];
	always @(posedge clk)
		if (r_we) rc[ln] <= re[8:0];

	// what a write puts there
	localparam [1:0] D_Q = 2'd0, D_CNT = 2'd1, D_CHR = 2'd2, D_MAG = 2'd3;
	reg   [1:0] ds;
	always @* case (ds)
		D_Q:     ddr_din = q;
		D_CNT:   ddr_din = {8{c}};
		D_CHR:   ddr_din = {4{8'd0, tc_q}};
		default: ddr_din = MAGIC;
	endcase

	reg         up;                          // the mailbox is up
	reg  [15:0] t_poll;

	localparam [4:0]
		S_IDLE = 5'd0,  S_RD   = 5'd1,  S_RDW  = 5'd2,  S_WR   = 5'd3,
		S_U0   = 5'd4,  S_U1   = 5'd5,  S_U2   = 5'd6,  S_U3   = 5'd7,
		S_U4   = 5'd8,  S_U5   = 5'd9,  S_U6   = 5'd10, S_U7   = 5'd11,
		S_T0   = 5'd12, S_T1   = 5'd13,
		S_P0   = 5'd14, S_P1   = 5'd15, S_P2   = 5'd16, S_P3   = 5'd17,
		S_M0   = 5'd18, S_M1   = 5'd19;
	reg   [4:0] st, ret;

	// a character to receive comes with the read's data
	always @* r_we = st == S_RDW && ddr_dout_ready && ret == S_P2;

	// the counters: loaded from q when the mailbox comes up, one more for a
	// character that has gone in or out
	always @* begin
		c_we = 1'b0;
		c_wd = c + 8'd1;
		case (st)
		S_U3, S_U5: begin c_we = 1'b1; c_wd = qb; end
		S_T1, S_P2: c_we = 1'b1;
		default: ;
		endcase
	end

	initial begin
		st = S_IDLE; ret = S_IDLE; up = 1'b0;
		ddr_rd = 1'b0; ddr_we = 1'b0;
		rv = 7'd0; tv = 7'd0; co = 7'd0; ri = 7'd0;
		ln = 3'd0; dir = 1'b0; t_poll = 16'd0;
	end

	task rd;
		input [12:0] a;
		input  [4:0] nxt;
		begin
			w <= a;
			ddr_rd <= 1'b1;
			ret <= nxt;
			st <= S_RD;
		end
	endtask

	task wr;
		input [12:0] a;
		input  [7:0] be;
		input  [1:0] d;
		input  [4:0] nxt;
		begin
			w <= a;
			ddr_be <= be;
			ds <= d;
			ddr_we <= 1'b1;
			ret <= nxt;
			st <= S_WR;
		end
	endtask

	always @(posedge clk) begin
		if (t_poll != 16'd0)
			t_poll <= t_poll - 16'd1;
		if (rst) begin
			st <= S_IDLE;
			up <= 1'b0;
			ddr_rd <= 1'b0;
			ddr_we <= 1'b0;
			rv <= 7'd0;
			tv <= 7'd0;
			co <= 7'd0;
			ri <= 7'd0;
			ln <= 3'd0;
			dir <= 1'b0;
		end else case (st)

		// ---------------------------------------------------- the DDR3
		S_RD: if (!ddr_busy) begin
			ddr_rd <= 1'b0;
			st <= S_RDW;
		end
		S_RDW: if (ddr_dout_ready) begin
			if (ret != S_P2) q <= ddr_dout;
			st <= ret;
		end
		S_WR: if (!ddr_busy) begin
			ddr_we <= 1'b0;
			st <= ret;
		end

		// ---------------------------------------------------- main loop
		S_IDLE: begin
			dir <= 1'b0;
			if (!up) begin
				q <= 64'd0;
				wr(W_MAGIC, 8'hFF, D_Q, S_U0);
			end else if (ln != 3'd0 && tv[ln])
				rd(W_TXR, S_T0);
			else begin
				ln <= ln + 3'd1;
				if (t_poll == 16'd0 && tv == 7'd0) begin
					t_poll <= T_POLL;
					st <= S_P0;
				end
			end
		end

		// ---------------------------------------------------- up
		S_U0: rd(W_GEN, S_U1);
		S_U1: begin
			q <= { 32'd0, q[31:0] + 32'd1 };
			wr(W_GEN, 8'hFF, D_Q, S_U2);
		end
		S_U2: begin                              // both rings empty
			ln <= 3'd0;
			rd(W_TXR, S_U3);
		end
		S_U3: begin                              // (a line a clock)
			ln <= ln + 3'd1;
			if (ln == 3'd7) wr(W_TXW, 8'hFF, D_Q, S_U4);
		end
		S_U4: begin
			dir <= 1'b1;
			rd(W_RXW, S_U5);
		end
		S_U5: begin
			ln <= ln + 3'd1;
			if (ln == 3'd7) wr(W_RXR, 8'hFF, D_Q, S_U6);
		end
		S_U6: begin                              // nobody there yet
			q <= 64'd0;
			wr(W_MODEM, 8'hFF, D_Q, S_U7);
		end
		S_U7: begin
			rv <= 7'd0;
			up <= 1'b1;
			t_poll <= 16'd0;
			st <= S_IDLE;
		end

		// ------------------------------- a character the line has sent
		S_T0: if (c - qb == 8'd255) begin        // nobody takes them
			tv[ln] <= 1'b0;
			st <= S_IDLE;
		end else
			wr(13'h200 + { 4'd0, ln, c[7:2] }, 8'd3 << { c[1:0], 1'b0 },
			   D_CHR, S_T1);
		S_T1: begin                              // (cnt: one more)
			tv[ln] <= 1'b0;
			wr(W_TXW, 8'd1 << ln, D_CNT, S_IDLE);
		end

		// ------------------- one to receive, for each line that has room
		S_P0: begin
			dir <= 1'b1;
			ln <= 3'd1;
			rd(W_RXW, S_P1);
		end
		S_P1: if (qb != c && !rv[ln])
			rd(13'h400 + { 4'd0, ln, c[7:2] }, S_P2);
		else if (ln == 3'd7)
			rd(W_MODEM, S_M0);
		else
			ln <= ln + 3'd1;
		S_P2: begin                              // (cnt: one more)
			rv[ln] <= 1'b1;
			wr(W_RXR, 8'd1 << ln, D_CNT, S_P3);
		end
		S_P3: if (ln == 3'd7)                    // (q is RXW still)
			rd(W_MODEM, S_M0);
		else begin
			ln <= ln + 3'd1;
			st <= S_P1;
		end

		// ------------------------- the carriers; how the VAX has the lines
		S_M0: begin
			co <= q[7:1];
			ri <= q[15:9];
			q  <= lines;
			wr(W_LINE, 8'hFF, D_Q, S_M1);
		end
		S_M1: wr(W_MAGIC, 8'hFF, D_MAG, S_IDLE);
		default: st <= S_IDLE;
		endcase

		if (lr_ack) rv[lr_line] <= 1'b0;
		if (lt_stb) tv[lt_line] <= 1'b1;
	end

endmodule

`default_nettype wire
