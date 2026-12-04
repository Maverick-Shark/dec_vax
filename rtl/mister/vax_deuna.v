//============================================================================
//  vax_deuna.v - a DEUNA, DEC's Unibus Ethernet port, on the DW780's
//  Unibus, at 774510, vector 120, BR5 (the first DEUNA's addresses, DEUNA
//  User's Guide EK-DEUNA-UG-001, 2.3 and 2.4).
//
//  Akio Itoh's arty_deuna.v (his Arty S7 port of this core, BSD-2-Clause,
//  below) with his W5500 side taken out: the frames leave and arrive on a
//  frame port, so that whatever carries them out of the FPGA (not chosen
//  yet) is a module of its own. With nothing on the port, a frame sent
//  goes out on a segment where no other station answers, and none comes
//  in.
//
//  Enough of the DEUNA for 4.3BSD's de driver and VMS's XEDRIVER:
//
//    PCSR0  <15:8> SERI PCEI RXI TXI DNI RCBI - USCI, written 1 to clear;
//           <7> INTR (summary), <6> INTE, <5> RSET (reset, reads 0),
//           <3:0> the port command. A write that changes INTE only sets
//           DNI (the DEUNA's interlock); NOOP sets nothing.
//    PCSR1  <6:4> 0 (a DEUNA), <3:0> the state: 2 ready, 3 running, 5 halted
//    PCSR2, PCSR3  the port control block's address (<15:1>, <1:0>)
//
//  Port commands: GETPCBB, GETCMD, SELFTEST, START, STOP, HALT, PDMD; BOOT
//  gives PCEI; the others only DNI. GETCMD's functions: NOOP, read default
//  and current physical address, write physical address, read and write
//  the multicast list (10), read and write the ring format, read and write
//  the mode, read status, read counters (zeros); others PCEI.
//
//  The rings are in VAX memory, reached by DMA through the UBA's map.
//  Transmit takes chained buffers (STP .. ENP), pads to 60 bytes and puts
//  our address in as the source, as the DEUNA does; MTCH when the frame is
//  for us (our address, broadcast or the multicast list), so the driver
//  loops it back. Receive takes the frames for us (all with PROM; all
//  multicast with ENAL), pads to 60, appends the CRC, chains buffers
//  (unless DRDC: then one buffer and NCHN if it did not fit); the message
//  length counts the CRC. A frame waits on the frame port until the ring
//  has a buffer for it.
//
//  The frame port: the module's 4 KB buffer, its second port (fb_*), and
//  two handshakes.
//    transmit  tx_req rises with a frame at buffer byte 0, tx_len bytes
//              (60 to 1514, no CRC); the other side reads it through fb_*
//              and answers tx_ack for a clock (tx_fail with it: the frame
//              could not be sent, RTRY in its descriptor); tx_req falls.
//    receive   the other side writes a frame (no CRC) at buffer byte 2048
//              through fb_*, then holds rx_req with its length rx_len,
//              until rx_ack comes for a clock: the frame is taken (or not
//              for us, or too short or too long, and dropped). It writes
//              the next only after it has dropped rx_req.
//  The engine does one thing at a time: while it waits for tx_ack it does
//  not take a received frame, so the other side must answer tx_ack
//  without waiting for rx_ack. With the port tied off (tx_ack = tx_req,
//  tx_fail = rx_req = 0) the DEUNA works with nothing at the other end.
//
//  en: the OSD's switch; with it off the DEUNA does not answer at all
//  (the Unibus times out at 774510, as with no DEUNA in the machine).
//
//  Interrupts on BR5 (ub_br[1]), vector VEC, when INTE and a bit of
//  <15:8> comes on.
//
//  SPDX-License-Identifier: BSD-2-Clause
//  Copyright (c) 2026 Akio Itoh (arty_deuna.v)
//  The frame port: 2026, for the MiSTer port.
//============================================================================

