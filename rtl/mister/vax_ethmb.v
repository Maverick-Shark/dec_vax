//============================================================================
//  vax_ethmb.v - the DEUNA's network: a mailbox in the HPS's DDR3.
//
//  The FPGA has no network of its own; MiSTer's Linux has. The frames the
//  DEUNA sends go into a ring in the DDR3 the FPGA and the HPS share, where
//  a program on the HPS takes them to the wire, and that program leaves the
//  frames for the VAX in another ring. The arrangement is the one MiSTer's
//  own program uses for its workstation cores (the Alpha's, the Suns', the
//  SGIs' networks), with this core's name in it; tools/net/decvax_net.c is
//  the program for this core.
//
//  64 KB at physical address 1FF00000 of the HPS, which its Linux leaves
//  alone; quadwords, the low byte first:
//
//    0000 MAGIC  "VXETH001" while the DEUNA is there (the OSD), written
//                last; 0 otherwise
//    0008 GEN    one more each time the core puts the mailbox up
//    0010 TXW    frames the core has put into the transmit ring
//    0018 TXR    frames the HPS has taken out of it
//    0020 RXW    frames the HPS has put into the receive ring
//    0028 RXR    frames the core has taken out of it
//    0030 MAC    <63> 1, <62> the DEUNA is promiscuous, <47:0> its
//                physical address, the first byte in <47:40>
//    0038 PMAC   from the HPS: <63> valid, <62> the network is there,
//                <47:0> the address for the DEUNA's ROM
//    0040 OPT    <1:0> the network chosen in the OSD
//    1000        the transmit ring: 8 slots of 2 KB: <10:0> the length,
//                without the FCS; the frame from the slot's byte 8 on
//    5000        the receive ring: 16 slots, the length with the FCS
//
//  The counters are 32 bits and never go back: a ring holds the
//  difference of its two. A frame goes in before its length, the length
//  before the counter. Each side writes only its own words, but for two.
//  PMAC the core clears when it puts the mailbox up, and when the HPS has
//  left the transmit ring full for T_FULL clocks: nobody is there then.
//  OPT, which the core writes again every 32 looks as it does MAC, the HPS
//  overwrites to see whether the core is still there: MAGIC stays in the
//  memory when another core is loaded.
//  While PMAC does not say that the network is there, what the DEUNA sends
//  is gone at once, as on a cable with no one at its other end.
//
//  The frame port is vax_deuna.v's; a frame the DEUNA sends is taken while
//  one for it waits for its answer, as that port asks. The DDR3 is reached
//  a quadword at a time through MiSTer's DDRAM_* (an Avalon port to the
//  HPS's SDRAM controller), at the core's clock.
//
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_ethmb #(
	parameter [47:0] MAC    = 48'h01_4E_00_2B_00_08,  // 08-00-2B-00-4E-01 (byte 0 low)
	parameter [15:0] T_POLL = 16'd1000,               // clocks between looks at RXW
	parameter [23:0] T_FULL = 24'd5000000             // 100 ms
) (
	input  wire        clk,
	input  wire        rst,                // power-up
	input  wire        en,                 // the DEUNA is there
	input  wire  [1:0] net,                // the network the OSD asks for

	// the DEUNA (vax_deuna.v)
	output reg  [47:0] mac,                // its ROM's address
	input  wire [47:0] phys,               // its physical address
	input  wire        prom,               // promiscuous
	output reg  [11:0] fb_ad,
	output reg   [7:0] fb_wd,
	output reg         fb_we,
	input  wire  [7:0] fb_rd,
	input  wire        tx_req,
	input  wire [11:0] tx_len,
	output reg         tx_ack,
	output reg         rx_req,
	output reg  [11:0] rx_len,
	input  wire        rx_ack,

	// the DDR3 (MiSTer's DDRAM_*)
	input  wire        ddr_busy,
	output wire [28:0] ddr_addr,
	input  wire [63:0] ddr_dout,
	input  wire        ddr_dout_ready,
	output reg         ddr_rd,
	output wire [63:0] ddr_din,
	output reg         ddr_we
);

	localparam [63:0] MAGIC = 64'h5658_4554_4830_3031;   // VXETH001

	// quadwords of the mailbox
	localparam [12:0] W_MAGIC = 13'h000, W_GEN = 13'h001, W_TXW = 13'h002,
	                  W_TXR = 13'h003, W_RXW = 13'h004, W_RXR = 13'h005,
	                  W_MAC = 13'h006, W_PMAC = 13'h007, W_OPT = 13'h008;

	reg  [12:0] w;                           // the quadword of a reference
	reg  [63:0] q;                           // its data, both ways
	assign ddr_addr = { 16'h1FF0, w };       // 1FF00000 / 8
	assign ddr_din  = q;

	reg  [31:0] txw, rxr;
	reg         link;                        // PMAC says that there is a network
	reg         up;                          // the mailbox is up
	reg         rx_done;                     // the DEUNA has answered for a frame
	reg  [15:0] t_poll;
	reg   [4:0] turn;                        // what else a look does
	reg  [23:0] t_full;
	reg  [11:0] n, i;                        // the frame's bytes, the byte in hand
	reg         ph;                          // the buffer's read
	reg   [2:0] k;                           // the byte in its quadword

	localparam [4:0]
		S_IDLE = 5'd0,  S_RD   = 5'd1,  S_RDW  = 5'd2,  S_WR   = 5'd3,
		S_U0   = 5'd4,  S_U1   = 5'd5,  S_U2   = 5'd6,  S_U3   = 5'd7,
		S_U4   = 5'd8,  S_U5   = 5'd9,  S_U6   = 5'd10, S_U7   = 5'd11,
		S_U8   = 5'd12,
		S_T0   = 5'd13, S_T1   = 5'd14, S_T2   = 5'd15, S_T3   = 5'd16,
		S_T4   = 5'd17, S_T5   = 5'd18, S_T6   = 5'd19, S_T7   = 5'd20,
		S_R0   = 5'd21, S_R1   = 5'd22, S_R2   = 5'd23, S_R3   = 5'd24,
		S_R4   = 5'd25, S_H0   = 5'd26, S_TW   = 5'd27;
	reg   [4:0] st, ret;

	initial begin
		st = S_IDLE; ret = S_IDLE;
		up = 1'b0; link = 1'b0; mac = MAC;
		ddr_rd = 1'b0; ddr_we = 1'b0; fb_we = 1'b0;
		tx_ack = 1'b0; rx_req = 1'b0; rx_done = 1'b0;
		t_poll = 16'd0; turn = 5'd0; t_full = 24'd0;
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
		input [63:0] d;
		input  [4:0] nxt;
		begin
			w <= a;
			q <= d;
			ddr_we <= 1'b1;
			ret <= nxt;
			st <= S_WR;
		end
	endtask

	// the slots: 2 KB, 256 quadwords
	wire [12:0] tx_slot = { 2'b00, txw[2:0], 8'd0 } + 13'h200;
	wire [12:0] rx_slot = { 1'b0, rxr[3:0], 8'd0 } + 13'hA00;
	wire [15:0] tx_in   = txw[15:0] - q[15:0];  // in the transmit ring (q: TXR)
	wire [15:0] rx_in   = q[15:0] - rxr[15:0];  // in the receive ring (q: RXW)
	wire [11:0] il      = i - 12'd1;            // the last byte's place
	wire [12:0] iw      = { 4'd0, i[11:3] };
	wire        r_bad   = q[10:0] < 11'd18 || q[10:0] > 11'd1518;
	wire [63:0] macw    = { 1'b1, prom, 14'd0, phys[7:0], phys[15:8],
	                        phys[23:16], phys[31:24], phys[39:32],
	                        phys[47:40] };

	always @(posedge clk) begin
		fb_we  <= 1'b0;
		tx_ack <= 1'b0;
		if (t_poll != 16'd0)
			t_poll <= t_poll - 16'd1;
		if (rx_ack && rx_req) begin
			rx_req  <= 1'b0;
			rx_done <= 1'b1;
		end
		if (rst) begin
			st <= S_IDLE;
			up <= 1'b0;
			link <= 1'b0;
			mac <= MAC;
			ddr_rd <= 1'b0;
			ddr_we <= 1'b0;
			rx_req <= 1'b0;
			rx_done <= 1'b0;
		end else case (st)

		// ---------------------------------------------------- the DDR3
		S_RD: if (!ddr_busy) begin
			ddr_rd <= 1'b0;
			st <= S_RDW;
		end
		S_RDW: if (ddr_dout_ready) begin
			q  <= ddr_dout;
			st <= ret;
		end
		S_WR: if (!ddr_busy) begin
			ddr_we <= 1'b0;
			st <= ret;
		end

		// ---------------------------------------------------- main loop
		S_IDLE:
			if (tx_req && !tx_ack)
				st <= S_T0;
			else if (en != up)
				wr(W_MAGIC, 64'd0, S_U0);        // down while it changes
			else if (rx_done && !rx_req) begin
				rx_done <= 1'b0;
				t_poll <= 16'd0;                 // another one, perhaps
				rxr <= rxr + 32'd1;
				wr(W_RXR, { 32'd0, rxr + 32'd1 }, S_IDLE);
			end else if (up && t_poll == 16'd0) begin
				t_poll <= T_POLL;
				turn <= turn + 5'd1;
				case (turn)
				// now and then: what the HPS says, and what it should know
				5'd0:  rd(W_PMAC, S_H0);
				5'd8:  wr(W_MAC, macw, S_IDLE);
				5'd16: wr(W_OPT, { 62'd0, net }, S_IDLE);
				default: if (!rx_req) rd(W_RXW, S_R0);
				endcase
			end

		// ------------------------------------------------ up, or down
		S_U0: if (!en) begin
			up   <= 1'b0;
			link <= 1'b0;
			st   <= S_IDLE;
		end else
			rd(W_GEN, S_U1);
		S_U1: wr(W_GEN, { 32'd0, q[31:0] + 32'd1 }, S_U2);
		S_U2: rd(W_TXR, S_U3);                   // both rings empty
		S_U3: begin
			txw <= q[31:0];
			wr(W_TXW, { 32'd0, q[31:0] }, S_U4);
		end
		S_U4: rd(W_RXW, S_U5);
		S_U5: begin
			rxr <= q[31:0];
			rx_done <= 1'b0;
			wr(W_RXR, { 32'd0, q[31:0] }, S_U6);
		end
		S_U6: wr(W_PMAC, 64'd0, S_U7);           // nobody has answered yet
		S_U7: wr(W_MAC, macw, S_U8);
		S_U8: begin
			up <= 1'b1;
			turn <= 5'd16;                       // OPT next
			wr(W_MAGIC, MAGIC, S_IDLE);
		end

		// -------------------------------------------- what the HPS says
		S_H0: begin
			link <= q[63] && q[62];
			if (q[63])
				mac <= { q[7:0], q[15:8], q[23:16], q[31:24], q[39:32],
				         q[47:40] };
			st <= S_IDLE;
		end

		// ------------------------------- a frame the DEUNA sends (0-7FF)
		S_T0: begin
			n <= tx_len;
			i <= 12'd0;
			t_full <= T_FULL;
			if (link) rd(W_TXR, S_T1);
			else st <= S_T7;                     // nobody: gone
		end
		S_T1: begin
			t_full <= t_full - 24'd1;
			if (tx_in[15:3] == 13'd0) begin      // room for it
				fb_ad <= 12'd0;
				ph <= 1'b0;
				k  <= 3'd0;
				q  <= 64'd0;
				st <= S_T2;
			end else if (t_full == 24'd0) begin  // nobody takes them
				link <= 1'b0;
				wr(W_PMAC, 64'd0, S_T7);
			end else
				st <= S_TW;
		end
		S_TW: begin                              // look again, now and then
			t_full <= (t_full == 24'd0) ? 24'd0 : t_full - 24'd1;
			if (t_full[7:0] == 8'd0) rd(W_TXR, S_T1);
		end
		// a quadword out of the DEUNA's buffer, which takes a clock to read
		S_T2: begin
			ph <= !ph;
			if (ph) begin
				q  <= { fb_rd, q[63:8] };
				fb_ad <= fb_ad + 12'd1;
				i <= i + 12'd1;
				k <= k + 3'd1;
				if (k == 3'd7 || i + 12'd1 == n) st <= S_T3;
			end
		end
		S_T3: begin                              // (the last one: to its place)
			if (k == 3'd0) wr(tx_slot + 13'd1 + { 4'd0, il[11:3] }, q, S_T4);
			else begin
				q <= { 8'd0, q[63:8] };
				k <= k + 3'd1;
			end
		end
		S_T4: begin
			q <= 64'd0;
			if (i == n) wr(tx_slot, { 52'd0, n }, S_T5);
			else st <= S_T2;
		end
		S_T5: begin
			txw <= txw + 32'd1;
			wr(W_TXW, { 32'd0, txw + 32'd1 }, S_T7);
		end
		S_T7: begin
			tx_ack <= 1'b1;
			st <= S_T6;
		end
		S_T6: if (!tx_req) st <= S_IDLE;

		// ------------------------------------- a frame for it (800-FFF)
		S_R0: if (rx_in == 16'd0) st <= S_IDLE;
		else if (rx_in > 16'd16) begin           // not a ring's: start again
			rxr <= q[31:0];
			wr(W_RXR, { 32'd0, q[31:0] }, S_IDLE);
		end else
			rd(rx_slot, S_R1);
		S_R1: begin
			i <= 12'd0;
			n <= { 1'b0, q[10:0] } - 12'd4;      // no FCS there
			if (r_bad) begin
				rx_done <= 1'b1;                 // no frame: the next
				st <= S_IDLE;
			end else
				rd(rx_slot + 13'd1, S_R2);
		end
		S_R2: begin
			fb_we <= 1'b1;
			fb_ad <= { 1'b1, i[10:0] };
			fb_wd <= q[7:0];
			q <= { 8'd0, q[63:8] };
			i <= i + 12'd1;
			if (i + 12'd1 == n) st <= S_R4;
			else if (i[2:0] == 3'd7) st <= S_R3;
		end
		S_R3: rd(rx_slot + 13'd1 + iw, S_R2);
		S_R4: begin
			rx_len <= n;
			rx_req <= 1'b1;
			st <= S_IDLE;
		end
		default: st <= S_IDLE;
		endcase
	end

endmodule

`default_nettype wire
