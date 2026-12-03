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
//  Text RAM: 32 rows x 128 columns x 10 bits {bold, reverse, glyph}. A row
//  map (rmap) gives the RAM row of each screen row: scrolling the region,
//  or inserting or deleting lines, rotates part of the map and clears the
//  one row that comes in.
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
	output           rx_ready,     // input FIFO has room (and reset is over)
	output reg       bell,         // one clock pulse per BEL
	output     [7:0] ans_data,     // reports for the computer (see above)
	output           ans_valid,
	input            ans_take,     // ans_data taken: the next one
	output           cur_app,      // DECCKM: cursor keys send ESC O x
	output           kp_app,       // DECKPAM: the keypad sends ESC O x

	output           ce_pix,
	output reg       hs,
	output reg       vs,
	output reg       hblank,
	output reg       vblank,
	output reg [7:0] r,
	output reg [7:0] g,
	output reg [7:0] b
);

	localparam [4:0] LAST_ROW = 5'd29;
	localparam [6:0] LAST_COL = 7'd79;

	// ------------------------------------------------------------ input FIFO
	// The CPU's characters arrive every 3.4 us with no way to hold them
	// back, while a full-screen clear keeps the terminal busy for 2400
	// clocks (14 characters' time). 64 entries cover several of those in a
	// row; 16 covered exactly one.
	reg  [7:0] fifo [0:63];
	reg  [5:0] wp, rp;
	wire       empty = (wp == rp);
	wire [7:0] ch    = fifo[rp];

	initial begin
		wp = 6'd0;
		rp = 6'd0;
	end

	// room for at least four more characters, and the screen clear is done
	assign rx_ready = !f_act && ml_n == 5'd0 && ((wp + 6'd4) != rp) && ((wp + 6'd3) != rp)
	                          && ((wp + 6'd2) != rp) && ((wp + 6'd1) != rp);

	always @(posedge clk)
		if (rst)
			wp <= 6'd0;
		else if (rx_valid && (wp + 6'd1 != rp)) begin
			fifo[wp] <= rx_data;
			wp <= wp + 6'd1;
		end

	// ------------------------------------------------------------ text RAM
	reg  [9:0]  tram [0:4095];
	reg         twe;
	reg  [11:0] twaddr;
	reg  [9:0]  twdata;
	reg  [11:0] traddr;
	reg  [9:0]  tq;

	always @(posedge clk) begin
		if (twe)
			tram[twaddr] <= twdata;
		tq <= tram[traddr];
	end

	// ------------------------------------------------------------ terminal state
	localparam [2:0] E_NORM = 3'd0, E_ESC = 3'd1, E_CSI = 3'd2,
	                 E_SCS0 = 3'd3, E_SCS1 = 3'd4, E_SKIP = 3'd5;

	reg  [2:0] esc;
	reg  [4:0] cur_r, sv_r;
	reg  [6:0] cur_c, sv_c;
	reg        wrap;
	reg  [4:0] rmap [0:31];        // screen row -> RAM row (30, 31: unused)
	reg  [4:0] stb, sbb;           // the scrolling region, rows stb..sbb
	reg        om, awm, ckm, kpam; // DECOM, DECAWM, DECCKM, DECKPAM
	reg [79:0] tabs;
	reg  [4:0] ml_n;               // lines still to insert or delete
	reg        ml_del;
	reg        a_bold, a_rev, sv_bold, sv_rev;
	reg        g0_gfx, g1_gfx, so;
	reg        sv_g0, sv_g1, sv_so;
	reg  [7:0] p0, p1;
	reg  [1:0] pidx;
	reg        cprv;               // CSI with a private marker or intermediate
	reg        cqm;                // ... and it was '?': a DEC private mode

	// reports waiting to go to the computer: a ring of 32 bytes, room for
	// the three device attribute reports VMS asks for in a row
	reg  [7:0] abuf [0:31];
	reg  [4:0] awp, arp;
	initial begin awp = 5'd0; arp = 5'd0; end
	wire [4:0] afree = arp - awp - 5'd1;
	assign ans_data  = abuf[arp];
	assign ans_valid = awp != arp;
	always @(posedge clk)
		if (rst)
			arp <= awp;                        // a reset drops what is left
		else if (ans_take && ans_valid)
			arp <= arp + 5'd1;

	// two decimal digits of 1..99 (the cursor position report)
	function [7:0] tens;
		input [7:0] v;
		tens = v >= 8'd90 ? "9" : v >= 8'd80 ? "8" : v >= 8'd70 ? "7" :
		       v >= 8'd60 ? "6" : v >= 8'd50 ? "5" : v >= 8'd40 ? "4" :
		       v >= 8'd30 ? "3" : v >= 8'd20 ? "2" : v >= 8'd10 ? "1" : "0";
	endfunction
	function [7:0] ones;
		input [7:0] v;
		ones = "0" + (v - (tens(v) - "0") * 8'd10);
	endfunction
	wire [7:0] rpos = {3'd0, cur_r} - (om ? {3'd0, stb} : 8'd0) + 8'd1;
	wire [7:0] cpos = {1'b0, cur_c} + 8'd1;

	reg        f_act;
	reg  [4:0] f_r, f_er;
	reg  [6:0] f_c, f_ec;

	localparam [79:0] TABS8 = 80'h01010101010101010100;   // every 8 columns

	initial begin : init
		integer i;
		esc = E_NORM;
		cur_r = 5'd0; cur_c = 7'd0; wrap = 1'b0;
		for (i = 0; i < 32; i = i + 1)
			rmap[i] = i[4:0];
		stb = 5'd0; sbb = LAST_ROW; om = 1'b0; awm = 1'b1; ckm = 1'b0; kpam = 1'b0;
		tabs = TABS8; ml_n = 5'd0; ml_del = 1'b0;
		a_bold = 1'b0; a_rev = 1'b0; g0_gfx = 1'b0; g1_gfx = 1'b0; so = 1'b0;
		f_act = 1'b0; twe = 1'b0; bell = 1'b0;
	end

	assign cur_app = ckm;
	assign kp_app  = kpam;

	// the next tab stop right of column c, or the last column
	function [6:0] next_tab;
		input [6:0]  c;
		input [79:0] ts;
		integer i;
		begin
			next_tab = LAST_COL;
			for (i = 79; i >= 0; i = i - 1)
				if (ts[i] && i > c)
					next_tab = i[6:0];
		end
	endfunction

	wire       gfx       = so ? g1_gfx : g0_gfx;
	wire       printable = (ch >= 8'h20 && ch <= 8'h7E) || (ch >= 8'hA0);
	wire [7:0] glyph     = (gfx && ch >= 8'h5F && ch <= 8'h7E) ? (ch - 8'h5F) : ch;
	wire [7:0] n0        = (p0 == 8'd0) ? 8'd1 : p0;
	wire [7:0] n1        = (p1 == 8'd0) ? 8'd1 : p1;

	// one SGR parameter applied to (bold, rev)
	function [1:0] sgr;
		input [7:0] p;
		input [1:0] br;
		begin
			case (p)
			8'd0:    sgr = 2'b00;
			8'd1:    sgr = {1'b1, br[0]};
			8'd22:   sgr = {1'b0, br[0]};
			8'd7:    sgr = {br[1], 1'b1};
			8'd27:   sgr = {br[1], 1'b0};
			default: sgr = br;
			endcase
		end
	endfunction

	wire [1:0] sgr_a = sgr(p0, {a_bold, a_rev});
	wire [1:0] sgr_b = (pidx != 2'd0) ? sgr(p1, sgr_a) : sgr_a;

	task fill;                       // clear (r0,c0)..(r1,c1), row-major
		input [4:0] r0;
		input [6:0] c0;
		input [4:0] r1;
		input [6:0] c1;
		begin
			f_act <= 1'b1;
			f_r <= r0; f_c <= c0; f_er <= r1; f_ec <= c1;
		end
	endtask

	task rot_up;                     // rows lo..hi up one: lo's RAM row goes to hi
		input [4:0] lo;
		input [4:0] hi;
		integer i;
		begin
			for (i = 0; i < 30; i = i + 1)
				if (i >= lo && i < hi)
					rmap[i] <= rmap[i + 1];
			rmap[hi] <= rmap[lo];
		end
	endtask

	task rot_dn;                     // rows lo..hi down one: hi's RAM row goes to lo
		input [4:0] lo;
		input [4:0] hi;
		integer i;
		begin
			for (i = 1; i < 30; i = i + 1)
				if (i > lo && i <= hi)
					rmap[i] <= rmap[i - 1];
			rmap[lo] <= rmap[hi];
		end
	endtask

	task lf;                         // index: cursor down, the region scrolls at its bottom
		begin
			wrap <= 1'b0;
			if (cur_r == sbb) begin
				rot_up(stb, sbb);
				fill(sbb, 7'd0, sbb, LAST_COL);
			end else if (cur_r != LAST_ROW)
				cur_r <= cur_r + 5'd1;
		end
	endtask

	task da;                         // device attributes: a VT100, no options
		if (afree >= 5'd7) begin
			abuf[awp]        <= 8'h1B; abuf[awp + 5'd1] <= "[";
			abuf[awp + 5'd2] <= "?";   abuf[awp + 5'd3] <= "1";
			abuf[awp + 5'd4] <= ";";   abuf[awp + 5'd5] <= "0";
			abuf[awp + 5'd6] <= "c";
			awp <= awp + 5'd7;
		end
	endtask

	task ri;                         // reverse index: cursor up, the region scrolls down at its top
		begin
			wrap <= 1'b0;
			if (cur_r == stb) begin
				rot_dn(stb, sbb);
				fill(stb, 7'd0, stb, LAST_COL);
			end else if (cur_r != 5'd0)
				cur_r <= cur_r - 5'd1;
		end
	endtask

	task dec_mode;                   // ESC [ ? n h / l
		input [7:0] n;
		input       v;
		case (n)
		8'd1: ckm <= v;
		8'd6: begin
			om <= v;
			cur_r <= v ? stb : 5'd0;
			cur_c <= 7'd0;
			wrap  <= 1'b0;
		end
		8'd7: awm <= v;                  // a pending wrap waits for it
		default: ;
		endcase
	endtask

	always @(posedge clk) begin : term
		reg pop;
		reg [8:0] t;
		reg [7:0] tt, bb;
		reg [4:0] lim;
		integer i;

		twe  <= 1'b0;
		bell <= 1'b0;
		pop  = 1'b0;

		if (rst) begin
			rp <= 6'd0;
			esc <= E_NORM;
			cur_r <= 5'd0; cur_c <= 7'd0; wrap <= 1'b0;
			for (i = 0; i < 32; i = i + 1)
				rmap[i] <= i[4:0];
			stb <= 5'd0; sbb <= LAST_ROW; om <= 1'b0; awm <= 1'b1;
			ckm <= 1'b0; kpam <= 1'b0; tabs <= TABS8; ml_n <= 5'd0;
			a_bold <= 1'b0; a_rev <= 1'b0; g0_gfx <= 1'b0; g1_gfx <= 1'b0; so <= 1'b0;
			sv_r <= 5'd0; sv_c <= 7'd0; sv_bold <= 1'b0; sv_rev <= 1'b0;
			sv_g0 <= 1'b0; sv_g1 <= 1'b0; sv_so <= 1'b0;
			fill(5'd0, 7'd0, LAST_ROW, LAST_COL);
		end else if (f_act) begin
			twe    <= 1'b1;
			twaddr <= {rmap[f_r], f_c};
			twdata <= {2'b00, 8'h20};
			if (f_r == f_er && f_c == f_ec)
				f_act <= 1'b0;
			else if (f_c == LAST_COL) begin
				f_c <= 7'd0;
				f_r <= f_r + 5'd1;
			end else
				f_c <= f_c + 7'd1;
		end else if (ml_n != 5'd0) begin
			// one line of an insert (down from the cursor's row) or a delete
			// (up to it) at a time; the row that comes in is cleared
			ml_n <= ml_n - 5'd1;
			if (ml_del) begin
				rot_up(cur_r, sbb);
				fill(sbb, 7'd0, sbb, LAST_COL);
			end else begin
				rot_dn(cur_r, sbb);
				fill(cur_r, 7'd0, cur_r, LAST_COL);
			end
		end else if (!empty) begin
			pop = 1'b1;
			case (esc)
			E_NORM:
				if (printable) begin
					if (wrap && awm) begin
						pop = 1'b0;               // wrap first, print on the next pass
						cur_c <= 7'd0;
						lf;
					end else begin
						twe    <= 1'b1;
						twaddr <= {rmap[cur_r], cur_c};
						twdata <= {a_bold, a_rev, glyph};
						if (cur_c == LAST_COL)
							wrap <= 1'b1;     // without DECAWM it only waits
						else
							cur_c <= cur_c + 7'd1;
					end
				end else begin
					case (ch)
					8'h07: bell <= 1'b1;
					8'h08: begin
						if (cur_c != 7'd0) cur_c <= cur_c - 7'd1;
						wrap <= 1'b0;
					end
					8'h09: begin
						cur_c <= next_tab(cur_c, tabs);
						wrap  <= 1'b0;
					end
					8'h0A, 8'h0B, 8'h0C: lf;
					8'h0D: begin cur_c <= 7'd0; wrap <= 1'b0; end
					8'h0E: so <= 1'b1;
					8'h0F: so <= 1'b0;
					8'h1B: esc <= E_ESC;
					8'h9B: begin esc <= E_CSI; p0 <= 8'd0; p1 <= 8'd0; pidx <= 2'd0; cprv <= 1'b0; cqm <= 1'b0; end
					default: ;
					endcase
				end

			E_ESC: begin
				esc <= E_NORM;
				case (ch)
				"[": begin esc <= E_CSI; p0 <= 8'd0; p1 <= 8'd0; pidx <= 2'd0; cprv <= 1'b0; cqm <= 1'b0; end
				"(": esc <= E_SCS0;
				")": esc <= E_SCS1;
				"#": esc <= E_SKIP;
				"D": lf;
				"E": begin cur_c <= 7'd0; lf; end
				"M": ri;
				"H": tabs[cur_c] <= 1'b1;          // HTS
				"=": kpam <= 1'b1;                 // DECKPAM
				">": kpam <= 1'b0;                 // DECKPNM
				"7": begin                         // DECSC: cursor, rendition, charsets
					sv_r <= cur_r; sv_c <= cur_c; sv_bold <= a_bold; sv_rev <= a_rev;
					sv_g0 <= g0_gfx; sv_g1 <= g1_gfx; sv_so <= so;
				end
				"8": begin                         // DECRC
					cur_r <= sv_r; cur_c <= sv_c; a_bold <= sv_bold; a_rev <= sv_rev;
					g0_gfx <= sv_g0; g1_gfx <= sv_g1; so <= sv_so; wrap <= 1'b0;
				end
				"Z": da;                           // DECID: as DA
				"c": begin                         // RIS
					cur_r <= 5'd0; cur_c <= 7'd0; wrap <= 1'b0;
					a_bold <= 1'b0; a_rev <= 1'b0; g0_gfx <= 1'b0; g1_gfx <= 1'b0; so <= 1'b0;
					stb <= 5'd0; sbb <= LAST_ROW; om <= 1'b0; awm <= 1'b1;
					ckm <= 1'b0; kpam <= 1'b0; tabs <= TABS8;
					fill(5'd0, 7'd0, LAST_ROW, LAST_COL);
				end
				8'h1B: esc <= E_ESC;
				default: ;
				endcase
			end

			E_SCS0: begin g0_gfx <= (ch == "0"); esc <= E_NORM; end
			E_SCS1: begin g1_gfx <= (ch == "0"); esc <= E_NORM; end
			E_SKIP: esc <= E_NORM;

			E_CSI: begin
				if (ch >= "0" && ch <= "9") begin
					if (pidx == 2'd0) begin
						t = p0 * 4'd10 + (ch - "0");
						p0 <= (p0 > 8'd25) ? 8'd255 : (t[8] ? 8'd255 : t[7:0]);
					end else if (pidx == 2'd1) begin
						t = p1 * 4'd10 + (ch - "0");
						p1 <= (p1 > 8'd25) ? 8'd255 : (t[8] ? 8'd255 : t[7:0]);
					end
				end else if (ch == ";") begin
					if (pidx != 2'd3) pidx <= pidx + 2'd1;
				end else if ((ch >= 8'h3C && ch <= 8'h3F) || (ch >= 8'h20 && ch <= 8'h2F)) begin
					cprv <= 1'b1;                      // ? > = < and intermediates
					if (ch == "?" && !cprv && pidx == 2'd0 && p0 == 8'd0)
						cqm <= 1'b1;
					else
						cqm <= 1'b0;
				end else if (ch == 8'h18 || ch == 8'h1A) begin
					esc <= E_NORM;                     // CAN / SUB abort
				end else if (ch == 8'h1B) begin
					esc <= E_ESC;
				end else if (ch >= 8'h40 && ch <= 8'h7E) begin
					esc <= E_NORM;
					case (ch)
					"A": begin                     // stops at the top margin from inside the region
						lim = (cur_r >= stb) ? stb : 5'd0;
						if ({1'b0, n0} + {4'd0, lim} > {4'd0, cur_r})
							cur_r <= lim;
						else
							cur_r <= cur_r - n0[4:0];
						wrap <= 1'b0;
					end
					"B": begin                     // stops at the bottom margin from inside
						lim = (cur_r <= sbb) ? sbb : LAST_ROW;
						t = {4'd0, cur_r} + {1'b0, n0};
						cur_r <= (t > {4'd0, lim}) ? lim : t[4:0];
						wrap <= 1'b0;
					end
					"C": begin
						t = {2'd0, cur_c} + {1'b0, n0};
						cur_c <= (t > 9'd79) ? LAST_COL : t[6:0];
						wrap <= 1'b0;
					end
					"D": begin cur_c <= ({1'b0, cur_c} < n0) ? 7'd0 : cur_c - n0[6:0]; wrap <= 1'b0; end
					"H", "f": begin
						if (om) begin              // inside the region, from its top
							t = {4'd0, stb} + {1'b0, n0} - 9'd1;
							cur_r <= (t > {4'd0, sbb}) ? sbb : t[4:0];
						end else
							cur_r <= (n0 > 8'd30) ? LAST_ROW : (n0[4:0] - 5'd1);
						cur_c <= (n1 > 8'd80) ? LAST_COL : (n1[6:0] - 7'd1);
						wrap  <= 1'b0;
					end
					"r": if (!cprv) begin           // DECSTBM: top and bottom, at least two lines
						tt = (p0 == 8'd0) ? 8'd1 : (p0 > 8'd30) ? 8'd30 : p0;
						bb = (pidx == 2'd0 || p1 == 8'd0) ? 8'd30 : (p1 > 8'd30) ? 8'd30 : p1;
						if (tt < bb) begin
							stb <= tt[4:0] - 5'd1;
							sbb <= bb[4:0] - 5'd1;
							cur_r <= om ? tt[4:0] - 5'd1 : 5'd0;
							cur_c <= 7'd0;
							wrap  <= 1'b0;
						end
					end
					"h", "l": if (cqm) begin       // DEC private modes
						dec_mode(p0, ch == "h");
						if (pidx != 2'd0)
							dec_mode(p1, ch == "h");
					end
					"L", "M": if (!cprv && cur_r >= stb && cur_r <= sbb) begin
						// VT102 insert / delete line, inside the region
						t = {4'd0, sbb} - {4'd0, cur_r} + 9'd1;
						ml_n   <= ({1'b0, n0} > t) ? t[4:0] : n0[4:0];
						ml_del <= (ch == "M");
						cur_c  <= 7'd0;
						wrap   <= 1'b0;
					end
					"g": if (!cprv) begin           // TBC
						if (p0 == 8'd0)
							tabs[cur_c] <= 1'b0;
						else if (p0 == 8'd3)
							tabs <= 80'd0;
					end
					"J": case (p0)
						8'd0: fill(cur_r, cur_c, LAST_ROW, LAST_COL);
						8'd1: fill(5'd0, 7'd0, cur_r, cur_c);
						8'd2: fill(5'd0, 7'd0, LAST_ROW, LAST_COL);
						default: ;
						endcase
					"K": case (p0)
						8'd0: fill(cur_r, cur_c, cur_r, LAST_COL);
						8'd1: fill(cur_r, 7'd0, cur_r, cur_c);
						8'd2: fill(cur_r, 7'd0, cur_r, LAST_COL);
						default: ;
						endcase
					"m": {a_bold, a_rev} <= sgr_b;
					"c": if (!cprv && p0 == 8'd0) da;  // device attributes
					"n": if (!cprv && p0 == 8'd5) begin  // status: fine
						if (afree >= 5'd4) begin
							abuf[awp] <= 8'h1B; abuf[awp + 5'd1] <= "[";
							abuf[awp + 5'd2] <= "0"; abuf[awp + 5'd3] <= "n";
							awp <= awp + 5'd4;
						end
					end else if (!cprv && p0 == 8'd6) begin  // cursor position
						if (afree >= 5'd8) begin
							abuf[awp] <= 8'h1B; abuf[awp + 5'd1] <= "[";
							if (rpos >= 8'd10) begin
								abuf[awp + 5'd2] <= tens(rpos); abuf[awp + 5'd3] <= ones(rpos);
								abuf[awp + 5'd4] <= ";";
								if (cpos >= 8'd10) begin
									abuf[awp + 5'd5] <= tens(cpos); abuf[awp + 5'd6] <= ones(cpos);
									abuf[awp + 5'd7] <= "R"; awp <= awp + 5'd8;
								end else begin
									abuf[awp + 5'd5] <= ones(cpos);
									abuf[awp + 5'd6] <= "R"; awp <= awp + 5'd7;
								end
							end else begin
								abuf[awp + 5'd2] <= ones(rpos);
								abuf[awp + 5'd3] <= ";";
								if (cpos >= 8'd10) begin
									abuf[awp + 5'd4] <= tens(cpos); abuf[awp + 5'd5] <= ones(cpos);
									abuf[awp + 5'd6] <= "R"; awp <= awp + 5'd7;
								end else begin
									abuf[awp + 5'd4] <= ones(cpos);
									abuf[awp + 5'd5] <= "R"; awp <= awp + 5'd6;
								end
							end
						end
					end
					default: ;                         // ignored (modes, regions)
					endcase
				end
				// '?', '>' and intermediates are ignored
			end

			default: esc <= E_NORM;
			endcase

			if (pop)
				rp <= rp + 6'd1;
		end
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
	reg        cur_p0, cur_p1, cur_p2;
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
		cur_p1 <= cur_p0;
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
			if (hc[2:0] == 3'd0 && hc < 10'd640) begin
				traddr <= {rmap[trow], hc[9:3]};
				cur_p0 <= vact && (trow == cur_r) && (hc[9:3] == cur_c) && frame[4];
			end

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