`default_nettype none

module vax_deuna #(
	parameter [17:0] BASE     = 18'o774510,
	parameter [15:0] VEC      = 16'o120,
	parameter [47:0] MAC      = 48'h01_4E_00_2B_00_08   // 08-00-2B-00-4E-01 (byte 0 low)
) (
	input  wire         clk,
	input  wire         rst,
	input  wire         en,

	// the Unibus, device side (vax_uba.v)
	input  wire  [17:0] ub_a,
	input  wire   [1:0] ub_c,
	input  wire  [15:0] ub_d,
	input  wire         ub_msyn,
	output reg          ub_ssyn,
	output reg   [15:0] ub_rd,
	output wire   [3:0] ub_br,
	input  wire   [3:0] ub_bg,
	output reg          ub_intr,
	output wire  [15:0] ub_vec,
	input  wire         ub_init,

	// as DMA master
	output reg          dv_npr,
	input  wire         dv_npg,
	output reg   [17:0] dv_a,
	output reg    [1:0] dv_c,
	output reg   [15:0] dv_d,
	output reg          dv_msyn,
	input  wire         dv_ssyn,
	input  wire  [15:0] dv_rd,

	// the frame port
	input  wire  [11:0] fb_ad,
	input  wire   [7:0] fb_wd,
	input  wire         fb_we,
	output reg    [7:0] fb_rd,
	output reg          tx_req,
	output reg   [11:0] tx_len,
	input  wire         tx_ack,
	input  wire         tx_fail,
	input  wire         rx_req,
	input  wire  [11:0] rx_len,
	output reg          rx_ack
);

	assign ub_vec = VEC;

	localparam [3:0] ST_READY = 4'd2, ST_RUN = 4'd3, ST_HALT = 4'd5;

	// the buffer: 4 KB; the transmit frame at 0, the receive frame at
	// 2048, the multicast list at 3584
	localparam [11:0] TXB = 12'd0, RXB = 12'd2048, MCB = 12'd3584;

	// PCSR0 <15:8>
	localparam [7:0] I_SERI = 8'h80, I_PCEI = 8'h40, I_RXI = 8'h20,
	                 I_TXI = 8'h10, I_DNI = 8'h08, I_RCBI = 8'h04;

	// ==================================================================
	//  the registers
	// ==================================================================
	reg   [7:0] ints;
	reg         inte;
	reg   [3:0] pcmd;
	reg   [3:0] state;
	reg  [15:0] pcsr2;
	reg   [1:0] pcsr3;
	wire        intr = |ints;

	reg         cmd_req;             // a port command for the engine
	reg         soft_rst;            // one clock: RSET or INIT

	// from the engine, one clock each
	reg   [7:0] ev_int;
	reg   [3:0] ev_state;
	reg         ev_state_we;
	reg         ev_cmd_done;

	reg         ireq;
	assign ub_br = {2'b00, ireq, 1'b0};    // BR5

	wire        sel = en && ub_msyn && (ub_a[17:3] == BASE[17:3]);
	reg   [2:0] s_t;
	wire  [7:0] ints_ev = ints | ev_int;

	always @(posedge clk) begin
		ub_intr  <= 1'b0;
		soft_rst <= 1'b0;
		if (rst || ub_init) begin
			ints <= I_DNI;                  // the reset is done
			inte <= 1'b0;
			pcmd <= 4'd0;
			state <= ST_READY;
			pcsr2 <= 16'd0;
			pcsr3 <= 2'd0;
			cmd_req <= 1'b0;
			ireq <= 1'b0;
			ub_ssyn <= 1'b0;
			ub_rd <= 16'd0;
			s_t <= 3'd0;
			soft_rst <= 1'b1;
		end else begin
			/* ------------------------------ interrupt, engine events */
			if (!intr || !inte)
				ireq <= 1'b0;
			if (ireq && ub_bg[1]) begin
				ub_intr <= 1'b1;
				ireq    <= 1'b0;
			end
			if (inte && (ev_int & ~ints) != 8'd0)
				ireq <= 1'b1;
			ints <= ints_ev;
			if (ev_state_we) state <= ev_state;
			if (ev_cmd_done) cmd_req <= 1'b0;

			/* --------------------------------------- the registers */
			if (!sel) begin
				ub_ssyn <= 1'b0;
				s_t <= 3'd0;
			end else if (!ub_ssyn) begin
				if (s_t != 3'd4)
					s_t <= s_t + 3'd1;
				else begin
					ub_ssyn <= 1'b1;
					case (ub_a[2:1])
					2'd0: ub_rd <= {ints, intr, inte, 2'b00, pcmd};
					2'd1: ub_rd <= {12'd0, state};
					2'd2: ub_rd <= pcsr2;
					default: ub_rd <= {14'd0, pcsr3};
					endcase
					if (ub_c[1]) case (ub_a[2:1])
					2'd0: begin
						// <15:8> written 1 to clear (a word, or the odd byte)
						if (!ub_c[0] || ub_a[0])
							ints <= ints_ev & ~ub_d[15:8];
						if (!ub_c[0] || !ub_a[0]) begin
							if (ub_d[5]) begin             // RSET
								ints  <= I_DNI;
								inte  <= 1'b0;
								pcmd  <= 4'd0;
								state <= ST_READY;
								cmd_req <= 1'b0;
								ireq  <= 1'b0;
								soft_rst <= 1'b1;
							end else if (ub_d[6] != inte) begin
								// the INTE interlock: DNI, no command
								inte <= ub_d[6];
								ints <= (ints_ev & ~(ub_c[0] ? 8'd0 : ub_d[15:8])) | I_DNI;
								if (ub_d[6]) ireq <= 1'b1;
							end else begin
								pcmd <= ub_d[3:0];
								if (ub_d[3:0] != 4'd0 && !cmd_req)
									cmd_req <= 1'b1;
							end
						end
					end
					2'd2: begin
						if (!ub_c[0] || !ub_a[0]) pcsr2[7:0]  <= {ub_d[7:1], 1'b0};
						if (!ub_c[0] ||  ub_a[0]) pcsr2[15:8] <= ub_d[15:8];
					end
					2'd3: if (!ub_c[0] || !ub_a[0]) pcsr3 <= ub_d[1:0];
					default: ;
					endcase
				end
			end
		end
	end

	// ==================================================================
	//  the buffer: port A for the engine, port B for the frame port
	// ==================================================================
	reg   [7:0] mem [0:4095];
	reg  [11:0] a_ad;
	reg   [7:0] a_wd;
	reg         a_we;
	reg   [7:0] a_rd;

	always @(posedge clk) begin
		if (a_we) mem[a_ad] <= a_wd;
		a_rd <= mem[a_ad];
	end
	always @(posedge clk) begin
		if (fb_we) mem[fb_ad] <= fb_wd;
		fb_rd <= mem[fb_ad];
	end

	// ==================================================================
	//  DMA: one Unibus cycle per request, DATI (00), DATO (10) or DATOB
	//  (11). The bus is kept while requests follow closely, 16 at most.
	// ==================================================================
	reg         dma_go;
	reg   [1:0] dma_c;
	reg  [17:0] dma_a;
	reg  [15:0] dma_wd;
	reg         dma_done;
	reg         dma_err;
	reg  [15:0] dma_rdat;

	localparam [2:0] D_IDLE = 3'd0, D_NPR = 3'd1, D_SET = 3'd2, D_SYN = 3'd3,
	                 D_REL = 3'd4, D_FREE = 3'd5;
	reg   [2:0] ds;
	reg   [8:0] dt;
	reg   [3:0] dburst;
	reg         downed;

	always @(posedge clk) begin
		dma_done <= 1'b0;
		if (rst || soft_rst) begin
			ds <= D_IDLE;
			dv_npr <= 1'b0;
			dv_msyn <= 1'b0;
			dv_a <= 18'd0;
			dv_c <= 2'd0;
			dv_d <= 16'd0;
			downed <= 1'b0;
			dma_err <= 1'b0;
			dburst <= 4'd0;
			dt <= 9'd0;
		end else case (ds)
		D_IDLE: begin
			if (dma_go) begin
				dv_a <= dma_a;
				dv_c <= dma_c;
				dv_d <= dma_wd;
				dt <= 9'd0;
				if (downed)
					ds <= D_SET;
				else begin
					dv_npr <= 1'b1;
					ds <= D_NPR;
				end
			end else if (downed) begin
				if (dt == 9'd16) begin       // nothing more: the bus back
					dv_npr <= 1'b0;
					downed <= 1'b0;
					ds <= D_FREE;
				end else
					dt <= dt + 9'd1;
			end
		end
		D_NPR: if (dv_npg) begin
			downed <= 1'b1;
			dburst <= 4'd0;
			dt <= 9'd0;
			ds <= D_SET;
		end
		D_SET: begin
			// address and data 150 ns before MSYN
			if (dt == 9'd6) begin
				dv_msyn <= 1'b1;
				dt <= 9'd0;
				ds <= D_SYN;
			end else
				dt <= dt + 9'd1;
		end
		D_SYN: begin
			if (dv_ssyn) begin
				dv_msyn <= 1'b0;
				dma_rdat <= dv_rd;
				dma_err <= 1'b0;
				ds <= D_REL;
			end else if (dt == 9'd400) begin   // no slave sync in 10 us
				dv_msyn <= 1'b0;
				dma_rdat <= 16'd0;
				dma_err <= 1'b1;
				ds <= D_REL;
			end else
				dt <= dt + 9'd1;
		end
		D_REL: if (!dv_ssyn) begin
			dma_done <= 1'b1;
			dt <= 9'd0;
			dburst <= dburst + 4'd1;
			if (dburst == 4'd15) begin
				dv_npr <= 1'b0;
				downed <= 1'b0;
				ds <= D_FREE;
			end else
				ds <= D_IDLE;
		end
		D_FREE: if (!dv_npg) ds <= D_IDLE;   // the UBA has it back
		default: ds <= D_IDLE;
		endcase
	end

	// ==================================================================
	//  CRC-32 (Ethernet, reflected)
	// ==================================================================
	function [31:0] crc8;
		input [31:0] c;
		input  [7:0] d;
		integer i;
		reg [31:0] x;
		begin
			x = c ^ {24'd0, d};
			for (i = 0; i < 8; i = i + 1)
				x = x[0] ? ((x >> 1) ^ 32'hEDB88320) : (x >> 1);
			crc8 = x;
		end
	endfunction

	// ==================================================================
	//  the engine
	// ==================================================================
	reg   [6:0] st, ret, mret;
	reg  [47:0] phys;
	reg  [15:0] mode;
	reg   [3:0] mc_n;
	reg  [15:0] pcb0, pcb1, pcb2;
	reg  [17:0] pcbb;
	wire [17:0] udbb = {pcb2[1:0], pcb1};
	reg  [17:0] tdrb, rdrb;          // ring bases
	reg   [7:0] telen, relen;        // entry length in words
	reg  [15:0] trlen, rrlen;        // entries
	reg  [15:0] txi, rxi;            // the next entry
	reg  [17:0] txda, rxda;          // and its address
	reg         tx_pend;             // PDMD: look at the transmit ring

	reg  [15:0] dw0, dw1, dw2, dw3;  // the descriptor

	// movers between memory and the buffer
	reg  [17:0] mv_ma;               // memory address
	reg  [11:0] mv_n;                // bytes to go
	reg  [11:0] mv_base;             // buffer base
	reg  [11:0] mv_p;                // position in the stream
	reg  [11:0] mv_flen;             // frame bytes, then the CRC
	reg  [31:0] crc;
	reg   [7:0] mv_b0;

	reg  [11:0] flen;                // the frame in the buffer
	reg  [11:0] rxlen;               // received: frame and CRC
	reg         ferr, rfirst;

	// the filter
	reg  [47:0] dst;
	reg   [2:0] fk;
	reg   [3:0] fe;
	reg  [11:0] fa;
	reg         fmatch, fm_e;

	reg   [3:0] lk;
	reg   [9:0] rx_tmr;              // a frame waits for a buffer
	reg  [15:0] lcnt;

	localparam [6:0]
		S_IDLE  = 7'd0,  S_DMAW  = 7'd1,
		S_CMD   = 7'd12, S_OK    = 7'd13, S_ERR   = 7'd14,
		S_GC0   = 7'd15, S_GC1   = 7'd16, S_GC2   = 7'd17, S_GC3  = 7'd18,
		S_GCF   = 7'd19, S_PCW   = 7'd20, S_PCW1  = 7'd21, S_PCW2 = 7'd22,
		S_WR0   = 7'd23, S_WR1   = 7'd24, S_WRF   = 7'd25,
		S_RR0   = 7'd26, S_RR1   = 7'd27, S_CTR   = 7'd28,
		S_M2B   = 7'd29, S_M2B1  = 7'd30, S_M2B2  = 7'd31,
		S_B2M   = 7'd32, S_B2M1  = 7'd33, S_B2M2  = 7'd34, S_B2M3 = 7'd35,
		S_B2M4  = 7'd36, S_B2M5  = 7'd37,
		S_PAD   = 7'd38, S_SRC   = 7'd39,
		S_FLT   = 7'd40, S_FLTW  = 7'd41, S_FLT1  = 7'd42, S_FLT2 = 7'd43,
		S_FLTV  = 7'd44, S_FLT3  = 7'd45,
		S_TX0   = 7'd46, S_TX1   = 7'd47, S_TX2   = 7'd48, S_TX3  = 7'd49,
		S_TX4   = 7'd50, S_TX5   = 7'd51, S_TX6   = 7'd52, S_TX7  = 7'd53,
		S_TX8   = 7'd54, S_TX9   = 7'd55,
		S_TXF   = 7'd60, S_TXW   = 7'd61,
		S_TXV   = 7'd62, S_TXN   = 7'd63,
		S_RX0   = 7'd64, S_RX3   = 7'd67,
		S_RXA   = 7'd74, S_RXB   = 7'd75,
		S_RXC   = 7'd76, S_RXD   = 7'd77, S_RXE   = 7'd78, S_RXF  = 7'd79,
		S_RXG   = 7'd80, S_RXH   = 7'd81, S_RXI   = 7'd82, S_RXJ  = 7'd83,
		S_RXZ   = 7'd84, S_RXW   = 7'd85;

	task dma;
		input  [1:0] c;
		input [17:0] a;
		input [15:0] d;
		input  [6:0] nxt;
		begin
			dma_go <= 1'b1;
			dma_c  <= c;
			dma_a  <= a;
			dma_wd <= d;
			ret    <= nxt;
			st     <= S_DMAW;
		end
	endtask

	// the stream's byte: the buffer, or the CRC after the frame
	wire [11:0] mv_q = mv_p - mv_flen;
	wire [31:0] crcf = ~crc;
	wire  [7:0] mv_byte = (mv_p < mv_flen) ? a_rd :
	                      (mv_q[1:0] == 2'd0) ? crcf[7:0] :
	                      (mv_q[1:0] == 2'd1) ? crcf[15:8] :
	                      (mv_q[1:0] == 2'd2) ? crcf[23:16] : crcf[31:24];

	// the next ring entries
	wire        tx_wrap = (txi + 16'd1 == trlen);
	wire        rx_wrap = (rxi + 16'd1 == rrlen);
	wire [17:0] tx_step = {9'd0, telen, 1'b0};
	wire [17:0] rx_step = {9'd0, relen, 1'b0};

	// receive: what goes in this buffer
	wire [11:0] rx_left = rxlen - mv_p;

	always @(posedge clk) begin
		dma_go <= 1'b0;
		a_we <= 1'b0;
		ev_int <= 8'd0;
		ev_state_we <= 1'b0;
		ev_cmd_done <= 1'b0;
		rx_ack <= 1'b0;
		if (rst || soft_rst) begin
			st <= S_IDLE;
			phys <= MAC;
			mode <= 16'd0;
			mc_n <= 4'd0;
			tdrb <= 18'd0; rdrb <= 18'd0;
			telen <= 8'd0; relen <= 8'd0;
			trlen <= 16'd0; rrlen <= 16'd0;
			txi <= 16'd0; rxi <= 16'd0;
			txda <= 18'd0; rxda <= 18'd0;
			tx_pend <= 1'b0;
			lcnt <= 16'd0;
			tx_req <= 1'b0;
			rx_tmr <= 10'd0;
		end else case (st)

		S_DMAW: if (dma_done) st <= ret;

		// ---------------------------------------------------- main loop
		S_IDLE: begin
			if (cmd_req)
				st <= S_CMD;
			else if (state == ST_RUN && tx_pend)
				st <= S_TX0;
			else if (state == ST_RUN && rx_req && rx_tmr == 10'd0)
				st <= S_RX0;
			if (rx_tmr != 10'd0) rx_tmr <= rx_tmr - 10'd1;
		end

		// ---------------------------------------------------- port commands
		S_CMD: begin
			ev_cmd_done <= 1'b1;
			case (pcmd)
			4'd1: begin                      // GETPCBB
				pcbb <= {pcsr3, pcsr2};
				st <= S_OK;
			end
			4'd2: st <= S_GC0;               // GETCMD
			4'd3: begin                      // SELFTEST
				ev_state <= ST_READY; ev_state_we <= 1'b1;
				st <= S_OK;
			end
			4'd4: if (state == ST_READY) begin   // START
				ev_state <= ST_RUN; ev_state_we <= 1'b1;
				txi <= 16'd0; rxi <= 16'd0;
				txda <= tdrb; rxda <= rdrb;
				st <= S_OK;
			end else st <= S_ERR;
			4'd5: st <= S_ERR;               // BOOT
			4'd8: begin                      // PDMD
				tx_pend <= 1'b1;
				st <= S_OK;
			end
			4'd14: if (state == ST_READY || state == ST_RUN) begin   // HALT
				ev_state <= ST_HALT; ev_state_we <= 1'b1;
				tx_pend <= 1'b0;
				st <= S_OK;
			end else st <= S_ERR;
			4'd15: if (state == ST_RUN) begin    // STOP
				ev_state <= ST_READY; ev_state_we <= 1'b1;
				tx_pend <= 1'b0;
				st <= S_OK;
			end else st <= S_ERR;
			default: st <= S_OK;
			endcase
		end
		S_OK:  begin ev_int <= I_DNI;  st <= S_IDLE; end
		S_ERR: begin ev_int <= I_PCEI; st <= S_IDLE; end

		// GETCMD: the PCB's words, then the function
		S_GC0: dma(2'b00, pcbb, 16'd0, S_GC1);
		S_GC1: begin pcb0 <= dma_rdat; dma(2'b00, pcbb + 18'd2, 16'd0, S_GC2); end
		S_GC2: begin pcb1 <= dma_rdat; dma(2'b00, pcbb + 18'd4, 16'd0, S_GC3); end
		S_GC3: begin pcb2 <= dma_rdat; dma(2'b00, pcbb + 18'd6, 16'd0, S_GCF); end
		S_GCF: begin
			if (dma_err || pcb0[15:8] != 8'd0)
				st <= S_ERR;
			else case (pcb0[7:0])
			8'h00: st <= S_OK;
			8'h02: begin                     // read default physical address
				dw1 <= MAC[15:0]; dw2 <= MAC[31:16]; dw3 <= MAC[47:32];
				lk <= 4'd3; st <= S_PCW;
			end
			8'h04: begin                     // read physical address
				dw1 <= phys[15:0]; dw2 <= phys[31:16]; dw3 <= phys[47:32];
				lk <= 4'd3; st <= S_PCW;
			end
			8'h05: if (pcb1[0]) st <= S_ERR; // write physical address
			else begin
				phys <= {dma_rdat, pcb2, pcb1};
				st <= S_OK;
			end
			8'h06: begin                     // read multicast list
				mv_ma <= udbb;
				mv_base <= MCB; mv_p <= 12'd0;
				mv_n <= {8'd0, mc_n} * 12'd6;
				mv_flen <= 12'hFFF;
				mret <= S_OK; st <= S_B2M;
			end
			8'h07: if (pcb2[15:8] > 8'd10) st <= S_ERR;   // write multicast list
			else begin
				mc_n <= pcb2[11:8];
				mv_ma <= udbb;
				mv_base <= MCB; mv_p <= 12'd0;
				mv_n <= {4'd0, pcb2[15:8]} * 12'd6;
				mret <= S_OK; st <= S_M2B;
			end
			8'h08: st <= (pcb1[0] || pcb2[7:2] != 6'd0) ? S_ERR : S_RR0;
			8'h09: st <= (pcb1[0] || pcb2[7:2] != 6'd0 || state == ST_RUN) ? S_ERR : S_WR0;
			8'h0A, 8'h0B: begin              // counters: zeros
				lcnt <= dma_rdat; st <= S_CTR;
			end
			8'h0C: begin                     // read mode
				dw1 <= mode; lk <= 4'd1; st <= S_PCW;
			end
			8'h0D: begin                     // write mode
				mode <= pcb1;
				st <= S_OK;
			end
			8'h0E, 8'h0F: begin              // read status
				dw1 <= 16'd0; dw2 <= 16'd10; dw3 <= 16'd32;
				lk <= 4'd3; st <= S_PCW;
			end
			default: st <= S_ERR;
			endcase
		end

		// dw1.. (lk words) to the PCB from its second word
		S_PCW:  dma(2'b10, pcbb + 18'd2, dw1, S_PCW1);
		S_PCW1: if (lk == 4'd1) st <= S_OK; else dma(2'b10, pcbb + 18'd4, dw2, S_PCW2);
		S_PCW2: if (lk == 4'd2) st <= S_OK; else dma(2'b10, pcbb + 18'd6, dw3, S_OK);

		// write ring format: the UDB's six words
		S_WR0: begin lk <= 4'd0; dma(2'b00, udbb, 16'd0, S_WR1); end
		S_WR1: begin
			case (lk)
			4'd0: tdrb[15:0] <= dma_rdat;
			4'd1: begin tdrb[17:16] <= dma_rdat[1:0]; telen <= dma_rdat[15:8]; end
			4'd2: trlen <= dma_rdat;
			4'd3: rdrb[15:0] <= dma_rdat;
			4'd4: begin rdrb[17:16] <= dma_rdat[1:0]; relen <= dma_rdat[15:8]; end
			default: rrlen <= dma_rdat;
			endcase
			if (lk == 4'd5) st <= S_WRF;
			else begin
				lk <= lk + 4'd1;
				dma(2'b00, udbb + {13'd0, lk + 4'd1, 1'b0}, 16'd0, S_WR1);
			end
		end
		S_WRF: begin
			txi <= 16'd0; rxi <= 16'd0;
			txda <= tdrb; rxda <= rdrb;
			st <= (tdrb[0] || rdrb[0] || rrlen < 16'd2 || trlen == 16'd0) ? S_ERR : S_OK;
		end

		// read ring format
		S_RR0: begin lk <= 4'd0; st <= S_RR1; end
		S_RR1: if (lk == 4'd6) st <= S_OK; else begin
			lk <= lk + 4'd1;
			dma(2'b10, udbb + {13'd0, lk, 1'b0},
			    (lk == 4'd0) ? tdrb[15:0] :
			    (lk == 4'd1) ? {telen, 6'd0, tdrb[17:16]} :
			    (lk == 4'd2) ? trlen :
			    (lk == 4'd3) ? rdrb[15:0] :
			    (lk == 4'd4) ? {relen, 6'd0, rdrb[17:16]} : rrlen, S_RR1);
		end

		// read counters: lcnt words of zeros
		S_CTR: if (lcnt == 16'd0 || lcnt > 16'd64) st <= S_OK; else begin
			lcnt <= lcnt - 16'd1;
			dma(2'b10, udbb + {1'b0, lcnt - 16'd1, 1'b0}, 16'd0, S_CTR);
		end

		// ---------------------------------------------------- movers
		// memory -> buffer: mv_n bytes from mv_ma to mv_base + mv_p
		S_M2B: if (mv_n == 12'd0) st <= mret;
		       else dma(2'b00, {mv_ma[17:1], 1'b0}, 16'd0, S_M2B1);
		S_M2B1: begin
			a_we <= 1'b1;
			a_ad <= mv_base + mv_p;
			a_wd <= mv_ma[0] ? dma_rdat[15:8] : dma_rdat[7:0];
			mv_p <= mv_p + 12'd1;
			mv_ma <= mv_ma + 18'd1;
			mv_n <= mv_n - 12'd1;
			st <= (!mv_ma[0] && mv_n >= 12'd2) ? S_M2B2 : S_M2B;
		end
		S_M2B2: begin
			a_we <= 1'b1;
			a_ad <= mv_base + mv_p;
			a_wd <= dma_rdat[15:8];
			mv_p <= mv_p + 12'd1;
			mv_ma <= mv_ma + 18'd1;
			mv_n <= mv_n - 12'd1;
			st <= S_M2B;
		end

		// buffer -> memory: mv_n bytes of the stream to mv_ma (the
		// buffer at mv_base + mv_p, the CRC from mv_flen on)
		S_B2M: if (mv_n == 12'd0) st <= mret; else begin
			a_ad <= mv_base + mv_p;
			st <= S_B2M1;
		end
		S_B2M1: st <= S_B2M2;                // the buffer's read latency
		S_B2M2: begin
			mv_b0 <= mv_byte;
			if (mv_p < mv_flen) crc <= crc8(crc, a_rd);
			mv_p <= mv_p + 12'd1;
			if (!mv_ma[0] && mv_n >= 12'd2) begin
				a_ad <= mv_base + mv_p + 12'd1;
				st <= S_B2M3;
			end else
				dma(2'b11, mv_ma, {mv_byte, mv_byte}, S_B2M4);
		end
		S_B2M3: st <= S_B2M5;
		S_B2M5: begin
			if (mv_p < mv_flen) crc <= crc8(crc, a_rd);
			mv_p <= mv_p + 12'd1;
			mv_n <= mv_n - 12'd1;
			mv_ma <= mv_ma + 18'd1;
			dma(2'b10, mv_ma, {mv_byte, mv_b0}, S_B2M4);
		end
		S_B2M4: begin
			mv_n <= mv_n - 12'd1;
			mv_ma <= mv_ma + 18'd1;
			st <= S_B2M;
		end

		// zeros at mv_base + mv_p up to byte 60
		S_PAD: if (mv_p >= 12'd60) st <= mret; else begin
			a_we <= 1'b1;
			a_ad <= mv_base + mv_p;
			a_wd <= 8'd0;
			mv_p <= mv_p + 12'd1;
		end

		// our address as the transmit frame's source (bytes 6-11)
		S_SRC: if (lk == 4'd6) st <= mret; else begin
			a_we <= 1'b1;
			a_ad <= TXB + 12'd6 + {8'd0, lk};
			a_wd <= phys[{lk[2:0], 3'b000} +: 8];
			lk <= lk + 4'd1;
		end

		// the filter: is the frame at mv_base for us? -> fmatch
		S_FLT:  begin fk <= 3'd0; a_ad <= mv_base; st <= S_FLTW; end
		S_FLTW: st <= S_FLT1;
		S_FLT1: begin
			dst <= {a_rd, dst[47:8]};
			if (fk == 3'd5) st <= S_FLT2;
			else begin
				fk <= fk + 3'd1;
				a_ad <= mv_base + {9'd0, fk} + 12'd1;
				st <= S_FLTW;
			end
		end
		S_FLT2: begin
			fmatch <= mode[15] || (mode[14] && dst[0]) ||
			          dst == phys || dst == 48'hFFFF_FFFF_FFFF;
			fk <= 3'd0; fe <= 4'd0; fm_e <= 1'b1;
			fa <= MCB; a_ad <= MCB;
			st <= (mc_n == 4'd0) ? mret : S_FLTV;
		end
		S_FLTV: st <= S_FLT3;
		S_FLT3: begin
			if (fk == 3'd5) begin
				if (fm_e && a_rd == dst[47:40]) fmatch <= 1'b1;
				fm_e <= 1'b1;
				fk <= 3'd0;
				fe <= fe + 4'd1;
			end else begin
				fm_e <= fm_e && (a_rd == dst[{fk, 3'b000} +: 8]);
				fk <= fk + 3'd1;
			end
			fa <= fa + 12'd1;
			a_ad <= fa + 12'd1;
			st <= (fk == 3'd5 && fe + 4'd1 == mc_n) ? mret : S_FLTV;
		end

		// ---------------------------------------------------- transmit
		// an entry: word 0 length, 1 address, 2 flags and address
		// <17:16>, 3 errors
		S_TX0: dma(2'b00, txda + 18'd4, 16'd0, S_TX1);
		S_TX1: begin
			dw2 <= dma_rdat;
			if (dma_err || !dma_rdat[15]) begin
				tx_pend <= 1'b0;             // the driver's: done
				if (dma_err) ev_int <= I_SERI;
				st <= S_IDLE;
			end else
				dma(2'b00, txda, 16'd0, S_TX2);
		end
		S_TX2: begin dw0 <= dma_rdat; dma(2'b00, txda + 18'd2, 16'd0, S_TX3); end
		S_TX3: begin
			dw1 <= dma_rdat;
			if (dw2[9]) begin                // STP: a new frame
				flen <= 12'd0;
				ferr <= 1'b0;
			end
			st <= S_TX4;
		end
		S_TX4: begin
			// the data (1514 bytes in all at most)
			mv_ma <= {dw2[1:0], dw1};
			mv_base <= TXB;
			mv_p <= flen;
			if ({4'd0, flen} + dw0 > 16'd1514) begin
				mv_n <= 12'd1514 - flen;
				ferr <= 1'b1;
			end else
				mv_n <= dw0[11:0];
			mret <= S_TX5;
			st <= S_M2B;
		end
		S_TX5: begin
			flen <= mv_p;
			dw3 <= 16'd0;
			if (dw2[8]) begin                // ENP: pad, source, send
				mret <= S_TX6;
				st <= S_PAD;
			end else
				st <= S_TXV;
		end
		S_TX6: begin flen <= mv_p; lk <= 4'd0; mret <= S_TX7; st <= S_SRC; end
		S_TX7: begin mv_base <= TXB; mret <= S_TX8; st <= S_FLT; end
		// the frame (flen bytes at TXB) to the frame port
		S_TX8: begin
			tx_req <= 1'b1;
			tx_len <= flen;
			st <= S_TX9;
		end
		S_TX9: if (tx_ack) begin
			tx_req <= 1'b0;
			if (tx_fail) dw3 <= 16'h0400;     // RTRY: it could not be sent
			st <= S_TXF;
		end
		S_TXF: begin
			if (ferr) dw3 <= dw3 | 16'h8000; // BUFL
			st <= S_TXW;
		end
		S_TXW: dma(2'b10, txda + 18'd6, dw3, S_TXV);
		S_TXV: dma(2'b10, txda + 18'd4,
		           {1'b0, (dw2[8] && (ferr || dw3 != 16'd0)),
		            (dw2[8] && fmatch), 3'b000, dw2[9:0]}, S_TXN);
		S_TXN: begin
			if (dw2[8]) ev_int <= I_TXI;
			txi  <= tx_wrap ? 16'd0 : txi + 16'd1;
			txda <= tx_wrap ? tdrb : txda + tx_step;
			st <= cmd_req ? S_IDLE : S_TX0;  // a command first
		end

		// ---------------------------------------------------- receive
		// a frame on the frame port (rx_len bytes at RXB): a buffer for it?
		S_RX0: dma(2'b00, rxda + 18'd4, 16'd0, S_RX3);
		S_RX3: begin
			dw2 <= dma_rdat;
			flen <= rx_len;
			if (dma_err || !dma_rdat[15]) begin
				if (dma_err) ev_int <= I_SERI;
				rx_tmr <= 10'd1023;          // it waits; again in 20 us
				st <= S_IDLE;
			end else if (rx_len < 12'd14 || rx_len > 12'd1514)
				st <= S_RXZ;                 // not a frame: dropped
			else begin
				mv_base <= RXB;
				mret <= S_RXA;
				st <= S_FLT;
			end
		end
		S_RXA: begin
			if (!fmatch) st <= S_RXZ;        // not for us: dropped
			else begin
				mv_base <= RXB;
				mv_p <= flen;
				mret <= S_RXB;
				st <= S_PAD;
			end
		end
		S_RXB: begin
			mv_flen <= mv_p;
			rxlen <= mv_p + 12'd4;
			mv_p <= 12'd0;
			crc <= 32'hFFFFFFFF;
			rfirst <= 1'b1;
			st <= S_RXC;
		end
		S_RXC: dma(2'b00, rxda, 16'd0, S_RXD);
		S_RXD: begin dw0 <= dma_rdat; dma(2'b00, rxda + 18'd2, 16'd0, S_RXE); end
		S_RXE: begin
			dw1 <= dma_rdat;
			mv_ma <= {dw2[1:0], dma_rdat};
			mv_n <= (dw0 < {4'd0, rx_left}) ? dw0[11:0] : rx_left;
			mret <= S_RXF;
			st <= S_B2M;
		end
		S_RXF: begin
			// MLEN, and NCHN when it did not fit and DRDC is on
			dw3 <= {2'b00, (mode[13] && mv_p != rxlen), 1'b0, rxlen};
			st <= S_RXG;
		end
		S_RXG: dma(2'b10, rxda + 18'd6, dw3, S_RXH);
		S_RXH: dma(2'b10, rxda + 18'd4,
		           {6'd0, rfirst, (mv_p == rxlen || mode[13]), dw2[7:0]}, S_RXI);
		S_RXI: begin
			rxi  <= rx_wrap ? 16'd0 : rxi + 16'd1;
			rxda <= rx_wrap ? rdrb : rxda + rx_step;
			rfirst <= 1'b0;
			if (mv_p == rxlen || mode[13]) begin
				ev_int <= I_RXI;
				st <= S_RXZ;
			end else
				dma(2'b00, (rx_wrap ? rdrb : rxda + rx_step) + 18'd4, 16'd0, S_RXJ);
		end
		S_RXJ: begin
			// the next buffer of a chained frame
			dw2 <= dma_rdat;
			if (dma_err || !dma_rdat[15]) begin
				ev_int <= I_RCBI;            // no buffer: the rest is lost
				st <= S_RXZ;
			end else
				st <= S_RXC;
		end
		// the frame port's frame is done with
		S_RXZ: begin rx_ack <= 1'b1; st <= S_RXW; end
		S_RXW: if (!rx_req) st <= S_IDLE;
		default: st <= S_IDLE;
		endcase
	end

endmodule

`default_nettype wire
