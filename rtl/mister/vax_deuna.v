//============================================================================
//  vax_deuna.v - a DEUNA, DEC's Unibus Ethernet port, on the DW780's
//  Unibus, at 774510, vector 120, BR5 (the first DEUNA's addresses).
//
//  After the DEUNA User's Guide (EK-DEUNA-UG-001, 1983; "UG" below),
//  chapter 4. It began as Akio Itoh's arty_deuna.v (his Arty S7 port of
//  this core, BSD-2-Clause, below): his Unibus side, DMA, movers, address
//  filter and CRC; his W5500 side is replaced by a frame port, and the
//  rest follows the UG:
//
//    PCSR0  <15:8> SERI PCEI RXI TXI DNI RCBI 0 USCI, written 1 to clear;
//           <7> INTR, their OR; <6> INTE; <5> RSET (reads 0); <3:0> the
//           port command, read back. A write that changes INTE changes
//           nothing else: the port command field is locked (UG 4.3.1,
//           example 4-1). INTE set while INTR is set interrupts.
//    PCSR1  <7> PCTO: a port command ended in a Unibus timeout (with
//           PCEI); <6:4> 0, a DEUNA; <3:0> the state: 0 reset (the
//           self-test), 2 ready, 3 running. XPWR, ICAB and the self-test
//           code read 0: no failure.
//    PCSR2, PCSR3  the port control block's address; a reset keeps them.
//
//  Port commands (UG table 4-6): NO-OP, 6 and 7 do nothing, not even DNI;
//  GET PCBB; GET CMD; SELF-TEST: the reset state for the self-test's
//  seven seconds (T_SELFTEST), then ready with DNI; START: ready ->
//  running (ignored when running); BOOT: refused (PCEI: no down-line
//  loadable microcode here); PDMD; 9-14: DNI and nothing else; STOP:
//  running -> ready (nothing in another state). RSET and the Unibus's
//  INIT reset the DEUNA (ready at once, DNI); power-up runs the
//  self-test (pwr).
//
//  The port control block's functions (UG 4.4), with the UG's checks
//  (any other value is a function error, PCEI): no-operation (0, 3);
//  read the default physical address (2); read and write the physical
//  address (4, 5); read and write the multicast list (6, 7; ten); read
//  and write the ring format (10, 11 octal; not while running); read,
//  and read and clear, the counters (12, 13: the 32 words of UG figure
//  4-16); read and write the mode (14, 15); read, and read and clear, the
//  port status (16, 17); read and write the system ID parameters (22,
//  23: 28-100 words, the UG's defaults after a reset); read and write
//  the load server address (24, 25; AB-00-00-01-00-00 after a reset).
//  Refused: load and start microaddress (1), dump and load internal
//  memory (20, 21) - the DEUNA's microcode is not a T-11 program here -
//  but for the dump of one word, which is zero: DEC's EVDWB and EVDWC read
//  one before they begin and go no further without it. EVDWB reads 21040,
//  where the T-11 has the switches of the board (zero is how UG tables 2-6
//  and 2-7 have them set in a VAX: no remote boot, no self-test loop);
//  EVDWC 51060, a word of the ROM - the same number, but decimal.
//
//  Datagram service (UG 4.5-4.9): transmit polling from the current
//  entry while the DEUNA owns entries: entries without STP are given
//  back with BUFL; a packet is gathered from STP to ENP, looking ahead
//  for each next entry (BUFL in the last one owned when the next is not
//  owned or starts a packet); the lengths of UG table 4-29 (TPAD, DTCR);
//  the source address put in; MTCH when the packet is for the DEUNA
//  itself; status in the last entry, TXI when polling stops. Receive:
//  the DEUNA acquires a buffer ahead (when it starts, on a polling
//  demand, after a packet); a packet that finds none waits in the DEUNA's
//  own memory, which has room for twelve (the UG gives its size, 32 KB;
//  EVDWB test 11 sends twelve that must not be lost, and one that must);
//  the next is lost (RCBI once, again only after a polling demand).
//  Chaining unless DRDC (then NCHN
//  and the packet truncated); BUFL when the next buffer is not owned;
//  status in the ENP entry; the message length counts the CRC. LOOP
//  loops a sent packet back inside the DEUNA; with HDPX clear the DEUNA
//  receives what it sends to itself, with CRC set (UG table 4-22). With
//  DTCR the driver puts the CRC: a looped packet with a wrong one is
//  received with CRC set, and on the wire no other station takes it. A
//  Unibus timeout on a ring suspends datagram service (TMOT, SERI) until
//  STOP and START; on a buffer it is UBTO in the entry. Counters as UG
//  table 4-21 (no collisions or deferrals on this wire).
//
//  Maintenance messages (UG 4.10), which the DEUNA's microcode answers on
//  its own, ready or running, with nothing of it seen by the VAX, unless
//  DMNT or DTCR is set in the mode: a loop message (type 90-00, to its
//  physical address or to everybody) whose function is Forward goes on to
//  the forward address, 8 more in its skip count; a request ID (60-02,
//  code 5, to its physical address) gets the system ID message, made of
//  the system ID parameters, with the request's receipt number; and every
//  T_SYSID seconds the system ID goes to the remote console multicast
//  address, AB-00-00-02-00-00. Any other message, a loop Reply, a boot
//  message (the board's switches say that remote boot is off) is a
//  datagram like the rest. None of this is counted.
//
//  Not done: down-line load; the collision test (ECT: it always passes).
//
//  The frame port: the first 4 KB of the module's buffer, by its second
//  port (fb_*), and two handshakes.
//    transmit  tx_req rises with a packet at buffer byte 0, tx_len bytes
//              (no CRC); the other side reads it through fb_* and answers
//              tx_ack for a clock (tx_fail with it: the packet could not
//              be sent, RTRY in its entry); tx_req falls.
//    receive   the other side writes a packet (no CRC) at buffer byte
//              2048 through fb_*, then holds rx_req with its length
//              rx_len until rx_ack comes for a clock: the packet is taken,
//              or lost, or not for the DEUNA. It writes the next only
//              after it has dropped rx_req. A packet under 60 bytes is
//              padded to 60 as the wire would have carried it; under 14
//              or over 1514 it is dropped.
//  The engine does one thing at a time: while it waits for tx_ack it
//  does not take a received packet, so the other side must answer tx_ack
//  without waiting for rx_ack. With the port tied off (tx_ack = tx_req,
//  tx_fail = rx_req = 0) the DEUNA works with nothing at the other end.
//  mac is the default physical address, the one in the DEUNA's ROM; phys
//  and prom tell the other side what the DEUNA listens to.
//
//  en: the OSD's switch; with it off the DEUNA does not answer at all
//  (the Unibus times out at 774510, as with no DEUNA in the machine).
//
//  Interrupts on BR5 (ub_br[1]), vector VEC.
//
//  SPDX-License-Identifier: BSD-2-Clause
//  Copyright (c) 2026 Akio Itoh (arty_deuna.v)
//  The frame port and the rest after the User's Guide: 2026, for the
//  MiSTer port.
//============================================================================

