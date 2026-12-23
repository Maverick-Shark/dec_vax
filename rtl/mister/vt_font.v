// vt_font.v - 8x16 glyph ROM of the on-screen terminal, in block RAM: 256
// characters of 16 rows, address = {character, row}, the leftmost pixel in
// bit 7. Its contents, rtl/mister/vt_font.hex, are made by tools/mkfont.py from
// Spleen 8x16 (c) 2018-2026 Frederic Cambus, BSD 2-Clause license:
//   https://github.com/fcambus/spleen  (see LICENSE.spleen)
// Characters 00h-1Fh are the VT100's DEC Special Graphics set.
//
// (It was a case statement, which Quartus built out of logic: 1 035 ALMs.)

`default_nettype none

module vt_font (
	input            clk,
	input     [11:0] addr,
	output reg [7:0] q
);

	(* ramstyle = "M10K" *) reg [7:0] rom [0:4095];
`ifdef MISTER
	initial $readmemh("rtl/mister/vt_font.hex", rom);
`else
	initial $readmemh("vt_font.hex", rom);
`endif

	always @(posedge clk)
		q <= rom[addr];

endmodule

`default_nettype wire
