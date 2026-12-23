//============================================================================
//  vax_stx.v - the VAX 8600 console's block storage: the registers STXCS
//  (IPR 4C) and STXDB (IPR 4D), through which the CPU reads and writes the
//  console's RL02, and that RL02, an image of the console pack on the SD
//  card (the MiSTer HPS's block device interface).
//
//  On a VAX 8600 the console's T-11 serves these registers: it takes each
//  request the CPU writes into STXCS, moves the block between the RL02 and
//  its own memory, and hands the CPU one word at a time through STXDB. Here
//  the core answers as the console program does (there is no T-11), with
//  the console pack's image in place of the RL02.
//
//  Sources: VAX Hardware Handbook, Volume 1 (1986), "Console Block
//  Storage", figures 10-73 and 10-74: the registers, their fields, the
//  status codes and the functions. VAX 8600 Fault Isolation manual
//  (EK-8600S-MM-004), appendix K, CSLINT<25> CONSOLE RL02: the console
//  interrupts the E-box for each word to or from the RL02 (here at IPL 14,
//  SCB F0: cpu.v). How DEC's own programs use the protocol, and what they
//  check of each answer: VMB's console block storage driver (boot device
//  type 40), the Diagnostic Supervisor's CSA driver, and the CPU kernel
//  exerciser EDKAX, tests 17 and 18 (the console RL02).
//
//  STXCS  <31:24> STAT, read only: 1 complete, 2 continue (the block is
//                 not all transferred), 3 aborted, 4 device status in
//                 STXDB, 80 protocol error, 81 hardware error
//         <23:8>  DISK ADDR, write only: the block, 0-20479
//         <7>     RDY, read only: the console has answered, and takes a
//                 request
//         <6>     INT ENB, write only: interrupt when RDY sets
//         <3:0>   DISK FUNC, write only: 0 no operation, 2 reset and
//                 return device status, 3 abort, 4 read device status,
//                 5 write block, 6 read block (1 and 7-F: protocol error)
//         The write-only fields read as 0.
//  STXDB  <15:0>  the data word, both ways; <31:16> 0.
//
//  A request is a write of STXCS while RDY is set: RDY clears, and sets
//  again with the console's answer in STAT (and an interrupt if INT ENB is
//  set). A write of STXCS while RDY is clear changes only INT ENB. Each
//  function, as DEC's programs expect it:
//
//  read block    every request gives the block's next word in STXDB with
//                STAT 2, 256 of them; the 257th request ends the transfer
//                with STAT 1.
//  write block   a request takes STXDB as the block's next word if the CPU
//                wrote it since the request before, and answers 2 until
//                the 256th word is taken: the block is written, and the
//                answer is 1. VMB and EDKAX make the request first and
//                write the word after the answer (the first request takes
//                no word: 256 answers of 2, which EDKAX counts), the
//                Diagnostic Supervisor writes the word first (255): the
//                console serves both.
//  device status (reset and return device status, read device status) the
//                first request answers 4, the next 1 (EDKAX test 18 checks
//                both, and resets the console until it reads 1). Which
//                status words the console gives the programs do not check:
//                here the RL controller's CS with the 4 (controller and
//                drive ready), the drive's GET STATUS word with the 1 (an
//                RL02, heads out, brushes home, lock on; write locked on a
//                read-only image). Reset ends a transfer; read device
//                status during one is a protocol error.
//  abort         ends the transfer: STAT 3.
//  no operation  no answer: RDY stays set, STAT as it was.
//
//  A block beyond the pack, no pack, a write with the drive write locked
//  (a read-only image, or the drive's WRITE PROT button: the OSD), or a
//  pack changed during the transfer is a hardware error (81); a read
//  request during a write, or the reverse, is a protocol error (80). Both
//  end the transfer. EDKAX test 17 asks the operator to press WRITE PROT
//  and writes until a write fails, then to release it and writes until
//  one works.
//
//  The pack: 20480 blocks of 512 bytes (512 cylinders, 2 heads, 40 sectors
//  of 256 bytes), in order, the low byte of a word first; the last track,
//  blocks 20460-20479, holds the bad sector file (DEC STD 144). A smaller
//  image has that many blocks.
//
//  With the 8600's own console (vax_csl.v; csl set) DEC's console program
//  serves the requests: a request waits there with RDY clear (csl_ev, its
//  block and function in csl_blk and csl_fn, STXDB in csl_dbi) until the
//  answer comes (csl_set, csl_ans), after the data word if it has one
//  (csl_dset, csl_dbo). The drive is the console's then: this module's side
//  of the image rests.
//============================================================================

