//============================================================================
//  vax_uda.v - a UDA50-A, DEC's Unibus disk controller for the RA disks, on
//  the DW780's Unibus, at 772150, BR5, and four drives, each an image on the
//  SD card (the MiSTer HPS's block devices).
//
//  Sources: Storage System UNIBUS Port Description (AA-L621A-TK, 1982): the
//  port, IP and SA, the initialization, the rings, interrupts, purges, the
//  maintenance messages; Mass Storage Control Protocol, version 2.4.0
//  (1992): the commands, their end messages, status codes and unit states;
//  Storage System Diagnostics and Utilities Protocol (AA-L620A-TK); UDA50
//  Service Manual (EK-UDA50-SV-003), Maintenance Guide (AA-M185B-TC) and
//  User Guide (EK-UDA50-UG-003): addresses, model and microcode numbers,
//  command limit, burst, priority, error codes.
//
//  The UDA50 is a port and a disk server in microcode, run by its two bit
//  slice processors. Here the server is a program too, udafw.s, on a T-11
//  (t11.v, context 1): it does the initialization, the rings, the packets
//  and MSCP - what of it there is, and what is not, is written there - and
//  this module is the hardware around it:
//
//    the port       IP (772150): a write starts the initialization over,
//                   whatever the program was doing, and SA reads 0 at once;
//                   a read, which gives 0, has the program poll the command
//                   ring. SA (772152): what the program shows, or gets.
//    the interrupt  BR5, the vector that the host gave
//    DMA            of words between the program's memory and the Unibus;
//                   the bus is given back after each burst of the length the
//                   host asked for. A cycle without slave sync in 10 us
//                   (memory that is not there) ends it with an error.
//    the disks      blocks between the images and the program's memory, up
//                   to sixteen of 512 bytes at a time
//
//  The memory: 16 KB for the program and, from 40000 on, 16 KB more, two
//  buffers of sixteen blocks. The I/O page, from 100000, for context 1:
//
//    100000  read: what the host wrote to SA; write: what it reads there
//    100002  read: events and state
//              <0> the host wrote SA         <1> it read IP
//              <2> a millisecond has gone by <3> one of <15:12>
//              <4> no DMA is running         <5> no block transfer is
//              <6> the host has not taken the interrupt yet
//              <7> the last DMA met no slave sync
//              <8> the drives' mechanics take their time (mech)
//              <15:12> drives 3 to 0 have another image, or none
//            write: 1 clears <2:0>, <15:12>; <6> asks for an interrupt
//    100004  write: which of <5:0> wake the program from a WAIT
//            read: milliseconds
//    100006  write: the interrupt vector   read: unit 0's image, its size
//            in blocks <15:0>
//    100010  write: DMA, Unibus address <15:1>   read: size <30:16>, and
//            <15> the image is read only (and 40, 100, 140 further on, the
//            other units')
//    100012  write: <1:0> Unibus address <17:16>, <2> to the host,
//            <13:8> longwords of a burst, less one
//    100014  write: DMA, address in the memory
//    100016  write: DMA, how many words: it starts; read: how many are left
//    100020  write: block number <15:0>
//    100022  write: block number <23:16>
//    100024  write: a transfer of blocks: <1:0> drive, <2> to the disk,
//            <3> second buffer, <7:4> how many, less one
//
//  Context 0 of the T-11 is the terminal on the screen (vtfw.s): its I/O page
//  goes out on io_* (vt_term.v).
//
//  en: the OSD's switch; with it off nothing answers at 772150.
//
//  Part of the MiSTer port of r-vax (VAX CPU in Verilog by Anders Magnusson).
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_uda #(
	parameter [17:0] BASE   = 18'o772150,
	parameter        CLK_HZ = 50000000,
`ifdef MISTER
	parameter FW_LO = "rtl/mister/udafw_lo.hex",
	parameter FW_HI = "rtl/mister/udafw_hi.hex"
`else
	parameter FW_LO = "udafw_lo.hex",
	parameter FW_HI = "udafw_hi.hex"