`default_nettype none

module vax_deuna #(
	parameter [17:0] BASE       = 18'o774510,
	parameter [15:0] VEC        = 16'o120,
	parameter        CLK_HZ     = 50000000,
	parameter        CLK_SEC    = CLK_HZ,                 // a second (less in benches)
	parameter [31:0] T_SELFTEST = 32'd350000000,          // 7 s (UG 3.3.1: 7 to 10)
	parameter  [9:0] T_SYSID    = 10'd540                 // 9 min (UG 4.10.2: 8 to 10)
) (
	input  wire         clk,
	input  wire         pwr,               // power-up: the self-test
	input  wire         rst,               // reset, as the Unibus's INIT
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
	output reg          rx_ack,
	input  wire  [47:0] mac,               // byte 0 low
	output reg   [47:0] phys,
	output wire         prom
);

	assign ub_vec = VEC;

	localparam [3:0] ST_RESET = 4'd0, ST_READY = 4'd2, ST_RUN = 4'd3;

	// the buffer: the packet sent at 0, the packet received at 2048, the
	// multicast list (two copies: a write goes to the other one, and takes
	// its place if every address is a multicast one) at 3584 and 3648, the
	// system ID parameters (100 words) at 3712; from 4096 on the twelve
	// packets that can wait for a receive buffer, 1.5 KB each, with two
	// bytes at the end for what there is to know of them
	localparam [14:0] TXB = 15'd0, RXB = 15'd2048, MCB0 = 15'd3584,
	                  MCB1 = 15'd3648, SIDB = 15'd3712;
	localparam  [3:0] QMAX = 4'd12;
	localparam [14:0] QB = 15'd4096, QSZ = 15'd1536, QI = 15'd1534,
	                  QL = QB + 15'd11 * QSZ;        // the last one

	// PCSR0 <15:8>
	localparam [7:0] I_SERI = 8'h80, I_PCEI = 8'h40, I_RXI = 8'h20,
	                 I_TXI = 8'h10, I_DNI = 8'h08, I_RCBI = 8'h04;

	// ==================================================================
	//  the registers
	// ==================================================================
	reg   [7:0] ints;
	reg         inte;
	reg   [3:0] pcmd;
	reg  [15:0] pcsr2;
	reg   [1:0] pcsr3;
	wire        intr = |ints;
	reg   [3:0] state;               // the engine's
	reg         pcto;                // the engine's

	reg         cmd_req;             // a port command for the engine
	reg   [1:0] rq_rst;              // one clock: 1 INIT, 2 RSET, 3 power-up

	// from the engine, one clock each
	reg   [7:0] ev_int;
	reg         ev_cmd_done;

	reg         ireq;
	assign ub_br = {2'b00, ireq, 1'b0};    // BR5

	wire        sel = en && ub_msyn && (ub_a[17:3] == BASE[17:3]);
	reg   [2:0] s_t;
	wire  [7:0] ints_ev = ints | ev_int;

	always @(posedge clk) begin
		ub_intr <= 1'b0;
		rq_rst  <= 2'd0;
		if (pwr || rst || ub_init) begin
			ints <= 8'd0;
			inte <= 1'b0;
			pcmd <= 4'd0;
			if (pwr) begin
				pcsr2 <= 16'd0;
				pcsr3 <= 2'd0;
			end
			cmd_req <= 1'b0;
			ireq <= 1'b0;
			ub_ssyn <= 1'b0;
			ub_rd <= 16'd0;
			s_t <= 3'd0;
			rq_rst <= pwr ? 2'd3 : 2'd1;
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
					2'd1: ub_rd <= {8'd0, pcto, 3'b000, state};
					2'd2: ub_rd <= pcsr2;
					default: ub_rd <= {14'd0, pcsr3};
					endcase
					if (ub_c[1]) case (ub_a[2:1])
					2'd0: begin
						// <15:8> written 1 to clear (a word, or the odd byte)
						if (!ub_c[0] || ub_a[0])
							ints <= ints_ev & ~(ub_d[15:8] & 8'hFD);
						if (!ub_c[0] || !ub_a[0]) begin
							if (ub_d[5]) begin             // RSET
								ints  <= 8'd0;
								inte  <= 1'b0;
								pcmd  <= 4'd0;
								cmd_req <= 1'b0;
								ireq  <= 1'b0;
								rq_rst <= 2'd2;
							end else if (ub_d[6] != inte) begin
								// the interlock: INTE changes, the
								// port command field does not
								inte <= ub_d[6];
								if (ub_d[6] && (intr || ev_int != 8'd0))
									ireq <= 1'b1;
							end else begin
								pcmd <= ub_d[3:0];
								// NO-OP, 6 and 7: nothing; nothing
								// either while the self-test runs
								if (ub_d[3:0] != 4'd0 && ub_d[3:0] != 4'd6 &&
								    ub_d[3:0] != 4'd7 && state != ST_RESET &&
								    !cmd_req)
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

	// any reset, for the engine and the DMA
	wire        eng_rst = rq_rst != 2'd0;

	// ==================================================================
	//  the buffer: port A for the engine, port B for the frame port
	// ==================================================================
	// (no_rw_check: both ports write, and Quartus makes a block RAM of that
	// only if nothing is promised of a read at the address being written;
	// nothing here looks at one)
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] mem [0:22527];
	reg  [14:0] a_ad;
	reg   [7:0] a_wd;
	reg         a_we;
	reg   [7:0] a_rd;

	always @(posedge clk) begin
		if (a_we) mem[a_ad] <= a_wd;
		a_rd <= mem[a_ad];
	end
	always @(posedge clk) begin
		if (fb_we) mem[{3'd0, fb_ad}] <= fb_wd;
		fb_rd <= mem[{3'd0, fb_ad}];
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
	reg   [9:0] dt;
	localparam integer DMA_TMO_I = CLK_HZ / 100000;   // 10 us without slave sync
	localparam [9:0] DMA_TMO = DMA_TMO_I[9:0];
	reg   [3:0] dburst;
	reg         downed;
	reg         dma_wait;            // asked for while the bus goes back

	always @(posedge clk) begin
		dma_done <= 1'b0;
		if (eng_rst) begin
			ds <= D_IDLE;
			dv_npr <= 1'b0;
			dv_msyn <= 1'b0;
			dv_a <= 18'd0;
			dv_c <= 2'd0;
			dv_d <= 16'd0;
			downed <= 1'b0;
			dma_err <= 1'b0;
			dburst <= 4'd0;
			dt <= 10'd0;
			dma_wait <= 1'b0;
		end else case (ds)
		D_IDLE: begin
			if (dma_go || dma_wait) begin
				dma_wait <= 1'b0;
				dv_a <= dma_a;
				dv_c <= dma_c;
				dv_d <= dma_wd;
				dt <= 10'd0;
				if (downed)
					ds <= D_SET;
				else begin
					dv_npr <= 1'b1;
					ds <= D_NPR;
				end
			end else if (downed) begin
				if (dt == 10'd16) begin       // nothing more: the bus back
					dv_npr <= 1'b0;
					downed <= 1'b0;
					ds <= D_FREE;
				end else
					dt <= dt + 10'd1;
			end
		end
		D_NPR: if (dv_npg) begin
			downed <= 1'b1;
			dburst <= 4'd0;
			dt <= 10'd0;
			ds <= D_SET;
		end
		D_SET: begin
			// address and data 150 ns before MSYN
			if (dt == 10'd6) begin
				dv_msyn <= 1'b1;
				dt <= 10'd0;
				ds <= D_SYN;
			end else
				dt <= dt + 10'd1;
		end
		D_SYN: begin
			if (dv_ssyn) begin
				dv_msyn <= 1'b0;
				dma_rdat <= dv_rd;
				dma_err <= 1'b0;
				ds <= D_REL;
			end else if (dt == DMA_TMO) begin   // no slave sync in 10 us
				dv_msyn <= 1'b0;
				dma_rdat <= 16'd0;
				dma_err <= 1'b1;
				ds <= D_REL;
			end else
				dt <= dt + 10'd1;
		end
		D_REL: if (!dv_ssyn) begin
			dma_done <= 1'b1;
			dt <= 10'd0;
			dburst <= dburst + 4'd1;
			if (dburst == 4'd15) begin
				dv_npr <= 1'b0;
				downed <= 1'b0;
				ds <= D_FREE;
			end else
				ds <= D_IDLE;
		end
		D_FREE: begin                        // until the UBA has it back
			if (dma_go) dma_wait <= 1'b1;
			if (!dv_npg) ds <= D_IDLE;
		end
		default: ds <= D_IDLE;
		endcase
	end

	// ==================================================================
	//  CRC-32 (Ethernet, reflected)
	// ==================================================================
	localparam [31:0] CRC_OK = 32'hDEBB20E3;     // over a packet and its CRC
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

	// counters latch at their maximum (UG 4.4.8)
	function [31:0] add32;
		input [31:0] a;
		input [31:0] b;
		reg   [32:0] s;
		begin
			s = {1'b0, a} + {1'b0, b};
			add32 = s[32] ? 32'hFFFFFFFF : s[31:0];
		end
	endfunction
	function [15:0] inc16;
		input [15:0] a;
		inc16 = (a == 16'hFFFF) ? a : a + 16'd1;
	endfunction

	// the system ID parameters after a reset (UG table 4-27), word k
	function [15:0] sid_def;
		input  [6:0] k;
		input [47:0] m;
		case (k)
		7'd11: sid_def = 16'h0260;       // TYPE: 60-02, MOP remote console
		7'd12: sid_def = 16'd28;         // CCOUNT
		7'd13: sid_def = 16'd7;          // CODE: system ID
		7'd15: sid_def = 16'd1;          // MVTYPE
		7'd16: sid_def = 16'h0303;       // MVVER 3, MVLEN 3
		7'd18: sid_def = 16'd2;          // FTYPE
		7'd19: sid_def = 16'h0502;       // FVAL1 5, FLEN 2
		7'd20: sid_def = 16'h0700;       // HATYPE <07:00> 7, FVAL2 0
		7'd21: sid_def = 16'h0600;       // HALEN 6, HATYPE <15:08> 0
		7'd22: sid_def = m[15:0];        // HA: the default physical address
		7'd23: sid_def = m[31:16];
		7'd24: sid_def = m[47:32];
		7'd25: sid_def = 16'h0064;       // DTYPE
		7'd26: sid_def = 16'h0101;       // DVALUE 1, DLEN 1
		default: sid_def = 16'd0;        // VC, SOFTID, the rest
		endcase
	endfunction

	// ==================================================================
	//  the engine
	// ==================================================================
	reg   [6:0] st, ret, mret, aret, tret;
	reg  [15:0] mode;
	reg   [3:0] mc_n;                // multicast addresses in the list
	reg         mc_sel;              // the list in use: MCB0 or MCB1
	wire [14:0] mcb  = mc_sel ? MCB1 : MCB0;
	wire [14:0] mcbo = mc_sel ? MCB0 : MCB1;
	reg  [47:0] lsa;                 // the load server address
	reg  [15:0] pcb0, pcb1, pcb2;
	reg  [17:0] pcbb;
	wire [17:0] udbb = {pcb2[1:0], pcb1};
	reg  [17:0] tdrb, rdrb;          // ring bases
	reg   [7:0] telen, relen;        // entry lengths in words
	reg  [15:0] trlen, rrlen;        // entries
	reg  [15:0] txi, rxi;            // the current entries
	reg  [17:0] txda, rxda;          // and their addresses
	reg  [15:0] u0, u1, u2, u3, u4, u5;   // a ring format being written

	// the mode (UG table 4-22)
	wire        m_prom = mode[15], m_enal = mode[14], m_drdc = mode[13],
	            m_tpad = mode[12], m_dmnt = mode[9], m_dtcr = mode[3],
	            m_loop = mode[2], m_hdpx = mode[0];
	assign prom = m_prom && state == ST_RUN;

	// the port status (UG table 4-23)
	reg         s_merr, s_cerr, s_tmot, s_rrng, s_trng;
	wire        s_errs = s_merr | s_tmot | s_rrng | s_trng;
	wire [15:0] statw = {s_errs, s_merr, 1'b0, s_cerr, s_tmot, 1'b0, s_rrng,
	                     s_trng, 8'd0};

	// datagram service
	reg         tx_poll;             // transmit polling (a polling demand)
	reg         tx_any;              // it went through an entry: TXI when it stops
	reg         rx_poll;             // try to acquire a receive buffer
	reg         rx_acq;              // a receive buffer is acquired:
	reg  [15:0] rx_slen;             //   its length
	reg  [17:0] rx_segb;             //   its address
	reg   [7:0] rx_w2lo;             //   its status word's low byte
	reg         rcbi_arm;            // RCBI may be set
	reg         susp;                // a ring timeout: no service until STOP
	reg  [31:0] st_cnt;              // the self-test
	reg         sid_init;            // the system ID parameters to their defaults
	reg   [7:0] sb;
	wire [15:0] sid_w = sid_def(sb[7:1], mac);

	// what comes in is for the rings, or a maintenance message perhaps
	wire        r_dg  = state == ST_RUN && !susp;
	wire        r_mnt = (state == ST_RUN || state == ST_READY) &&
	                    !m_dmnt && !m_dtcr;
	reg   [9:0] sid_t;               // seconds since the last system ID
	reg         sid_due;             // time for one
	reg         mnt_rx;              // a received message is being answered
	reg   [2:0] mk;                  // a byte of a maintenance message

	// counters (UG table 4-21)
	reg  [31:0] sec_t;
	reg  [15:0] c_secs, c_rxe, c_lostl, c_txa;
	reg  [31:0] c_rxp, c_rxm, c_rxb, c_rxmb, c_txp, c_txm, c_txb, c_txmb;
	reg         c_rxcrc;             // the receive error bitmap: CRC
	reg         c_txrtry, c_txmlen;  // the transmit abort bitmap: RTRY, MLEN
	reg   [5:0] ck;                  // the counter word being written
	reg   [5:0] cn;                  // and how many
	reg  [15:0] ctr_w;
	always @* begin
		case (ck[4:0])
		5'd0:  ctr_w = {10'd0, cn};      // words written
		5'd1:  ctr_w = c_secs;
		5'd2:  ctr_w = c_rxp[15:0];
		5'd3:  ctr_w = c_rxp[31:16];
		5'd4:  ctr_w = c_rxm[15:0];
		5'd5:  ctr_w = c_rxm[31:16];
		5'd6:  ctr_w = {15'd0, c_rxcrc};
		5'd7:  ctr_w = c_rxe;
		5'd8:  ctr_w = c_rxb[15:0];
		5'd9:  ctr_w = c_rxb[31:16];
		5'd10: ctr_w = c_rxmb[15:0];
		5'd11: ctr_w = c_rxmb[31:16];
		5'd13: ctr_w = c_lostl;
		5'd14: ctr_w = c_txp[15:0];
		5'd15: ctr_w = c_txp[31:16];
		5'd16: ctr_w = c_txm[15:0];
		5'd17: ctr_w = c_txm[31:16];
		5'd24: ctr_w = c_txb[15:0];
		5'd25: ctr_w = c_txb[31:16];
		5'd26: ctr_w = c_txmb[15:0];
		5'd27: ctr_w = c_txmb[31:16];
		5'd28: ctr_w = {11'd0, c_txmlen, 3'b000, c_txrtry};
		5'd29: ctr_w = c_txa;
		// lost for want of internal buffers; sent after 2, 3 or more
		// attempts, after deferring; collision test failures: none
		default: ctr_w = 16'd0;
		endcase
	end

	reg  [15:0] dw0, dw1, dw2, dw3;  // the descriptor
	reg  [15:0] nw0, nw1, nw2;       // the next one (looking ahead)
	reg  [15:0] aw0, aw2;            // a receive entry being acquired

	// movers between memory and the buffer
	reg  [17:0] mv_ma;               // memory address
	reg  [11:0] mv_n;                // bytes to go
	reg  [14:0] mv_base;             // buffer base
	reg  [11:0] mv_p;                // position in the stream
	reg  [11:0] mv_flen;             // frame bytes, then the CRC
	reg  [31:0] crc;
	reg   [7:0] mv_b0;
	reg         mv_err;              // a Unibus timeout

	reg  [11:0] flen;                // the packet in the buffer
	reg  [11:0] rtot;                // received: the packet and its CRC
	reg  [14:0] rbase;               // where the received packet is
	reg         r_self;              // the DEUNA's own packet, sent
	reg         r_q;                 // one that has waited
	reg  [14:0] q_in, q_out;         // where the next one to wait goes, the first
	reg   [3:0] q_n;                 // how many wait
	reg         r_crc;               // the CRC is appended
	reg         r_crcerr, r_bufl, r_ubto, r_nchn, rfirst;
	reg         t_bufl, t_ubto, t_big, t_mtch, t_sent;

	// the filter
	reg  [47:0] dst;
	reg   [2:0] fk;
	reg   [3:0] fe;
	reg  [14:0] fa;
	reg         fmatch, fmine, fm_e;
	reg         fphys, fphbc;        // to our physical address; or broadcast
	wire        d_phys = dst == phys, d_bcst = &dst;

	reg   [3:0] lk;

	localparam [6:0]
		S_IDLE = 7'd0,  S_DMAW = 7'd1,  S_INI  = 7'd2,
		S_CMD  = 7'd3,  S_OK   = 7'd4,  S_ERR  = 7'd5,  S_ERRT = 7'd6,
		S_OKM  = 7'd7,
		S_GC0  = 7'd8,  S_GC1  = 7'd9,  S_GC2  = 7'd10, S_GC3  = 7'd11,
		S_GCF  = 7'd12, S_PCW  = 7'd13, S_PCW1 = 7'd14, S_PCW2 = 7'd15,
		S_PCW3 = 7'd16,
		S_MCW  = 7'd17, S_MCK  = 7'd18, S_MCK1 = 7'd19, S_MCK2 = 7'd20,
		S_WR0  = 7'd21, S_WR1  = 7'd22, S_WRF  = 7'd23,
		S_RR0  = 7'd24, S_RR1  = 7'd25, S_CT0  = 7'd26, S_CT1  = 7'd27,
		S_M2B  = 7'd28, S_M2B1 = 7'd29, S_M2B2 = 7'd30,
		S_B2M  = 7'd31, S_B2M1 = 7'd32, S_B2M2 = 7'd33, S_B2M3 = 7'd34,
		S_B2M4 = 7'd35, S_B2M5 = 7'd36,
		S_PAD  = 7'd37, S_SRC  = 7'd38,
		S_FLT  = 7'd39, S_FLTW = 7'd40, S_FLT1 = 7'd41, S_FLT2 = 7'd42,
		S_FLTV = 7'd43, S_FLT3 = 7'd44,
		S_A0   = 7'd45, S_A1   = 7'd46, S_A2   = 7'd47, S_A3   = 7'd48,
		S_T0   = 7'd49, S_T1   = 7'd50, S_T2   = 7'd51, S_T3   = 7'd52,
		S_TC   = 7'd53, S_TC1  = 7'd54, S_TL1  = 7'd55, S_TL2  = 7'd56,
		S_TL3  = 7'd57, S_TL4  = 7'd58, S_TE   = 7'd59, S_TE1  = 7'd60,
		S_TE2  = 7'd61, S_TE3  = 7'd62, S_TPW  = 7'd63, S_TW3  = 7'd64,
		S_TW2  = 7'd65, S_TN   = 7'd66,
		S_R0   = 7'd67, S_R1   = 7'd68, S_R2   = 7'd69, S_R3   = 7'd70,
		S_RW   = 7'd71, S_RW1  = 7'd72, S_RL1  = 7'd73, S_RL2  = 7'd74,
		S_RL3  = 7'd75, S_RL4  = 7'd76, S_RF   = 7'd77, S_RF1  = 7'd78,
		S_RF2  = 7'd79, S_RZ   = 7'd80, S_RXW  = 7'd81, S_TE2B = 7'd82,
		S_RD   = 7'd83,
		S_CP   = 7'd84, S_CP1  = 7'd85, S_CP2  = 7'd86,
		S_MP   = 7'd87, S_MP1  = 7'd88, S_MP2  = 7'd89, S_MP3  = 7'd90,
		S_MP4  = 7'd91,
		S_ML1  = 7'd92, S_ML2  = 7'd93, S_ML3  = 7'd94,
		S_MI0  = 7'd95, S_MI1  = 7'd96, S_MI2  = 7'd97, S_MI3  = 7'd98,
		S_MI4  = 7'd99, S_MI5  = 7'd100,
		S_MS   = 7'd101, S_MS1 = 7'd102, S_MS2 = 7'd103, S_MS3 = 7'd104,
		S_SW0  = 7'd105, S_SW1 = 7'd106, S_SW2 = 7'd107, S_SW3 = 7'd108,
		S_SW4  = 7'd109,
		S_CK0  = 7'd110, S_CK1 = 7'd111, S_CK2 = 7'd112,
		S_RIN  = 7'd113, S_Q0  = 7'd114, S_Q1  = 7'd115, S_Q2  = 7'd116,
		S_Q3   = 7'd117, S_Q4  = 7'd118, S_Q5  = 7'd119;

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

	// everything a reset puts back (UG 4.9.1, table 4-37)
	task reset_all;
		begin
			phys <= mac;
			mode <= 16'd0;
			mc_n <= 4'd0;
			mc_sel <= 1'b0;
			lsa <= 48'h00_00_01_00_00_AB;      // AB-00-00-01-00-00
			tdrb <= 18'd0; rdrb <= 18'd0;
			telen <= 8'd0; relen <= 8'd0;
			trlen <= 16'd0; rrlen <= 16'd0;
			txi <= 16'd0; rxi <= 16'd0;
			txda <= 18'd0; rxda <= 18'd0;
			{s_merr, s_cerr, s_tmot, s_rrng, s_trng} <= 5'd0;
			tx_poll <= 1'b0; tx_any <= 1'b0;
			rx_poll <= 1'b0; rx_acq <= 1'b0;
			rcbi_arm <= 1'b1;
			q_n <= 4'd0; q_in <= QB; q_out <= QB;
			r_q <= 1'b0;
			susp <= 1'b0;
			tx_req <= 1'b0;
			pcto <= 1'b0;
			sid_init <= 1'b1;
			sid_due <= 1'b0;
			sb <= 8'd0;
			sec_t <= 32'd0;
			c_secs <= 16'd0; c_rxe <= 16'd0; c_lostl <= 16'd0; c_txa <= 16'd0;
			c_rxp <= 32'd0; c_rxm <= 32'd0; c_rxb <= 32'd0; c_rxmb <= 32'd0;
			c_txp <= 32'd0; c_txm <= 32'd0; c_txb <= 32'd0; c_txmb <= 32'd0;
			c_rxcrc <= 1'b0; c_txrtry <= 1'b0; c_txmlen <= 1'b0;
			st <= S_IDLE;
		end
	endtask

	// a Unibus timeout on a ring: TMOT, SERI, no service until STOP
	task ring_timeout;
		begin
			s_tmot <= 1'b1;
			ev_int <= I_SERI;
			susp <= 1'b1;
			tx_poll <= 1'b0;
			rx_poll <= 1'b0;
		end
	endtask

	// the stream's byte: the buffer, or the CRC after the frame
	wire [11:0] mv_q = mv_p - mv_flen;
	wire [31:0] crcf = ~crc;
	wire  [7:0] mv_byte = (mv_p < mv_flen) ? a_rd :
	                      (mv_q[1:0] == 2'd0) ? crcf[7:0] :
	                      (mv_q[1:0] == 2'd1) ? crcf[15:8] :
	                      (mv_q[1:0] == 2'd2) ? crcf[23:16] : crcf[31:24];

	// the entries after the current ones
	wire        tx_wrap = (txi + 16'd1 >= trlen);
	wire        rx_wrap = (rxi + 16'd1 >= rrlen);
	wire [17:0] tx_nx = tx_wrap ? tdrb : txda + {9'd0, telen, 1'b0};
	wire [17:0] rx_nx = rx_wrap ? rdrb : rxda + {9'd0, relen, 1'b0};

	// transmit: the longest packet; a segment's bytes that fit
	wire [11:0] tmax = m_dtcr ? 12'd1518 : 12'd1514;
	wire [11:0] troom = tmax - flen;
	// receive: what goes in this buffer
	wire [11:0] rleft = rtot - mv_p;
	wire [11:0] rseg = (rx_slen < {4'd0, rleft}) ? rx_slen[11:0] : rleft;
	// a packet's data bytes (no header, no CRC)
	wire [11:0] tdata = flen - (m_dtcr ? 12'd18 : 12'd14);
	wire [11:0] rdata = flen - (r_crc ? 12'd14 : 12'd18);

	always @(posedge clk) begin
		dma_go <= 1'b0;
		a_we <= 1'b0;
		ev_int <= 8'd0;
		ev_cmd_done <= 1'b0;
		rx_ack <= 1'b0;
		if (sec_t >= CLK_SEC - 1) begin
			sec_t <= 32'd0;
			c_secs <= inc16(c_secs);
			sid_t <= (sid_t >= T_SYSID - 10'd1) ? 10'd0 : sid_t + 10'd1;
			if (sid_t >= T_SYSID - 10'd1) sid_due <= 1'b1;
		end else
			sec_t <= sec_t + 32'd1;
		if (eng_rst) begin
			// power-up (3): the self-test; INIT (1): ready at once, but
			// a self-test that runs goes on; RSET (2): ready at once
			if (rq_rst == 2'd3 || rq_rst == 2'd2 || st_cnt == 32'd0)
				reset_all;
			if (rq_rst == 2'd3) begin
				state <= ST_RESET;
				st_cnt <= T_SELFTEST;
				sid_t <= 10'd0;
			end else if (rq_rst == 2'd2 || st_cnt == 32'd0) begin
				state <= ST_READY;
				st_cnt <= 32'd0;
				ev_int <= I_DNI;
			end
		end else case (st)

		S_DMAW: if (dma_done) st <= ret;

		// ---------------------------------------------------- main loop
		S_IDLE: begin
			if (sid_init)
				st <= S_INI;
			else if (st_cnt != 32'd0) begin
				st_cnt <= st_cnt - 32'd1;
				if (st_cnt == 32'd1) begin       // the self-test passed
					state <= ST_READY;
					ev_int <= I_DNI;
				end
				if (rx_req) st <= S_R0;          // (dropped)
			end else if (cmd_req)
				st <= S_CMD;
			else if (r_dg && q_n != 4'd0 && rx_acq)
				st <= S_Q2;                  // one that waits, and a buffer
			else if (r_dg && q_n != 4'd0 && rx_poll) begin
				aret <= S_IDLE;
				st <= S_A0;
			end else if (state == ST_RUN && !susp && tx_poll)
				st <= S_T0;
			else if (rx_req)
				st <= S_R0;
			else if (state == ST_RUN && !susp && rx_poll && !rx_acq) begin
				aret <= S_IDLE;
				st <= S_A0;
			end else if (sid_due) begin
				sid_due <= 1'b0;
				mnt_rx <= 1'b0;
				if (r_mnt && !m_loop) st <= S_MI0;
			end
		end

		// the system ID parameters to their defaults, a byte a clock
		S_INI: begin
			a_we <= 1'b1;
			a_ad <= SIDB + {4'd0, sb};
			a_wd <= sb[0] ? sid_w[15:8] : sid_w[7:0];
			sb <= sb + 8'd1;
			if (sb == 8'd199) begin
				sid_init <= 1'b0;
				st <= S_IDLE;
			end
		end

		// ---------------------------------------------------- port commands
		S_CMD: begin
			ev_cmd_done <= 1'b1;
			pcto <= 1'b0;
			case (pcmd)
			4'd1: begin                      // GET PCBB
				pcbb <= {pcsr3, pcsr2};
				st <= S_OK;
			end
			4'd2: st <= S_GC0;               // GET CMD
			4'd3: begin                      // SELF-TEST: the reset state
				reset_all;
				state <= ST_RESET;
				st_cnt <= T_SELFTEST;
			end
			4'd4: begin                      // START (ignored when running)
				if (state == ST_READY) begin
					state <= ST_RUN;
					txi <= 16'd0; rxi <= 16'd0;
					txda <= tdrb; rxda <= rdrb;
					tx_poll <= 1'b0; tx_any <= 1'b0;
					rx_acq <= 1'b0; rx_poll <= 1'b1;
					rcbi_arm <= 1'b1;
					q_n <= 4'd0; q_in <= QB; q_out <= QB;
					susp <= 1'b0;
				end
				st <= (state == ST_READY || state == ST_RUN) ? S_OK : S_ERR;
			end
			4'd5: st <= S_ERR;               // BOOT: no down-line load here
			4'd8: begin                      // POLLING DEMAND
				if (state == ST_RUN) begin
					tx_poll <= 1'b1;
					if (!rx_acq) rx_poll <= 1'b1;
					rcbi_arm <= 1'b1;
				end
				st <= S_OK;
			end
			4'd15: begin                     // STOP (nothing unless running)
				if (state == ST_RUN) begin
					state <= ST_READY;
					tx_poll <= 1'b0; tx_any <= 1'b0;
					rx_poll <= 1'b0; rx_acq <= 1'b0;
					susp <= 1'b0;
				end
				st <= S_OK;
			end
			default: st <= S_OK;             // 9-14: DNI, nothing else
			endcase
		end
		S_OK:   begin ev_int <= I_DNI;  st <= S_IDLE; end
		S_ERR:  begin ev_int <= I_PCEI; st <= S_IDLE; end
		S_ERRT: begin ev_int <= I_PCEI; pcto <= 1'b1; st <= S_IDLE; end
		S_OKM:  st <= mv_err ? S_ERRT : S_OK;   // after a mover

		// GET CMD: the PCB's words, then the function
		S_GC0: dma(2'b00, pcbb, 16'd0, S_GC1);
		S_GC1: if (dma_err) st <= S_ERRT; else begin
			pcb0 <= dma_rdat; dma(2'b00, pcbb + 18'd2, 16'd0, S_GC2);
		end
		S_GC2: if (dma_err) st <= S_ERRT; else begin
			pcb1 <= dma_rdat; dma(2'b00, pcbb + 18'd4, 16'd0, S_GC3);
		end
		S_GC3: if (dma_err) st <= S_ERRT; else begin
			pcb2 <= dma_rdat; dma(2'b00, pcbb + 18'd6, 16'd0, S_GCF);
		end
		S_GCF: if (dma_err) st <= S_ERRT; else begin
			mv_err <= 1'b0;
			if (pcb0[15:8] != 8'd0)
				st <= S_ERR;
			else case (pcb0[7:0])
			8'o0, 8'o3: st <= S_OK;          // no-operation
			8'o2: begin                      // read the default physical address
				dw1 <= mac[15:0]; dw2 <= mac[31:16]; dw3 <= mac[47:32];
				lk <= 4'd3; st <= S_PCW;
			end
			8'o4: begin                      // read the physical address
				dw1 <= phys[15:0]; dw2 <= phys[31:16]; dw3 <= phys[47:32];
				lk <= 4'd3; st <= S_PCW;
			end
			8'o5: if (pcb1[0]) st <= S_ERR;  // write it: not a multicast one
			else begin
				phys <= {dma_rdat, pcb2, pcb1};
				st <= S_OK;
			end
			8'o6: begin                      // read the multicast list
				if (pcb1[0] || pcb2[15:8] == 8'd0 || pcb2[15:8] > 8'd10)
					st <= S_ERR;
				else begin
					// as many as asked for, or as there are
					mv_ma <= udbb;
					mv_base <= mcb; mv_p <= 12'd0;
					mv_n <= ((pcb2[11:8] < mc_n) ? {8'd0, pcb2[11:8]} :
					         {8'd0, mc_n}) * 12'd6;
					mv_flen <= 12'hFFF;
					mret <= S_OKM; st <= S_B2M;
				end
			end
			8'o7: begin                      // write it: into the other copy
				if (pcb1[0] || pcb2[15:8] > 8'd10)
					st <= S_ERR;
				else begin
					mv_ma <= udbb;
					mv_base <= mcbo; mv_p <= 12'd0;
					mv_n <= {4'd0, pcb2[15:8]} * 12'd6;
					mret <= S_MCW; st <= S_M2B;
				end
			end
			8'o10: st <= (pcb1[0] || pcb2[7:2] != 6'd0) ? S_ERR : S_RR0;
			8'o11: st <= (pcb1[0] || pcb2[7:2] != 6'd0 || state == ST_RUN) ?
			             S_ERR : S_WR0;
			8'o12, 8'o13: begin              // the counters
				if (pcb1[0] || pcb2[15:2] != 14'd0 || dma_rdat[0])
					st <= S_ERR;
				else begin
					cn <= (dma_rdat > 16'd32) ? 6'd32 : dma_rdat[5:0];
					ck <= 6'd0;
					st <= S_CT0;
				end
			end
			8'o14: begin                     // read the mode
				dw1 <= mode; lk <= 4'd1; st <= S_PCW;
			end
			8'o15: if (pcb1[10] || pcb1[8:4] != 5'd0 || pcb1[1])
				st <= S_ERR;                 // write it
			else begin
				mode <= pcb1;
				st <= S_OK;
			end
			8'o16, 8'o17: begin              // the port status
				dw1 <= statw;
				dw2 <= {4'd0, mc_n, 8'd10};  // CURMLT, MAXMLT
				dw3 <= 16'd32;               // MAXCTR
				if (pcb0[0])                 // and clear it
					{s_merr, s_cerr, s_tmot, s_rrng, s_trng} <= 5'd0;
				lk <= 4'd3; st <= S_PCW;
			end
			8'o22, 8'o23: begin              // the system ID parameters
				if (pcb1[0] || pcb2[15:2] != 14'd0 || dma_rdat[0] ||
				    dma_rdat < 16'd28 || dma_rdat > 16'd100)
					st <= S_ERR;
				else begin
					mv_ma <= udbb;
					mv_base <= SIDB; mv_p <= 12'd0;
					mv_n <= {dma_rdat[10:0], 1'b0};
					mv_flen <= 12'hFFF;
					mret <= S_OKM;
					st <= pcb0[0] ? S_M2B : S_B2M;
				end
			end
			8'o24: begin                     // read the load server address
				dw1 <= lsa[15:0]; dw2 <= lsa[31:16]; dw3 <= lsa[47:32];
				lk <= 4'd3; st <= S_PCW;
			end
			8'o25: begin                     // write it
				lsa <= {dma_rdat, pcb2, pcb1};
				st <= S_OK;
			end
			8'o20: st <= (pcb1[0] || pcb2[7:2] != 6'd0) ? S_ERR : S_SW0;
			// load and start microaddress, load internal memory, and codes
			// not defined: function errors
			default: st <= S_ERR;
			endcase
		end

		// dw1.. (lk words) to the PCB from its second word
		S_PCW:  dma(2'b10, pcbb + 18'd2, dw1, S_PCW1);
		S_PCW1: if (dma_err) st <= S_ERRT;
		        else if (lk == 4'd1) st <= S_OK;
		        else dma(2'b10, pcbb + 18'd4, dw2, S_PCW2);
		S_PCW2: if (dma_err) st <= S_ERRT;
		        else if (lk == 4'd2) st <= S_OK;
		        else dma(2'b10, pcbb + 18'd6, dw3, S_PCW3);
		S_PCW3: st <= dma_err ? S_ERRT : S_OK;

		// dump internal memory: the UDB's four words (length, host address,
		// internal address), and if they ask for one word, zero
		S_SW0: dma(2'b00, udbb, 16'd0, S_SW1);
		S_SW1: if (dma_err) st <= S_ERRT; else begin
			dw0 <= dma_rdat; dma(2'b00, udbb + 18'd2, 16'd0, S_SW2);
		end
		S_SW2: if (dma_err) st <= S_ERRT; else begin
			dw1 <= dma_rdat; dma(2'b00, udbb + 18'd4, 16'd0, S_SW3);
		end
		S_SW3: if (dma_err) st <= S_ERRT; else begin
			dw2 <= dma_rdat; dma(2'b00, udbb + 18'd6, 16'd0, S_SW4);
		end
		S_SW4: if (dma_err) st <= S_ERRT;
		       else if (dw0 != 16'd2 || dw1[0] || dw2[15:2] != 14'd0 ||
		                dma_rdat[0]) st <= S_ERR;
		       else dma(2'b10, {dw2[1:0], dw1}, 16'd0, S_PCW3);

		// the multicast list written into the other copy: every address
		// a multicast one (LA<00> = 1), or the list stays as it was
		S_MCW: begin
			if (mv_err) st <= S_ERRT;
			else begin
				fe <= 4'd0;
				st <= S_MCK;
			end
		end
		S_MCK: begin
			if (fe == pcb2[11:8]) begin
				mc_sel <= ~mc_sel;
				mc_n <= pcb2[11:8];
				st <= S_OK;
			end else begin
				a_ad <= mcbo + {8'd0, fe} * 12'd6;
				st <= S_MCK1;
			end
		end
		S_MCK1: st <= S_MCK2;                // the buffer's read
		S_MCK2: begin
			if (!a_rd[0]) st <= S_ERR;
			else begin
				fe <= fe + 4'd1;
				st <= S_MCK;
			end
		end

		// write ring format: the UDB's six words, checked, then taken
		S_WR0: begin lk <= 4'd0; dma(2'b00, udbb, 16'd0, S_WR1); end
		S_WR1: if (dma_err) st <= S_ERRT; else begin
			case (lk)
			4'd0: u0 <= dma_rdat;
			4'd1: u1 <= dma_rdat;
			4'd2: u2 <= dma_rdat;
			4'd3: u3 <= dma_rdat;
			4'd4: u4 <= dma_rdat;
			default: u5 <= dma_rdat;
			endcase
			if (lk == 4'd5) st <= S_WRF;
			else begin
				lk <= lk + 4'd1;
				dma(2'b00, udbb + {13'd0, lk + 4'd1, 1'b0}, 16'd0, S_WR1);
			end
		end
		S_WRF: begin
			if (u0[0] || u1[7:2] != 6'd0 || u3[0] || u4[7:2] != 6'd0 ||
			    u5 == 16'd1)
				st <= S_ERR;
			else begin
				tdrb <= {u1[1:0], u0}; telen <= u1[15:8]; trlen <= u2;
				rdrb <= {u4[1:0], u3}; relen <= u4[15:8]; rrlen <= u5;
				txi <= 16'd0; rxi <= 16'd0;
				txda <= {u1[1:0], u0}; rxda <= {u4[1:0], u3};
				st <= S_OK;
			end
		end

		// read ring format
		S_RR0: begin lk <= 4'd0; st <= S_RR1; end
		S_RR1: if (lk != 4'd0 && dma_err) st <= S_ERRT;
		       else if (lk == 4'd6) st <= S_OK;
		       else begin
			lk <= lk + 4'd1;
			dma(2'b10, udbb + {13'd0, lk, 1'b0},
			    (lk == 4'd0) ? tdrb[15:0] :
			    (lk == 4'd1) ? {telen, 6'd0, tdrb[17:16]} :
			    (lk == 4'd2) ? trlen :
			    (lk == 4'd3) ? rdrb[15:0] :
			    (lk == 4'd4) ? {relen, 6'd0, rdrb[17:16]} : rrlen, S_RR1);
		end

		// the counters: cn words (UG figure 4-16), then cleared for 13
		S_CT0: if (ck == cn) begin
			if (pcb0[0]) begin               // read and clear
				sec_t <= 32'd0;
				c_secs <= 16'd0; c_rxe <= 16'd0; c_lostl <= 16'd0;
				c_txa <= 16'd0;
				c_rxp <= 32'd0; c_rxm <= 32'd0; c_rxb <= 32'd0;
				c_rxmb <= 32'd0; c_txp <= 32'd0; c_txm <= 32'd0;
				c_txb <= 32'd0; c_txmb <= 32'd0;
				c_rxcrc <= 1'b0; c_txrtry <= 1'b0; c_txmlen <= 1'b0;
			end
			st <= S_OK;
		end else
			dma(2'b10, udbb + {12'd0, ck[4:0], 1'b0}, ctr_w, S_CT1);
		S_CT1: if (dma_err) st <= S_ERRT;
		else begin
			ck <= ck + 6'd1;
			st <= S_CT0;
		end

		// ---------------------------------------------------- movers
		// memory -> buffer: mv_n bytes from mv_ma to mv_base + mv_p
		S_M2B: if (mv_n == 12'd0 || mv_err) st <= mret;
		       else dma(2'b00, {mv_ma[17:1], 1'b0}, 16'd0, S_M2B1);
		S_M2B1: if (dma_err) begin
			mv_err <= 1'b1;
			st <= mret;
		end else begin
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
		S_B2M: if (mv_n == 12'd0 || mv_err) st <= mret; else begin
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
			if (dma_err) mv_err <= 1'b1;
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

		// our address as the packet's source (bytes 6-11)
		S_SRC: if (lk == 4'd6) st <= mret; else begin
			a_we <= 1'b1;
			a_ad <= TXB + 12'd6 + {8'd0, lk};
			a_wd <= phys[{lk[2:0], 3'b000} +: 8];
			lk <= lk + 4'd1;
		end

		// the filter: is the packet at mv_base for us? fmatch: taken in;
		// fmine: one of our addresses (MTCH), promiscuous or not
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
			fmine  <= (m_enal && dst[0]) || d_phys || d_bcst;
			fmatch <= m_prom || (m_enal && dst[0]) || d_phys || d_bcst;
			fphys  <= d_phys;
			fphbc  <= d_phys || d_bcst;
			fk <= 3'd0; fe <= 4'd0; fm_e <= 1'b1;
			fa <= mcb; a_ad <= mcb;
			st <= (mc_n == 4'd0) ? mret : S_FLTV;
		end
		S_FLTV: st <= S_FLT3;
		S_FLT3: begin
			if (fk == 3'd5) begin
				if (fm_e && a_rd == dst[47:40]) begin
					fmatch <= 1'b1;
					fmine <= 1'b1;
				end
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

		// ---------------------------------------------------- receive buffers
		// acquire the current receive entry's buffer, if the DEUNA owns it
		// (status, length, address: UG 4.9.4); then back to aret
		S_A0: if (rrlen == 16'd0) begin
			rx_poll <= 1'b0;
			st <= aret;
		end else dma(2'b00, rxda + 18'd4, 16'd0, S_A1);
		S_A1: if (dma_err) begin
			ring_timeout;
			st <= aret;
		end else if (!dma_rdat[15]) begin    // not owned: wait for PDMD
			rx_poll <= 1'b0;
			st <= aret;
		end else if (dma_rdat[7:2] != 6'd0) begin
			s_rrng <= 1'b1;                  // a ring error
			ev_int <= I_SERI;
			rx_poll <= 1'b0;
			st <= aret;
		end else begin
			aw2 <= dma_rdat;
			dma(2'b00, rxda, 16'd0, S_A2);
		end
		S_A2: if (dma_err) begin
			ring_timeout;
			st <= aret;
		end else begin
			aw0 <= dma_rdat;
			dma(2'b00, rxda + 18'd2, 16'd0, S_A3);
		end
		S_A3: begin
			if (dma_err)
				ring_timeout;
			else if (aw0[0] || dma_rdat[0]) begin
				s_rrng <= 1'b1;              // SLEN or SEGB odd
				ev_int <= I_SERI;
				rx_poll <= 1'b0;
			end else begin
				rx_acq <= 1'b1;
				rx_poll <= 1'b0;
				rx_slen <= aw0;
				rx_segb <= {aw2[1:0], dma_rdat};
				rx_w2lo <= aw2[7:0];
			end
			st <= aret;
		end

		// ---------------------------------------------------- transmit
		// polling the transmit ring (UG 4.9.4.2)
		S_T0: if (trlen == 16'd0) begin
			tx_poll <= 1'b0;
			if (tx_any) ev_int <= I_TXI;
			tx_any <= 1'b0;
			st <= S_IDLE;
		end else dma(2'b00, txda + 18'd4, 16'd0, S_T1);
		S_T1: if (dma_err) begin
			ring_timeout;
			st <= S_IDLE;
		end else if (!dma_rdat[15]) begin    // not owned: polling stops
			tx_poll <= 1'b0;
			if (tx_any) ev_int <= I_TXI;
			tx_any <= 1'b0;
			st <= S_IDLE;
		end else if (dma_rdat[7:2] != 6'd0) begin
			s_trng <= 1'b1;                  // a ring error
			ev_int <= I_SERI;
			tx_poll <= 1'b0;
			st <= S_IDLE;
		end else begin
			dw2 <= dma_rdat;
			dma(2'b00, txda, 16'd0, S_T2);
		end
		S_T2: if (dma_err) begin
			ring_timeout;
			st <= S_IDLE;
		end else begin
			dw0 <= dma_rdat;
			dma(2'b00, txda + 18'd2, 16'd0, S_T3);
		end
		S_T3: if (dma_err) begin
			ring_timeout;
			st <= S_IDLE;
		end else begin
			dw1 <= dma_rdat;
			t_mtch <= 1'b0;
			t_sent <= 1'b0;
			if (!dw2[9]) begin               // owned, not a packet's start:
				dw3 <= 16'h8000;             // BUFL, given back
				st <= S_TW3;
			end else begin                   // STP: a packet
				flen <= 12'd0;
				t_bufl <= 1'b0; t_ubto <= 1'b0; t_big <= 1'b0;
				st <= S_TC;
			end
		end
		// the segment into the buffer, as much as fits
		S_TC: begin
			if (dw0 > {4'd0, troom}) t_big <= 1'b1;
			mv_ma <= {dw2[1:0], dw1};
			mv_base <= TXB;
			mv_p <= flen;
			mv_n <= (dw0 > {4'd0, troom}) ? troom : dw0[11:0];
			mv_err <= 1'b0;
			mret <= S_TC1;
			st <= S_M2B;
		end
		S_TC1: begin
			flen <= mv_p;
			if (mv_err) t_ubto <= 1'b1;
			if (dw2[8])                      // ENP: the whole packet
				st <= S_TE;
			else                             // chaining: the next entry
				dma(2'b00, tx_nx + 18'd4, 16'd0, S_TL1);
		end
		S_TL1: if (dma_err) begin
			ring_timeout;
			st <= S_IDLE;
		end else if (dma_rdat[15] && !dma_rdat[9] && dma_rdat[7:2] == 6'd0) begin
			nw2 <= dma_rdat;
			dma(2'b00, tx_nx, 16'd0, S_TL2);
		end else begin
			// the next one not owned, or a packet's start: BUFL in the
			// last entry owned, and polling goes on from the next
			dw3 <= {1'b1, t_ubto, 14'd0};
			st <= S_TW3;
		end
		S_TL2: if (dma_err) begin
			ring_timeout;
			st <= S_IDLE;
		end else begin
			nw0 <= dma_rdat;
			dma(2'b00, tx_nx + 18'd2, 16'd0, S_TL3);
		end
		S_TL3: if (dma_err) begin
			ring_timeout;
			st <= S_IDLE;
		end else begin
			nw1 <= dma_rdat;                 // given back, no status
			dma(2'b10, txda + 18'd4, {1'b0, dw2[14:0]}, S_TL4);
		end
		S_TL4: begin
			txi  <= tx_wrap ? 16'd0 : txi + 16'd1;
			txda <= tx_nx;
			dw0 <= nw0; dw1 <= nw1; dw2 <= nw2;
			tx_any <= 1'b1;
			st <= S_TC;
		end
		// the packet: lengths (UG table 4-29), padding, source, sending
		S_TE: begin
			if (t_big ||
			    (m_tpad && !m_dtcr && flen < 12'd14) ||
			    (!m_tpad && !m_dtcr && flen < 12'd60) ||
			    (!m_tpad && m_dtcr && flen < 12'd64) ||
			    (m_tpad && m_dtcr && flen < 12'd18))
				t_bufl <= 1'b1;
			mv_base <= TXB;
			mv_p <= flen;
			st <= S_TE1;
		end
		S_TE1: begin
			if (t_bufl || t_ubto) begin
				dw3 <= {t_bufl, t_ubto, 14'd0};
				if (t_big) begin             // too long: counted as aborted
					c_txa <= inc16(c_txa);
					c_txmlen <= 1'b1;
				end
				st <= S_TW3;
			end else begin
				mret <= S_TE2;
				st <= (m_tpad && !m_dtcr) ? S_PAD : S_TE2;
			end
		end
		S_TE2: begin
			flen <= mv_p;
			lk <= 4'd0;
			mret <= S_TE2B;                  // the source, then the filter
			st <= S_SRC;
		end
		S_TE2B: begin
			mv_base <= TXB;
			mret <= S_TE3;
			st <= S_FLT;
		end
		S_TE3: begin
			t_mtch <= fmine;
			if (m_loop) begin                // looped back inside: not sent
				dw3 <= 16'd0;
				t_sent <= 1'b1;
				st <= S_TW3;
			end else if (m_dtcr) begin
				mv_p <= 12'd0;
				crc  <= 32'hFFFFFFFF;
				a_ad <= TXB;
				st <= S_CK0;
			end else begin
				tx_len <= flen;
				tx_req <= 1'b1;
				st <= S_TPW;
			end
		end
		// the driver's own CRC (DTCR): a packet with a wrong one goes out on
		// the wire and no station takes it, so it is not handed over
		S_CK0: st <= S_CK1;                  // the buffer's read
		S_CK1: begin
			crc  <= crc8(crc, a_rd);
			mv_p <= mv_p + 12'd1;
			a_ad <= TXB + mv_p + 12'd1;
			st <= (mv_p + 12'd1 == flen) ? S_CK2 : S_CK0;
		end
		S_CK2: begin
			tx_len <= flen - 12'd4;
			tx_req <= (crc == CRC_OK);
			st <= S_TPW;
		end
		S_TPW: if (tx_ack || !tx_req) begin
			tx_req <= 1'b0;
			if (tx_req && tx_fail) begin     // RTRY
				dw3 <= 16'h0400;
				c_txa <= inc16(c_txa);
				c_txrtry <= 1'b1;
			end else begin
				dw3 <= 16'd0;
				t_sent <= 1'b1;
				c_txp <= add32(c_txp, 32'd1);
				c_txb <= add32(c_txb, {20'd0, tdata});
				if (dst[0]) begin
					c_txm <= add32(c_txm, 32'd1);
					c_txmb <= add32(c_txmb, {20'd0, tdata});
				end
			end
			st <= S_TW3;
		end
		// the status (the last entry of the packet), then the entry given
		// back: ERRS, MTCH; MORE, ONE, DEF never on this wire
		S_TW3: dma(2'b10, txda + 18'd6, dw3, S_TW2);
		S_TW2: if (dma_err) begin
			ring_timeout;
			st <= S_IDLE;
		end else
			dma(2'b10, txda + 18'd4,
			    {1'b0, |{dw3[15:14], dw3[12:10]}, t_mtch, 3'b000,
			     dw2[9:0]}, S_TN);
		S_TN: if (dma_err) begin
			ring_timeout;
			st <= S_IDLE;
		end else begin
			txi  <= tx_wrap ? 16'd0 : txi + 16'd1;
			txda <= tx_nx;
			tx_any <= 1'b1;
			// what it sends to itself comes back: always with LOOP, and
			// over the wire with HDPX clear (with CRC set, UG table 4-22)
			if (t_sent && fmatch && (m_loop || !m_hdpx)) begin
				t_sent <= 1'b0;
				r_self <= 1'b1;
				rbase <= TXB;
				r_crc <= !m_dtcr;
				r_crcerr <= !m_loop;
				tret <= S_T0;
				st <= S_R2;
			end else                         // a command first, or one
				st <= (cmd_req || q_n != 4'd0) ? S_IDLE : S_T0;  // that waits
		end

		// ---------------------------------------------------- receive
		// a packet on the frame port (rx_len bytes at RXB)
		S_R0: begin
			r_self <= 1'b0;
			rbase <= RXB;
			r_crc <= 1'b1;
			r_crcerr <= 1'b0;
			flen <= rx_len;
			// (LOOP: the DEUNA is not on the wire)
			if (!(r_dg || r_mnt) || m_loop || rx_len < 12'd14 ||
			    rx_len > 12'd1514)
				st <= S_RZ;                  // not taken
			else begin
				mv_base <= RXB;
				mret <= S_R1;
				st <= S_FLT;
			end
		end
		S_R1: begin                          // a maintenance message?
			mnt_rx <= 1'b1;
			fa <= RXB + 12'd12;
			mk <= 3'd0;
			mret <= S_MP3;
			st <= (r_mnt && fphbc) ? S_MP : S_RD;
		end
		S_RD: if (!r_dg || !fmatch) st <= S_RZ;   // not for us
		else begin
			mv_base <= RXB;
			mv_p <= flen;
			mret <= S_R2;
			st <= S_PAD;                     // the wire's 60 bytes
		end
		S_R2: begin
			if (!r_self) flen <= mv_p;
			if (!rx_acq) begin               // a buffer, if there is one now
				aret <= S_R3;
				st <= S_A0;
			end else
				st <= S_R3;
		end
		S_R3: if (rx_acq && q_n == 4'd0)
			st <= S_RIN;
		else if (q_n != QMAX) begin          // it waits in the DEUNA
			fa    <= rbase;
			mv_ma <= {3'd0, q_in};
			mv_n  <= flen;
			mret  <= S_Q0;
			st    <= S_CP;
		end else if (rx_acq && !r_self)      // a buffer for the first that
			st <= S_IDLE;                    // waits; then this one again
		else begin                           // lost: no buffer, no room
			c_lostl <= inc16(c_lostl);
			if (rcbi_arm) begin
				ev_int <= I_RCBI;
				rcbi_arm <= 1'b0;
			end
			st <= S_RZ;
		end
		// what there is to know of one that waits, after it
		S_Q0: begin
			a_we <= 1'b1;
			a_ad <= q_in + QI;
			a_wd <= flen[7:0];
			st <= S_Q1;
		end
		S_Q1: begin
			a_we <= 1'b1;
			a_ad <= q_in + QI + 15'd1;
			a_wd <= {1'b0, dst[0], r_crcerr, r_crc, flen[11:8]};
			q_in <= (q_in == QL) ? QB : q_in + QSZ;
			q_n  <= q_n + 4'd1;
			st <= S_RZ;
		end
		S_Q2: begin a_ad <= q_out + QI; st <= S_Q3; end
		S_Q3: begin a_ad <= q_out + QI + 15'd1; st <= S_Q4; end
		S_Q4: begin flen[7:0] <= a_rd; st <= S_Q5; end
		S_Q5: begin
			{dst[0], r_crcerr, r_crc, flen[11:8]} <= a_rd[6:0];
			rbase <= q_out;
			r_q <= 1'b1;
			st <= S_RIN;
		end
		// the packet at rbase, flen bytes, into the ring
		S_RIN: begin
			mv_flen <= flen;
			rtot <= flen + (r_crc ? 12'd4 : 12'd0);
			mv_p <= 12'd0;
			crc <= 32'hFFFFFFFF;
			rfirst <= 1'b1;
			r_bufl <= 1'b0; r_ubto <= 1'b0; r_nchn <= 1'b0;
			st <= S_RW;
		end
		// into the current buffer, as much as it takes
		S_RW: begin
			mv_ma <= rx_segb;
			mv_n <= rseg;
			mv_base <= rbase;
			mv_err <= 1'b0;
			mret <= S_RW1;
			st <= S_B2M;
		end
		S_RW1: begin
			if (mv_err) r_ubto <= 1'b1;
			if (mv_p == rtot) begin          // all of it
				// (with the driver's CRC, looped: is it the right one?)
				if (!r_crc && crc != CRC_OK) r_crcerr <= 1'b1;
				st <= S_RF;
			end else if (m_drdc) begin       // no chaining: truncated
				r_nchn <= 1'b1;
				st <= S_RF;
			end else                         // chaining: the next buffer?
				dma(2'b00, rx_nx + 18'd4, 16'd0, S_RL1);
		end
		S_RL1: if (dma_err) begin
			ring_timeout;
			r_bufl <= 1'b1;
			st <= S_RF;
		end else if (!dma_rdat[15] || dma_rdat[7:2] != 6'd0) begin
			r_bufl <= 1'b1;                  // not owned: truncated
			st <= S_RF;
		end else begin
			nw2 <= dma_rdat;
			dma(2'b00, rx_nx, 16'd0, S_RL2);
		end
		S_RL2: if (dma_err) begin
			ring_timeout;
			r_bufl <= 1'b1;
			st <= S_RF;
		end else begin
			nw0 <= dma_rdat;
			dma(2'b00, rx_nx + 18'd2, 16'd0, S_RL3);
		end
		S_RL3: if (dma_err || nw0[0] || dma_rdat[0]) begin
			if (dma_err) ring_timeout;
			else begin
				s_rrng <= 1'b1;
				ev_int <= I_SERI;
			end
			r_bufl <= 1'b1;
			st <= S_RF;
		end else begin
			// the next buffer is acquired: this one given back, no status
			nw1 <= dma_rdat;
			dma(2'b10, rxda + 18'd4, {6'd0, rfirst, 1'b0, rx_w2lo}, S_RL4);
		end
		S_RL4: begin
			rxi  <= rx_wrap ? 16'd0 : rxi + 16'd1;
			rxda <= rx_nx;
			rx_slen <= nw0;
			rx_segb <= {nw2[1:0], nw1};
			rx_w2lo <= nw2[7:0];
			rfirst <= 1'b0;
			st <= S_RW;
		end
		// the status in the entry with ENP: the length placed (with the
		// CRC), then the entry given back
		S_RF: dma(2'b10, rxda + 18'd6,
		          {r_bufl, r_ubto, r_nchn, 1'b0, mv_p}, S_RF1);
		S_RF1: if (dma_err) begin
			ring_timeout;
			st <= S_RZ;
		end else
			dma(2'b10, rxda + 18'd4,
			    {1'b0, r_bufl | r_ubto | r_crcerr, 2'b00, r_crcerr, 1'b0,
			     rfirst, 1'b1, rx_w2lo}, S_RF2);
		S_RF2: if (dma_err) begin
			ring_timeout;
			st <= S_RZ;
		end else begin
			ev_int <= I_RXI;
			rx_acq <= 1'b0;
			rx_poll <= 1'b1;                 // the next buffer
			rxi  <= rx_wrap ? 16'd0 : rxi + 16'd1;
			rxda <= rx_nx;
			if (r_bufl || r_nchn)
				c_lostl <= inc16(c_lostl);   // truncated
			if (r_crcerr) begin
				c_rxe <= inc16(c_rxe);
				c_rxcrc <= 1'b1;
			end else if (!r_bufl && !r_nchn && !r_ubto) begin
				c_rxp <= add32(c_rxp, 32'd1);
				c_rxb <= add32(c_rxb, {20'd0, rdata});
				if (dst[0]) begin
					c_rxm <= add32(c_rxm, 32'd1);
					c_rxmb <= add32(c_rxmb, {20'd0, rdata});
				end
			end
			st <= S_RZ;
		end
		// done with it: back to the transmit side, or the frame port's
		// packet taken
		S_RZ: if (r_q) begin
			r_q <= 1'b0;
			q_out <= (q_out == QL) ? QB : q_out + QSZ;
			q_n  <= q_n - 4'd1;
			st <= S_IDLE;
		end else if (r_self) begin
			r_self <= 1'b0;
			st <= (cmd_req || q_n != 4'd0) ? S_IDLE : tret;
		end else begin
			rx_ack <= 1'b1;
			st <= S_RXW;
		end
		S_RXW: if (!rx_req) st <= S_IDLE;

		// ---------------------------------------------------- maintenance
		// mv_n bytes of the buffer from fa to mv_ma, then mret
		S_CP: if (mv_n == 12'd0) st <= mret; else begin
			a_ad <= fa;
			st <= S_CP1;
		end
		S_CP1: st <= S_CP2;
		S_CP2: begin
			a_we <= 1'b1;
			a_ad <= mv_ma[14:0];
			a_wd <= a_rd;
			fa <= fa + 12'd1;
			mv_ma <= mv_ma + 18'd1;
			mv_n <= mv_n - 12'd1;
			st <= S_CP;
		end
		// six bytes from fa into nw0, nw1, nw2, then mret
		S_MP: begin a_ad <= fa; st <= S_MP1; end
		S_MP1: st <= S_MP2;
		S_MP2: begin
			{nw2, nw1, nw0} <= {a_rd, nw2, nw1, nw0[15:8]};
			fa <= fa + 12'd1;
			mk <= mk + 3'd1;
			st <= (mk == 3'd5) ? mret : S_MP;
		end
		// the type, and the next four bytes: a loop message's skip count,
		// with its function that many bytes after it; or a remote console
		// message's character count and code
		S_MP3: begin
			aw0 <= nw1;
			mk <= 3'd0;
			if (nw0 == 16'h0090 && nw1 <= {4'd0, flen} - 16'd24 &&
			    flen >= 12'd24) begin
				fa <= RXB + 12'd16 + nw1[11:0];
				mret <= S_MP4;
				st <= S_MP;
			end else                         // (code 5: request ID)
				st <= (nw0 == 16'h0260 && nw2[7:0] == 8'd5 && fphys) ?
				      S_MI0 : S_RD;
		end
		S_MP4: if (nw0 != 16'd2 || nw1[0]) st <= S_RD;   // Reply, or no
		else begin                           // physical address: a datagram
			fa <= RXB;                       // Forward: the message ...
			mv_ma <= {3'd0, TXB};
			mv_n <= flen;
			mret <= S_ML1;
			st <= S_CP;
		end
		S_ML1: begin                         // ... to its forward address
			fa <= RXB + 12'd18 + aw0[11:0];
			mv_ma <= {3'd0, TXB};
			mv_n <= 12'd6;
			mret <= S_ML2;
			st <= S_CP;
		end
		S_ML2: begin                         // 8 more to skip
			aw0 <= aw0 + 16'd8;
			st <= S_ML3;
			mk <= 3'd0;
		end
		S_ML3: begin
			a_we <= 1'b1;
			a_ad <= TXB + 12'd14 + {9'd0, mk};
			a_wd <= mk[0] ? aw0[15:8] : aw0[7:0];
			mk <= mk + 3'd1;
			mv_p <= flen;
			if (mk[0]) st <= S_MS;
		end
		// the system ID message: the parameters from TYPE on, CCOUNT and
		// four bytes more, then zeros up to the least a packet has
		S_MI0: begin a_ad <= SIDB + 12'd24; st <= S_MI1; end
		S_MI1: st <= S_MI2;
		S_MI2: begin
			fa <= SIDB + 12'd22;
			mv_ma <= {3'd0, TXB + 12'd12};
			mv_n <= ((a_rd > 8'd174) ? 12'd174 : {4'd0, a_rd}) + 12'd4;
			mv_p <= ((a_rd > 8'd174) ? 12'd174 : {4'd0, a_rd}) + 12'd16;
			mret <= S_MI3;
			st <= S_CP;
		end
		S_MI3: begin                         // to the one that asked ...
			fa <= RXB + 12'd6;
			mv_ma <= {3'd0, TXB};
			mv_n <= 12'd6;
			mk <= 3'd0;
			mret <= S_MI4;
			st <= mnt_rx ? S_CP : S_MI5;
		end
		S_MI4: begin                         // ... with its receipt number
			fa <= RXB + 12'd18;
			mv_ma <= {3'd0, TXB + 12'd18};
			mv_n <= 12'd2;
			mret <= S_MS;
			st <= S_CP;
		end
		S_MI5: begin                         // or to AB-00-00-02-00-00
			a_we <= 1'b1;
			a_ad <= TXB + {9'd0, mk};
			a_wd <= (mk == 3'd0) ? 8'hAB : (mk == 3'd3) ? 8'h02 : 8'h00;
			mk <= mk + 3'd1;
			if (mk == 3'd5) st <= S_MS;
		end
		// sent: mv_p bytes, 60 at least, from us
		S_MS: begin
			mv_base <= TXB;
			mret <= S_MS1;
			st <= S_PAD;
		end
		S_MS1: begin
			tx_len <= mv_p;
			lk <= 4'd0;
			mret <= S_MS2;
			st <= S_SRC;
		end
		S_MS2: begin
			tx_req <= 1'b1;
			st <= S_MS3;
		end
		S_MS3: if (tx_ack) begin
			tx_req <= 1'b0;
			r_self <= 1'b0;
			st <= mnt_rx ? S_RZ : S_IDLE;
		end
		default: st <= S_IDLE;
		endcase
	end

endmodule

`default_nettype wire