`default_nettype none

module vax_stx #(
	parameter ANS_CLKS = 32          // the console's time to answer a word
) (
	input             clk,
	input             rst,           // processor initialization

	// the CPU's IPR writes (MTPR, or the console monitor's deposits)
	input             ipr_we,
	input       [6:0] ipr_adr,
	input      [31:0] ipr_dat,
	output     [31:0] stxcs,         // what MFPR reads
	output     [31:0] stxdb,
	output reg        intreq,        // IPL 14, SCB F0 (cpu.v)
	input             intack,

	// the console pack's image (hps_io block device, 512-byte blocks)
	output reg [31:0] sd_lba,
	output reg        sd_rd,
	output reg        sd_wr,
	input             sd_ack,
	input       [8:0] sd_buff_addr,
	input       [7:0] sd_buff_dout,
	input             sd_buff_wr,
	output      [7:0] sd_buff_din,
	input             img_mounted,   // one clock: a new image (or none)
	input             img_readonly,
	input      [63:0] img_size,
	input             wprot,         // the drive's WRITE PROT button
	output            active,

	// the 8600's own console
	input             csl,
	output reg        csl_ev,
	output reg [15:0] csl_blk,
	output reg  [3:0] csl_fn,
	output     [15:0] csl_dbi,
	input       [7:0] csl_ans,
	input             csl_set,
	input      [15:0] csl_dbo,
	input             csl_dset
);
	localparam [6:0]  IPR_STXCS = 7'h4C, IPR_STXDB = 7'h4D;
	localparam [15:0] NBLK = 16'd20480;
	localparam [7:0]  ST_COMP = 8'h01, ST_CONT = 8'h02, ST_ABORT = 8'h03,
	                  ST_STS = 8'h04, ST_PROT = 8'h80, ST_HERR = 8'h81;
	localparam [1:0]  X_NONE = 2'd0, X_READ = 2'd1, X_WRITE = 2'd2;
	localparam [1:0]  P_IDLE = 2'd0, P_WAIT = 2'd1, P_BLK = 2'd2;
	localparam [5:0]  ANS_T = ANS_CLKS;

	/* ------------------------------------------------- the pack's image */
	reg         mol;                 // a pack is mounted
	reg         wrl;                 // read only
	reg  [15:0] nblk;                // its blocks, at most 20480
	initial begin
		mol = 1'b0; wrl = 1'b0; nblk = 16'd0;
	end
	always @(posedge clk)
		if (img_mounted) begin
			mol  <= (img_size != 64'd0);
			wrl  <= img_readonly;
			nblk <= (img_size[63:9] >= {39'd0, NBLK}) ? NBLK : img_size[24:9];
		end

	/* ------------------------------------------------- the block buffer */
	// two byte lanes, the low and the high bytes of the block's 256 words:
	// the HPS's side a byte at a time, the console's side a word
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] lane0 [0:255];
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] lane1 [0:255];
	reg   [7:0] hq0, hq1;
	reg         hsel;
	always @(posedge clk) begin
		if (sd_ack && sd_buff_wr && !sd_buff_addr[0])
			lane0[sd_buff_addr[8:1]] <= sd_buff_dout;
		hq0 <= lane0[sd_buff_addr[8:1]];
	end
	always @(posedge clk) begin
		if (sd_ack && sd_buff_wr && sd_buff_addr[0])
			lane1[sd_buff_addr[8:1]] <= sd_buff_dout;
		hq1 <= lane1[sd_buff_addr[8:1]];
	end
	always @(posedge clk)
		hsel <= sd_buff_addr[0];
	assign sd_buff_din = hsel ? hq1 : hq0;

	reg   [7:0] w_adr;
	reg  [15:0] w_din;
	reg         w_we;
	reg  [15:0] w_q;
	always @(posedge clk) begin
		if (w_we)
			lane0[w_adr] <= w_din[7:0];
		w_q[7:0] <= lane0[w_adr];
	end
	always @(posedge clk) begin
		if (w_we)
			lane1[w_adr] <= w_din[15:8];
		w_q[15:8] <= lane1[w_adr];
	end

	/* ------------------------------------------ the HPS's block transfer */
	// not reset by processor initialization: a transfer the HPS has begun
	// ends
	reg         hps_req;             // one clock: start it, x_da, hps_wr
	reg         hps_wr;
	reg         hps_busy;
	reg  [15:0] x_da;                // the transfer's block
	initial begin
		sd_rd = 1'b0; sd_wr = 1'b0; hps_busy = 1'b0; sd_lba = 32'd0;
	end
	always @(posedge clk)
		if (hps_req) begin
			sd_lba   <= {16'd0, x_da};
			sd_rd    <= !hps_wr;
			sd_wr    <= hps_wr;
			hps_busy <= 1'b1;
		end else if (sd_rd || sd_wr) begin
			if (sd_ack) begin
				sd_rd <= 1'b0;
				sd_wr <= 1'b0;
			end
		end else if (hps_busy && !sd_ack)
			hps_busy <= 1'b0;

	assign active = hps_busy;

	/* --------------------------------------------- the console's answers */
	reg   [7:0] stat;
	reg         rdy;
	reg         ie;
	reg  [15:0] db;
	reg         db_new;              // STXDB written since the last request
	reg   [1:0] ps;                  // P_IDLE, P_WAIT, P_BLK
	reg   [1:0] xfer;                // the transfer under way
	reg         x_err;               // the pack changed during it
	reg   [8:0] x_cnt;               // words transferred
	reg         sts2;                // device status: the second word next
	reg   [1:0] bs;                  // P_BLK: 0 start, 1 started, 2 wait
	reg   [5:0] t;                   // P_WAIT: the answer's time
	reg   [7:0] ans;                 // the answer
	reg         ans_q;               // the answer gives the word read (w_q)
	reg         ri_last;

	assign stxcs = { stat, 16'd0, rdy, 7'd0 };
	assign stxdb = { 16'd0, db };
	assign csl_dbi = db;

	// the CPU's IPR writes, a clock late (as vax_io.v takes them): the
	// next MFPR is several clocks after the MTPR
	reg         iw;
	reg   [6:0] ia;
	reg  [31:0] id;
	initial iw = 1'b0;
	always @(posedge clk) begin
		iw <= ipr_we && !rst;
		ia <= ipr_adr;
		id <= ipr_dat;
	end
	wire        wr_cs = iw && ia == IPR_STXCS;
	wire        wr_db = iw && ia == IPR_STXDB;
	wire  [3:0] fn    = id[3:0];
	wire [15:0] da    = id[23:8];

	// the RL controller's CS and the drive's status (GET STATUS)
	wire [15:0] rl_cs = { 8'd0, 1'b1, 6'd0, mol };
	wire [15:0] rl_mp = mol ? { 2'b00, wrl | wprot, 5'b00000, 8'o235 } :
	                    16'o240;

	task answer(input [7:0] code, input q);
		begin
			rdy   <= 1'b0;
			stat  <= 8'd0;
			ans   <= code;
			ans_q <= q;
			t     <= ANS_T;
			ps    <= P_WAIT;
		end
	endtask

	initial begin
		stat = 8'd0; rdy = 1'b1; ie = 1'b0; db = 16'd0; db_new = 1'b0;
		ps = P_IDLE; xfer = X_NONE; x_err = 1'b0; x_cnt = 9'd0;
		sts2 = 1'b0; intreq = 1'b0; ri_last = 1'b0; hps_req = 1'b0;
		w_we = 1'b0; csl_ev = 1'b0;
	end

	always @(posedge clk) begin
		hps_req <= 1'b0;
		w_we    <= 1'b0;
		csl_ev  <= 1'b0;
		if (img_mounted && xfer != X_NONE)
			x_err <= 1'b1;
		if (rst) begin
			stat <= 8'd0; rdy <= 1'b1; ie <= 1'b0; db_new <= 1'b0;
			ps <= P_IDLE; xfer <= X_NONE; x_err <= 1'b0; sts2 <= 1'b0;
			intreq <= 1'b0; ri_last <= 1'b0;
		end else begin
			/* -------------------------------------------- the CPU */
			if (wr_db) begin
				db     <= id[15:0];
				db_new <= 1'b1;
			end
			if (wr_cs) begin
				ie     <= id[6];
				db_new <= 1'b0;
			end
			if (csl) begin
				if (wr_cs && rdy && fn != 4'd0) begin
					rdy     <= 1'b0;
					stat    <= 8'd0;
					csl_blk <= da;
					csl_fn  <= fn;
					csl_ev  <= 1'b1;
				end
				if (csl_dset)
					db <= csl_dbo;
				if (csl_set) begin
					stat <= csl_ans;
					rdy  <= 1'b1;
				end
			end else if (wr_cs && rdy && ps == P_IDLE)
				case (fn)
				4'd0: ;                         // no operation
				4'd2: begin                     // reset, device status
					xfer <= X_NONE;
					x_err <= 1'b0;
					sts2 <= !sts2;
					db   <= sts2 ? rl_mp : rl_cs;
					answer(sts2 ? ST_COMP : ST_STS, 1'b0);
				end
				4'd3: begin                     // abort
					xfer <= X_NONE;
					x_err <= 1'b0;
					sts2 <= 1'b0;
					answer(ST_ABORT, 1'b0);
				end
				4'd4:                           // device status
					if (xfer != X_NONE) begin
						xfer <= X_NONE;
						x_err <= 1'b0;
						sts2 <= 1'b0;
						answer(ST_PROT, 1'b0);
					end else begin
						sts2 <= !sts2;
						db   <= sts2 ? rl_mp : rl_cs;
						answer(sts2 ? ST_COMP : ST_STS, 1'b0);
					end
				4'd5: begin                     // write block
					sts2 <= 1'b0;
					if (xfer == X_READ || (xfer == X_WRITE && x_err)) begin
						xfer <= X_NONE;
						x_err <= 1'b0;
						answer(x_err ? ST_HERR : ST_PROT, 1'b0);
					end else if (xfer == X_NONE) begin
						if (!mol || wrl || wprot || da >= nblk)
							answer(ST_HERR, 1'b0);
						else begin
							xfer  <= X_WRITE;
							x_da  <= da;
							w_adr <= 8'd0;
							w_din <= db;
							w_we  <= db_new;
							x_cnt <= db_new ? 9'd1 : 9'd0;
							answer(ST_CONT, 1'b0);
						end
					end else if (db_new) begin
						w_adr <= x_cnt[7:0];
						w_din <= db;
						w_we  <= 1'b1;
						x_cnt <= x_cnt + 9'd1;
						if (x_cnt == 9'd255 && (wrl || wprot)) begin
							// write locked meanwhile: not written
							xfer <= X_NONE;
							answer(ST_HERR, 1'b0);
						end else if (x_cnt == 9'd255) begin
							// the 256th word: write the block
							rdy    <= 1'b0;
							stat   <= 8'd0;
							hps_wr <= 1'b1;
							bs     <= 2'd0;
							ps     <= P_BLK;
						end else
							answer(ST_CONT, 1'b0);
					end else
						answer(ST_CONT, 1'b0);  // no word yet
				end
				4'd6: begin                     // read block
					sts2 <= 1'b0;
					if (xfer == X_WRITE || (xfer == X_READ && x_err)) begin
						xfer <= X_NONE;
						x_err <= 1'b0;
						answer(x_err ? ST_HERR : ST_PROT, 1'b0);
					end else if (xfer == X_NONE) begin
						if (!mol || da >= nblk)
							answer(ST_HERR, 1'b0);
						else begin
							// read the block, then give its first word
							xfer   <= X_READ;
							x_da   <= da;
							x_cnt  <= 9'd0;
							rdy    <= 1'b0;
							stat   <= 8'd0;
							hps_wr <= 1'b0;
							bs     <= 2'd0;
							ps     <= P_BLK;
						end
					end else if (x_cnt == 9'd256) begin
						xfer <= X_NONE;
						answer(ST_COMP, 1'b0);
					end else begin
						w_adr <= x_cnt[7:0];
						x_cnt <= x_cnt + 9'd1;
						answer(ST_CONT, 1'b1);
					end
				end
				default: begin                  // 1, 7-F
					xfer <= X_NONE;
					x_err <= 1'b0;
					sts2 <= 1'b0;
					answer(ST_PROT, 1'b0);
				end
				endcase

			/* ---------------------------------------- the console */
			case (ps)
			P_WAIT:
				if (t != 6'd0)
					t <= t - 6'd1;
				else begin
					if (ans_q)
						db <= w_q;
					stat <= ans;
					rdy  <= 1'b1;
					ps   <= P_IDLE;
				end
			P_BLK:
				case (bs)
				2'd0:
					if (!hps_busy) begin
						hps_req <= 1'b1;
						bs <= 2'd1;
					end
				2'd1:
					bs <= 2'd2;
				default:
					if (!hps_busy) begin
						if (hps_wr) begin
							xfer <= X_NONE;
							answer(x_err ? ST_HERR : ST_COMP, 1'b0);
							x_err <= 1'b0;
						end else if (x_err) begin
							xfer <= X_NONE;
							x_err <= 1'b0;
							answer(ST_HERR, 1'b0);
						end else begin
							w_adr <= 8'd0;
							x_cnt <= 9'd1;
							answer(ST_CONT, 1'b1);
						end
					end
				endcase
			default: ;
			endcase

			/* ---------------------------------- the interrupt request */
			if (rdy && ie && !ri_last)
				intreq <= 1'b1;
			else if (intack || !ie)
				intreq <= 1'b0;
			ri_last <= rdy && ie;
		end
	end
endmodule

`default_nettype wire