`endif
) (
	input             clk,
	input             pwr,           // power-up
	input             rst,           // processor initialization
	input             en,
	input             mech,          // seeks and rotation take their time

	// the Unibus: the registers
	input      [17:0] ub_a,
	input       [1:0] ub_c,
	input      [15:0] ub_d,
	input             ub_msyn,
	output reg        ub_ssyn,
	output     [15:0] ub_rd,
	output      [3:0] ub_br,
	input       [3:0] ub_bg,
	output reg        ub_intr,
	output     [15:0] ub_vec,
	input             ub_init,
	// as the master
	output reg        dv_npr,
	input             dv_npg,
	output     [17:0] dv_a,
	output      [1:0] dv_c,
	output     [15:0] dv_d,
	output reg        dv_msyn,
	input             dv_ssyn,
	input      [15:0] dv_rd,

	// the four images (hps_io block devices, 512-byte blocks)
	output     [31:0] sd_lba,
	output      [5:0] sd_blk_cnt,
	output reg  [3:0] sd_rd,
	output reg  [3:0] sd_wr,
	input       [3:0] sd_ack,
	input      [12:0] sd_buff_addr,
	input       [7:0] sd_buff_dout,
	input             sd_buff_wr,
	output      [7:0] sd_buff_din,
	input       [3:0] img_mounted,
	input             img_readonly,
	input      [63:0] img_size,
	output            active,

	// context 0's I/O page
	output     [14:1] io_adr,
	output            io_wr,
	output            io_rd,
	output     [15:0] io_wdat,
	input      [15:0] io_rdat
);

	// ------------------------------------------------------- the processor
	wire        ctx, stb, we;
	wire  [1:0] be;
	wire [15:0] adr, dout;
	reg         rdy;                // the second clock of an access
	wire        ack = stb && rdy;
	wire        ev1;
	reg         again;              // the program starts over
	wire [15:0] din;

	/* verilator lint_off PINCONNECTEMPTY */
	t11 t11 (
		.clk     (clk),
		.rst     (pwr),
		.go0     (1'b1),
		.ev1     (ev1),
		.start1  (again),
		.ctx     (ctx),
		.halt0   (),
		.irq_pri (3'd0),
		.irq_vec (6'd0),
		.psw0_we (1'b0),
		.psw0_wd (8'd0),
		.psw0_q  (),
		.adr     (adr),
		.stb     (stb),
		.we      (we),
		.be      (be),
		.dout    (dout),
		.alt     (),
		.fetch   (),
		.ack     (ack),
		.din     (din)
	);
	/* verilator lint_on PINCONNECTEMPTY */

	initial rdy = 1'b0;
	always @(posedge clk)
		rdy <= stb && !rdy && !pwr;

	wire        s_io  = adr[15];
	wire        first = stb && !rdy;                // an access's first clock
	wire        wr    = first && we;
	wire        rg_wr = wr && s_io && ctx;
	wire  [3:0] rg    = adr[4:1];

	assign io_adr  = adr[14:1];
	assign io_wr   = wr && s_io && !ctx;
	assign io_rd   = ack && s_io && !ctx && !we;
	assign io_wdat = dout;

	// ------------------------------------------------- the memory: port A
	// for the processor, port B for DMA and the disks (no_rw_check: both
	// ports write; nothing here reads what the other port writes in the
	// same clock)
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem0 [0:16383];
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem1 [0:16383];
	initial begin
		$readmemh(FW_LO, mem0);
		$readmemh(FW_HI, mem1);
	end
	reg  [15:0] ram_q;
	always @(posedge clk) begin
		if (wr && !s_io && be[0]) mem0[adr[14:1]] <= dout[7:0];
		ram_q[7:0] <= mem0[adr[14:1]];
	end
	always @(posedge clk) begin
		if (wr && !s_io && be[1]) mem1[adr[14:1]] <= dout[15:8];
		ram_q[15:8] <= mem1[adr[14:1]];
	end

	reg  [13:0] b_ad;
	reg         b_we0, b_we1;
	reg  [15:0] b_wd;
	reg  [15:0] b_q;
	always @(posedge clk) begin
		if (b_we0) mem0[b_ad] <= b_wd[7:0];
		b_q[7:0] <= mem0[b_ad];
	end
	always @(posedge clk) begin
		if (b_we1) mem1[b_ad] <= b_wd[15:8];
		b_q[15:8] <= mem1[b_ad];
	end

	// ----------------------------------------------------- the port: IP, SA
	reg  [15:0] sa_o, sa_i;
	reg         ev_sa, ev_ip;
	reg         stop;               // IP written, or the bus initialized: the
	                                // program must start over
	reg         was_init;
	reg         ireq;
	reg   [8:2] vec;
	reg   [2:0] s_t;
	wire        sel   = en && ub_msyn && ub_a[17:2] == BASE[17:2];
	wire        ini   = pwr || rst || ub_init;
	wire        hit   = sel && !ub_ssyn && s_t == 3'd4;

	assign ub_rd  = ub_a[1] ? sa_o : 16'd0;
	assign ub_br  = { 2'b00, ireq, 1'b0 };          // BR5
	assign ub_vec = { 7'd0, vec, 2'b00 };

	initial begin
		sa_o = 16'd0; sa_i = 16'd0; ev_sa = 1'b0; ev_ip = 1'b0;
		stop = 1'b0; was_init = 1'b0; ireq = 1'b0; vec = 7'd0;
		ub_ssyn = 1'b0; ub_intr = 1'b0; s_t = 3'd0; again = 1'b0;
	end
	always @(posedge clk) begin
		ub_intr <= 1'b0;
		again   <= 1'b0;
		stop    <= 1'b0;

		// the program (what comes from the bus in the same clock stays)
		if (rg_wr)
			case (rg)
			4'd0: sa_o <= dout;
			4'd1: begin
				if (dout[0]) ev_sa <= 1'b0;
				if (dout[1]) ev_ip <= 1'b0;
			end
			4'd3: vec <= dout[8:2];
			default: ;
			endcase

		// the bus: the registers answer some 100 ns after MSYN
		if (!sel || ini) begin
			ub_ssyn <= 1'b0;
			s_t <= 3'd0;
		end else if (hit) begin
			ub_ssyn <= 1'b1;
			if (!ub_c[1] && !ub_a[1])
				ev_ip <= 1'b1;
			if (ub_c[1] && !ub_a[1])
				stop <= 1'b1;
			if (ub_c[1] && ub_a[1]) begin
				sa_i  <= ub_d;
				ev_sa <= 1'b1;
			end
		end else
			s_t <= s_t + 3'd1;

		if (ireq && ub_bg[1]) begin
			ub_intr <= 1'b1;
			ireq    <= 1'b0;
		end
		if (rg_wr && rg == 4'd1 && dout[6])
			ireq <= 1'b1;

		was_init <= ini;
		if (stop || ini) begin
			sa_o  <= 16'd0;
			ev_sa <= 1'b0;
			ev_ip <= 1'b0;
			ireq  <= 1'b0;
			ub_intr <= 1'b0;
			// from the end of an initialization, not all through it: the
			// other context goes on
			again <= stop && !ini;
		end
		if (was_init && !ini && !pwr)
			again <= 1'b1;
	end

	// ------------------------------------------------------------- events
	reg   [5:0] evm;
	reg   [3:0] img_ev;
	// what each image is: when the core starts they come one right after the
	// other, before the program has looked
	(* ramstyle = "MLAB, no_rw_check" *) reg [31:0] img_sz [0:3];
	wire [31:0] img_q = img_sz[adr[6:5]];
	always @(posedge clk)
		if (|img_mounted)
			img_sz[{ |img_mounted[3:2], img_mounted[3] | img_mounted[1] }] <=
			    { img_readonly, img_size[39:9] };
	reg         ev_ms;
	reg  [15:0] ms;
	reg  [15:0] pre;
	/* verilator lint_off WIDTHTRUNC */
	localparam [15:0] MS = CLK_HZ / 1000 - 1;
	/* verilator lint_on WIDTHTRUNC */
	wire        d_busy, x_busy;
	reg         d_err;
	wire [15:0] state = { img_ev, 3'd0, mech, d_err, ireq, !x_busy, !d_busy,
	                      |img_ev, ev_ms, ev_ip, ev_sa };
	assign ev1 = |(state[5:0] & evm);

	initial begin
		evm = 6'd0; img_ev = 4'd0; ev_ms = 1'b0; ms = 16'd0; pre = 16'd0;
	end
	always @(posedge clk) begin
		pre <= pre == MS ? 16'd0 : pre + 16'd1;
		if (rg_wr && rg == 4'd1) begin
			if (dout[2]) ev_ms <= 1'b0;
			img_ev <= img_ev & ~dout[15:12];
		end
		if (rg_wr && rg == 4'd2)
			evm <= dout[5:0];
		if (pre == MS) begin
			ev_ms <= 1'b1;
			ms <= ms + 16'd1;
		end
		if (|img_mounted)
			img_ev <= (img_ev & ~(rg_wr && rg == 4'd1 ? dout[15:12] : 4'd0)) |
			          img_mounted;
	end

	// ---------------------------------------------------------------- DMA
	reg  [17:1] d_a;                // where on the Unibus
	reg  [13:0] d_m;                // where in the memory
	reg  [13:0] d_n;                // how many words are left
	reg         d_out;              // to the host
	reg   [5:0] burst, b_n;
	reg  [15:0] d_d;                // the word on its way
	localparam [2:0] D_IDLE = 3'd0, D_GET = 3'd1, D_NPR = 3'd2, D_SET = 3'd3,
	                 D_SYN = 3'd4, D_REL = 3'd5, D_PUT = 3'd6, D_FREE = 3'd7;
	reg   [2:0] ds;
	reg   [8:0] dt;
	reg         held;               // this module has the bus
	reg         halfw;              // the first word of a longword
	/* verilator lint_off WIDTHTRUNC */
	localparam [8:0] D_TMO = CLK_HZ / 100000;       // 10 us without SSYN
	/* verilator lint_on WIDTHTRUNC */
	assign d_busy = ds != D_IDLE;
	assign dv_a   = { d_a, 1'b0 };
	assign dv_c   = { d_out, 1'b0 };
	assign dv_d   = d_d;

	// port B: a byte from the disk goes first
	wire        x_in;
	reg   [1:0] g_t;                // a word is on its way from the memory
	wire        d_want = (ds == D_GET && g_t == 2'd0) || (ds == D_PUT && !d_out);
	wire        d_mine = d_want && !x_in;

	initial begin
		ds = D_IDLE; dt = 9'd0; held = 1'b0; dv_npr = 1'b0; dv_msyn = 1'b0;
		d_err = 1'b0; burst = 6'd0; g_t = 2'd0; d_n = 14'd0;
	end
	always @(posedge clk) begin
		if (g_t != 2'd0) g_t <= g_t - 2'd1;
		case (ds)
		D_IDLE: if (rg_wr && rg == 4'd7) begin
			d_n   <= dout[13:0];
			d_err <= 1'b0;
			b_n   <= burst;
			halfw <= 1'b0;
			held  <= 1'b0;
			if (dout[13:0] != 14'd0)
				ds <= d_out ? D_GET : D_NPR;
		end
		D_GET: begin                    // a word from the memory
			if (d_mine) g_t <= 2'd2;
			if (g_t == 2'd1) begin
				d_d <= b_q;
				ds  <= held ? D_SET : D_NPR;
				dt  <= 9'd0;
			end
		end
		D_NPR: begin                    // ask for the bus
			dv_npr <= 1'b1;
			dt     <= 9'd0;
			if (dv_npg) begin
				held <= 1'b1;
				ds   <= D_SET;
			end
		end
		D_SET: begin                    // address and data 150 ns before MSYN
			dt <= dt + 9'd1;
			if (dt == 9'd6) begin
				dv_msyn <= 1'b1;
				dt <= 9'd0;
				ds <= D_SYN;
			end
		end
		D_SYN: begin
			dt <= dt + 9'd1;
			if (dv_ssyn || dt == D_TMO) begin
				dv_msyn <= 1'b0;
				d_err   <= !dv_ssyn;
				if (!d_out) d_d <= dv_rd;
				ds <= D_REL;
			end
		end
		D_REL: if (!dv_ssyn) begin
			dt <= 9'd0;
			// the last one, an error, the end of a burst: the bus goes back
			if (d_err || d_n == 14'd1 || (halfw && b_n == 6'd0)) begin
				dv_npr <= 1'b0;
				held   <= 1'b0;
			end
			halfw <= !halfw;
			if (halfw) b_n <= b_n == 6'd0 ? burst : b_n - 6'd1;
			ds <= d_err ? D_FREE : D_PUT;
		end
		D_PUT: if (d_out || d_mine) begin       // the word to the memory
			d_a <= d_a + 17'd1;
			d_m <= d_m + 14'd1;
			d_n <= d_n - 14'd1;
			ds  <= d_n == 14'd1 ? D_FREE : !held ? D_FREE :
			       d_out ? D_GET : D_SET;
		end
		D_FREE: if (!dv_npg)                    // until the adapter has it
			ds <= (d_err || d_n == 14'd0) ? D_IDLE : d_out ? D_GET : D_NPR;
		endcase

		if (rg_wr && !d_busy)
			case (rg)
			4'd4: d_a[15:1] <= dout[15:1];
			4'd5: begin
				d_a[17:16] <= dout[1:0];
				d_out <= dout[2];
			end
			4'd6: d_m <= dout[14:1];
			default: ;
			endcase
		if (rg_wr && rg == 4'd5)
			burst <= dout[13:8];

		if (stop || ini) begin
			ds <= held || dv_npr ? D_FREE : D_IDLE;
			dv_npr  <= 1'b0;
			dv_msyn <= 1'b0;
			held <= 1'b0;
			d_n <= 14'd0;
			g_t <= 2'd0;
		end
	end

	// ------------------------------------------------------- the disks
	reg  [23:0] lba;
	reg   [1:0] x_u;
	reg         x_buf;
	reg   [3:0] x_n;
	reg         x_run;              // asked for, and its end has not come
	reg         x_ack;              // the HPS is at it
	wire        ack_u = sd_ack[x_u];
	assign x_busy     = x_run;
	assign x_in       = x_run && ack_u && sd_buff_wr;
	assign active     = x_run;
	assign sd_lba     = { 8'd0, lba };
	assign sd_blk_cnt = { 2'd0, x_n };

	initial begin
		sd_rd = 4'd0; sd_wr = 4'd0; x_run = 1'b0; x_ack = 1'b0;
		x_u = 2'd0; x_n = 4'd0; x_buf = 1'b0; lba = 24'd0;
	end
	always @(posedge clk) begin
		if (rg_wr && rg == 4'd8) lba[15:0]  <= dout;
		if (rg_wr && rg == 4'd9) lba[23:16] <= dout[7:0];
		if (rg_wr && rg == 4'd10 && !x_run) begin
			x_u   <= dout[1:0];
			x_buf <= dout[3];
			x_n   <= dout[7:4];
			x_run <= 1'b1;
			x_ack <= 1'b0;
			if (dout[2]) sd_wr[dout[1:0]] <= 1'b1;
			else         sd_rd[dout[1:0]] <= 1'b1;
		end
		if (x_run) begin
			x_ack <= ack_u;
			if (ack_u) begin
				sd_rd <= 4'd0;
				sd_wr <= 4'd0;
			end
			if (x_ack && !ack_u)
				x_run <= 1'b0;
		end
	end

	// port B's address and data: the disk's byte, or the DMA's word, or, for
	// a write to the disk, the byte the HPS will take next
	reg   [7:0] din_q;
	reg         odd_q, odd_q2, mine_q, mine_q2;
	always @(posedge clk) begin
		b_we0 <= 1'b0;
		b_we1 <= 1'b0;
		if (x_in) begin
			b_ad  <= { 1'b1, x_buf, sd_buff_addr[12:1] };
			b_wd  <= { sd_buff_dout, sd_buff_dout };
			b_we0 <= !sd_buff_addr[0];
			b_we1 <=  sd_buff_addr[0];
		end else if (d_want) begin
			b_ad  <= d_m;
			b_wd  <= d_d;
			b_we0 <= ds == D_PUT;
			b_we1 <= ds == D_PUT;
		end else
			b_ad  <= { 1'b1, x_buf, sd_buff_addr[12:1] };
		mine_q  <= !d_want && !x_in;
		mine_q2 <= mine_q;
		odd_q   <= sd_buff_addr[0];
		odd_q2  <= odd_q;
		if (mine_q2)
			din_q <= odd_q2 ? b_q[15:8] : b_q[7:0];
	end
	assign sd_buff_din = !mine_q2 ? din_q : odd_q2 ? b_q[15:8] : b_q[7:0];

	// ------------------------------------------- what the program reads
	reg  [15:0] rg_q;
	always @(posedge clk)
		case (rg)
		4'd0: rg_q <= sa_i;
		4'd1: rg_q <= state;
		4'd2: rg_q <= ms;
		4'd3: rg_q <= img_q[15:0];
		4'd4: rg_q <= img_q[31:16];
		default: rg_q <= { 2'd0, d_n };
		endcase
	assign din = !s_io ? ram_q : ctx ? rg_q : io_rdat;

endmodule

`default_nettype wire
