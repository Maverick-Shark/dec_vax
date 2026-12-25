//============================================================================
//  vt_term.v - on-screen text terminal (subset of a VT100) for the VAX console.
//
//  Screen: 80 x 30 characters, 8x16 font, 640x480 @ 59.5 Hz (25 MHz pixel
//  clock from the 50 MHz system clock), 3 phosphor colours.
//
//  Supported: printable ASCII and Latin-1, CR, LF/VT/FF, BS, TAB, BEL,
//  SO/SI, autowrap (VT100 style), scrolling,
//  ESC [ n A/B/C/D, ESC [ r;c H/f, ESC [ n J, ESC [ n K, ESC [ n;n m (bold,
//  reverse), ESC D/E/M/7/8/c, ESC ( 0 / ESC ( B (DEC Special Graphics),
//  CSI also as 8-bit 9Bh; the scrolling region (DECSTBM, ESC [ t;b r),
//  origin mode (DECOM, ESC [ ? 6 h/l), autowrap on or off (DECAWM, ESC [ ? 7
//  h/l), tab stops (HTS ESC H, TBC ESC [ g and ESC [ 3 g), the cursor key
//  and keypad application modes (DECCKM ESC [ ? 1 h/l, DECKPAM ESC =,
//  DECKPNM ESC >: they go out on cur_app and kp_app, to the keyboard), and,
//  from the VT102, insert and delete line (ESC [ n L, ESC [ n M). Reports,
//  as a VT100 sends them back on the line to the computer (ans_data/
//  ans_valid, taken with ans_take): device attributes for ESC [ c, ESC [ 0 c
//  and ESC Z - "ESC [ ? 1 ; 0 c", a VT100 without options, which is how
//  VMS's SET TERMINAL/INQUIRE at login learns the terminal type - status
//  for ESC [ 5 n (ESC [ 0 n) and the cursor position for ESC [ 6 n (ESC [
//  row ; col R, the row counted from the region's top in origin mode). Not:
//  insert and delete character, double width and height lines, 132 columns,
//  smooth scroll, reverse screen, LNM and insert mode.
//
//  Movements as DEC's VT100 makes them (VT100 User Guide, EK-VT100-UG):
//  ESC [ A and ESC [ B stop at the region's margin when the cursor starts
//  inside the region, at the screen's edge otherwise; LF, IND and NEL
//  scroll the region when the cursor is on its bottom line, RI when it is
//  on its top line, and do nothing else at the screen's edge; in origin
//  mode ESC [ r;c H counts from the region's top and stays inside it.
//
//  All of that is a program, vtfw.s: it runs on the T-11 of the disk
//  controller (vax_uda.v), in the register set the UDA50's firmware leaves
//  free, and only when that has nothing to do. Here is its hardware, in the
//  program's I/O page (io_*):
//
//    100000-117777  the text RAM, 32 rows x 128 columns x 10 bits {bold,
//                   reverse, glyph}, a word each (written only)
//    120000 read    the next character, taken from the input FIFO: <15>
//                   there is none, and then <13> the last answer has not
//                   been taken yet; <14> rst was there: start again
//    120000 write   the cell the cursor is on: its address
//    120002         <0> cur_app, <1> kp_app
//    120004         the bell
//    120006         a character for the computer (an answer)
//    120100-120177  the row map: the RAM row of each screen row, as the
//                   address of its first cell. Scrolling a region, or
//                   inserting or deleting lines, turns part of the map round
//                   and clears the one row that comes in.
//
//  The program takes some 2 us for a character, 40 us for a line feed that
//  scrolls, and it waits while the disks need the processor: rx_ready says
//  when to hold the characters back.
//
//  Part of the MiSTer port of r-vax (VAX CPU in Verilog by Anders Magnusson).
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vt_term (
	input            clk,          // 50 MHz
	input            rst,          // clears the screen, homes the cursor
	input      [7:0] rx_data,
	input            rx_valid,
	input      [1:0] color,        // 0 green, 1 amber, 2/3 white
	output reg       rx_ready,     // the input FIFO has room
	output reg       bell,         // one clock pulse per BEL
	output reg [7:0] ans_data,     // reports for the computer (see above)
	output reg       ans_valid,
	input            ans_take,     // ans_data taken: the next one
	output reg       cur_app,      // DECCKM: cursor keys send ESC O x
	output reg       kp_app,       // DECKPAM: the keypad sends ESC O x

	// the program's accesses to its I/O page
	input     [14:1] io_adr,
	input            io_wr,        // one clock: written
	input            io_rd,        // one clock, the last one of a read
	input     [15:0] io_wdat,
	output    [15:0] io_rdat,      // of a register

	output           ce_pix,
	output reg       hs,
	output reg       vs,
	output reg       hblank,
	output reg       vblank,
	output reg [7:0] r,
	output reg [7:0] g,
	output reg [7:0] b
);

	wire       io_reg = io_adr[13];
	wire       io_ctl = io_wr && io_reg && !io_adr[6];

	// ------------------------------------------------------------ input FIFO
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] fifo [0:255];
	reg  [7:0] wp, rp;
	reg  [7:0] ch;                 // fifo[rp], a clock after rp
	reg        have;               // ... and it is a character
	reg        restart;            // rst: the program must start again
	wire [7:0] held = wp - rp;
	wire       take = io_rd && io_reg;

	initial begin
		wp = 8'd0;
		rp = 8'd0;
		have = 1'b0;
		restart = 1'b1;
		rx_ready = 1'b0;
	end

	always @(posedge clk) begin
		if (rx_valid)
			fifo[wp] <= rx_data;
		ch <= fifo[rp];
	end
	always @(posedge clk) begin
		// up to 192 characters: a sender told to stop has room for the
		// ones on their way
		rx_ready <= !restart && held < 8'd192;
		have <= wp != rp && !rst;
		if (rst) begin
			wp <= 8'd0;
			rp <= 8'd0;
			restart <= 1'b1;
		end else begin
			if (rx_valid && held != 8'd255)
				wp <= wp + 8'd1;
			if (take) begin
				restart <= 1'b0;
				if (!restart && have)
					rp <= rp + 8'd1;
			end
		end
	end

	assign io_rdat = restart ? 16'h4000 :
	                 have    ? { 8'd0, ch } : { 2'b10, ans_valid, 13'd0 };

	// ------------------------------------------------------------ text RAM
	(* ramstyle = "M10K, no_rw_check" *) reg [9:0] tram [0:4095];
	reg  [11:0] traddr;
	reg  [9:0]  tq;

	always @(posedge clk) begin
		if (io_wr && !io_reg)
			tram[io_adr[12:1]] <= io_wdat[9:0];
		tq <= tram[traddr];
	end

	// ------------------------------------ the row map, the cursor, the rest
	(* ramstyle = "MLAB, no_rw_check" *) reg [4:0] rmap [0:31];
	reg  [11:0] curs;

	initial begin : init
		integer i;
		for (i = 0; i < 32; i = i + 1)
			rmap[i] = i[4:0];
		curs = 12'd0;
		cur_app = 1'b0; kp_app = 1'b0;
		bell = 1'b0; ans_valid = 1'b0;
	end

	always @(posedge clk)
		if (io_wr && io_reg && io_adr[6])
			rmap[io_adr[5:1]] <= io_wdat[12:8];

	always @(posedge clk) begin
		bell <= io_ctl && io_adr[2:1] == 2'd2;
		if (io_ctl && io_adr[2:1] == 2'd0)
			curs <= io_wdat[12:1];
		if (io_ctl && io_adr[2:1] == 2'd1) begin
			cur_app <= io_wdat[0];
			kp_app  <= io_wdat[1];
		end
		if (io_ctl && io_adr[2:1] == 2'd3) begin
			ans_data  <= io_wdat[7:0];
			ans_valid <= 1'b1;
		end else if (ans_take || rst)
			ans_valid <= 1'b0;
	end

	// ------------------------------------------------------------ video
	// 800 x 525 total, active hc 8..647 (one character of prefetch at hc 0..7)
	reg        ce;
	reg  [9:0] hc, vc;
	reg  [5:0] frame;

	initial begin
		ce = 1'b0; hc = 10'd0; vc = 10'd0; frame = 6'd0;
	end

	assign ce_pix = ce;

	always @(posedge clk)
		ce <= ~ce;

	wire [4:0] trow = vc[8:4];
	wire [3:0] line = vc[3:0];
	wire       vact = (vc < 10'd480);

	reg  [1:0] attr_d;
	reg        cur_p1, cur_p2;
	wire [7:0] font_q;

	vt_font font (
		.clk  (clk),
		.addr ({tq[7:0], line}),
		.q    (font_q)
	);

	reg  [7:0] glyph_next, shreg;
	reg  [1:0] attr_next, attr_cur;
	reg        cur_next, cur_cell;

	always @(posedge clk) begin
		attr_d <= tq[9:8];
		cur_p1 <= traddr == curs && frame[4];
		cur_p2 <= cur_p1;

		if (ce) begin
			if (hc == 10'd799) begin
				hc <= 10'd0;
				if (vc == 10'd524)
					vc <= 10'd0;
				else
					vc <= vc + 10'd1;
				if (vc == 10'd479)
					frame <= frame + 6'd1;
			end else
				hc <= hc + 10'd1;

			// fetch the character of the cell that starts 8 pixels later
			if (hc[2:0] == 3'd0 && hc < 10'd640)
				traddr <= {rmap[trow], hc[9:3]};

			if (hc[2:0] == 3'd2) begin
				glyph_next <= font_q;
				attr_next  <= attr_d;
				cur_next   <= cur_p2;
			end

			// pixel output (registered)
			begin : pix
				reg de, px;
				de = vact && (hc >= 10'd8) && (hc < 10'd648);
				px = shreg[7] ^ attr_cur[0] ^ cur_cell;
				hblank <= ~((hc >= 10'd8) && (hc < 10'd648));
				vblank <= ~vact;
				hs     <= ~((hc >= 10'd664) && (hc < 10'd760));
				vs     <= ~((vc >= 10'd490) && (vc < 10'd492));
				if (de && px) begin
					case ({color, attr_cur[1]})
					3'b00_0: {r, g, b} <= 24'h20D040;
					3'b00_1: {r, g, b} <= 24'h90FFA0;
					3'b01_0: {r, g, b} <= 24'hE09000;
					3'b01_1: {r, g, b} <= 24'hFFC840;
					3'b10_0, 3'b11_0: {r, g, b} <= 24'hB8B8B8;
					default:          {r, g, b} <= 24'hFFFFFF;
					endcase
				end else
					{r, g, b} <= 24'h000000;
			end

			if (hc[2:0] == 3'd7) begin
				shreg    <= glyph_next;
				attr_cur <= attr_next;
				cur_cell <= cur_next;
			end else
				shreg <= {shreg[6:0], 1'b0};
		end
	end

endmodule

`default_nettype wire
