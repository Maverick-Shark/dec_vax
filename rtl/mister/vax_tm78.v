//============================================================================
//  vax_tm78.v - a TM78 magnetic tape formatter on the Massbus with two TU78
//  tape transports, whose tapes are images on the SD card (the MiSTer HPS's
//  block device interface).
//
//  Sources: TM78 Magnetic Tape Formatter User's Guide (EK-0TM78-UG): the
//  registers, the commands (table 2-1 and its notes), the interrupt codes
//  and their failure codes (tables 2-2, 2-5, 2-8, 2-9), extended sense
//  (appendix A); DEC's magtape reliability diagnostic EVMAA, which prints
//  every register with the names of its bits; TU78 Magnetic Tape Transport
//  User's Guide (EK-0TU78-UG): speeds and densities; the comments of the
//  4.3BSD driver (vaxmba/mtreg.h, mt.c); TU78 Pocket Service Guide
//  (EK-0TU78-PS): the registers again (figures A-2 to A-9), the failure
//  codes (table 2-4); RH780 Technical Description
//  (EK-RH780-TD-001) chapter 2 for the Massbus signals.
//
//  Registers (octal register number, 16 bits). In the TM78 they are a small
//  memory (the CAS) that the host and the formatter's microprocessor share:
//
//    00 CS   data transfer command: <11> DVA (1), <5:1> function, <0> GO
//    01 ER   data transfer status: <15:10> failure code, <8> DPR (1),
//            <5:0> interrupt code
//    02 CA   <15> SER suppress error repositioning, <14:12> format,
//            <11:8> skip count, <7:2> record count, <1:0> transport
//    04 AS   attention summary: every drive answers with its ATN on the
//            bit of its Massbus unit number; writing 1 there clears it
//    05 BC   byte count of a record (0: 65536); the record's real length
//            after a long or a short one
//    06 DT   142101: not sector addressed, tape, a single Massbus (<11> 0),
//            <10> always 1, drive type 101, TM78
//    07 DS   a transport's status, from the last SENSE: <15> RDY,
//            <14> PRES, <13> ONL, <12> REW, <11> PE, <10> BOT, <9> EOT,
//            <8> FPT, <7> AVAIL, <6> SHR, <5> MAINT, <4> DSE
//    10 SN   its serial number, four BCD digits (SENSE too)
//    13 NER  non-data status: <15:10> failure code, <9:8> the transport,
//            <5:0> interrupt code
//    14-17   a non-data command for transport 0, 1, 2, 3: <15:8> count
//    NCS     (0 the same as 1), <5:1> function, <0> GO
//    20 IA   internal address, 21 ID <7:0> internal data, while the
//            formatter is held: its own memory. Of it only the revisions
//            of its eight 2 KB ROMs are modelled, in the last byte but one
//            of each, which VMS looks at when it finds the TM78 (it tells
//            the operator when they are old); the rest is 0
//    21 ID   <15> TM RDY, <14> TM CLR (write only), <12> ILR,
//            <9> HLDA, <8> HOLD
//    03, 11, 12 maintenance (not modelled: 0); 22-37 no such register (ILR)
//
//  A data transfer command ends with the adapter's interrupt, its status in
//  ER; anything but DONE comes with the Massbus's EXC. A non-data command
//  ends with ATN and its status in NER; the next one's comes when the host
//  has cleared ATN. Commands for different transports can be given at the
//  same time: rewinds and security erases run beside anything else, the rest
//  is done one after the other - the formatter has one data path.
//
//  Commands (function with GO, octal):
//
//    03 no-op                       05 unload
//    07 rewind                      11 sense
//    13 data security erase         15, 17 write tape mark, PE, GCR
//    21, 23 space record forward, reverse
//    25, 27 space file              31, 33 space either (record or file)
//    35, 37 erase gap               41, 43 close file: two tape marks, back
//    45 space to logical end of tape     over one
//    47 space file, stop at the logical end of tape (two tape marks)
//    51, 57 write check forward, reverse
//    61, 63 write PE, GCR           71, 77 read forward, reverse
//    73 extended sense: 60 bytes about the last transfer that failed
//
//  Interrupt codes (octal) this model gives:
//
//    01 done                 02 tape mark           03 beginning of tape
//    04 done, beyond the end of tape marker         05 logical end of tape
//    06 no-op                07 rewinding (01 follows)
//    10 file protected       11 not ready           13 off line
//    14 no such transport    15 not capable (a blank tape at its beginning)
//    17 a tape came on line  20 long record         21 short record
//    22 retry (the adapter stopped the transfer)    24 unreadable
//    26 end of tape error    27 bad tape (blank tape further on)
//    30 TM fault A: 01 illegal command, 02 a transfer on a transport with a
//       command, 03 illegal format
//
//  The density (PE 1600, GCR 6250 bits per inch) is chosen by the first
//  thing written at the beginning of a tape. An image does not say which
//  one it has: a tape just loaded counts as GCR.
//
//  Formats: 0 (normal, the VAX's: the first character of a word is its low
//  byte) and 1 (15 normal: the high one); the others belong to machines
//  with 36-bit words. The skip count is theirs too and not used.
//
//  The tape image, the usual container of tapes: for each record its length
//  (4 bytes, the lowest first), the data, padded with a byte to an even
//  number, and the length again; a tape mark is a length of 0. Length
//  FFFFFFFF ends the recorded part (so does the end of the file), FFFFFFFE
//  is an erased gap, 80000000 plus the length a record that cannot be read
//  properly. A write puts FFFFFFFF behind it: what a tape had there is lost,
//  as on a real one. The HPS cannot make a file longer: a tape to be written
//  needs an image of its full length (tools/tape.py makes them).
//
//  Loading: an image mounted in the OSD is a tape put on the transport, on
//  line, at its beginning (interrupt code 17). After an unload the
//  transport is off line until the image is chosen again, or the machine is
//  initialized. A read only image has no write ring.
//
//  Timing: 125 inches a second, 1.28 us a character in GCR, 5 us in PE;
//  gaps of 0.3 and 0.6 inches; rewinding at 440 inches a second, 65 s for
//  the 2400 feet; where the tape is follows from what passed by, and the
//  end of tape marker comes after 2360 feet - or 256 KB before the end of a
//  shorter image, when it is written. TSCALE divides the times of
//  everything but data (simulation). When the SD card is slower than the
//  tape, the tape waits.
//
//  Part of the MiSTer port of r-vax (VAX CPU in Verilog by Anders Magnusson).
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_tm78 #(
	parameter CLK_HZ  = 50000000,
	parameter [2:0]  UNIT = 3'd0,    // the formatter's Massbus unit number
	parameter [15:0] SN0 = 16'h2001, // the transports' serial numbers, BCD
	parameter [15:0] SN1 = 16'h2002,
	parameter TSCALE  = 1
) (
	input             clk,
	input             rst,

	// Massbus control bus
	input             mb_dem,
	input             mb_ctod,
	input       [2:0] mb_ds,
	input       [4:0] mb_rs,
	input      [15:0] mb_cw,
	input             mb_init,
	output            mb_tra,
	output     [15:0] mb_cr,
	output            mb_attn,

	// Massbus data bus
	input             mb_run,
	input             mb_exci,       // the adapter's EXC
	input             mb_wclk,
	input      [15:0] mb_dw,
	output            mb_occ,
	output reg        mb_sclk,
	output reg [15:0] mb_dr,         // 0 but with mb_sclk
	output reg        mb_ebl,
	output            mb_exc,

	// the tape images (hps_io block devices, 512-byte blocks)
	output reg [31:0] sd_lba,        // for both
	output reg  [1:0] sd_rd,
	output reg  [1:0] sd_wr,
	input       [1:0] sd_ack,
	input       [8:0] sd_buff_addr,
	input       [7:0] sd_buff_dout,
	input             sd_buff_wr,
	output reg  [7:0] sd_buff_din,   // for both
	input       [1:0] img_mounted,   // one clock: a new image (or none)
	input             img_readonly,
	input      [63:0] img_size,

	output            active
);

	/* ------------------------------------------------------ timing */
	// tape positions are in characters of GCR, 6250 to the inch; a PE
	// character takes four of them (3.9)
	localparam integer T_250  = (CLK_HZ + 3999999) / 4000000;            // 250 ns
	localparam integer T_CHG  = CLK_HZ / 781250;                         // 1.28 us
	localparam integer T_CHP  = CLK_HZ / 200000;                         // 5 us
	localparam integer T_SKG  = (T_CHG / TSCALE > 0) ? T_CHG / TSCALE : 1;
	localparam integer T_SKP  = (T_CHP / TSCALE > 0) ? T_CHP / TSCALE : 1;
	localparam integer T_GAPG = (CLK_HZ / 1000) * 24 / 10 / TSCALE;      // 0.3 inch
	localparam integer T_GAPP = (CLK_HZ / 1000) * 48 / 10 / TSCALE;      // 0.6 inch
	localparam integer T_ERG  = (CLK_HZ / 1000) * 24 / TSCALE;           // 3 inches
	localparam integer T_INI  = (CLK_HZ / 1000) * 10 / TSCALE;           // 10 ms
	localparam integer T_REW  = CLK_HZ / 2750000;                        // 440 ips
	localparam [15:0]  P_GAPG = 16'd1875, P_GAPP = 16'd3750, P_ERG = 16'd18750;
	localparam [15:0]  P_STEP = TSCALE;
	localparam [27:0]  P_EOT  = 28'd177000000;                           // 2360 feet
	localparam [27:0]  P_DSE  = 28'd177750000;                           // 10 more

	/* ----------------------------------------------- interrupt codes */
	localparam [5:0] C_DONE = 6'o01, C_TM   = 6'o02, C_BOT  = 6'o03,
	                 C_EOT  = 6'o04, C_LEOT = 6'o05, C_NOOP = 6'o06,
	                 C_RWDG = 6'o07, C_FPT  = 6'o10, C_NRDY = 6'o11,
	                 C_OFFL = 6'o13, C_NONX = 6'o14, C_NCAP = 6'o15,
	                 C_ONL  = 6'o17, C_LONG = 6'o20, C_SHRT = 6'o21,
	                 C_RTRY = 6'o22, C_UNRD = 6'o24, C_EOTE = 6'o26,
	                 C_BADT = 6'o27, C_FLTA = 6'o30;

	/* ------------------------------------------------ function codes */
	// <5:1> of the command registers: the octal codes above without GO
	localparam [4:0] F_NOOP = 5'o01, F_UNLD = 5'o02, F_REW  = 5'o03,
	                 F_SNS  = 5'o04, F_DSE  = 5'o05, F_WTMP = 5'o06,
	                 F_WTMG = 5'o07, F_SRF  = 5'o10, F_SRR  = 5'o11,
	                 F_SFF  = 5'o12, F_SFR  = 5'o13, F_SEF  = 5'o14,
	                 F_SER  = 5'o15, F_ERGP = 5'o16, F_ERGG = 5'o17,
	                 F_CLSP = 5'o20, F_CLSG = 5'o21, F_SLEOT = 5'o22,
	                 F_SFLE = 5'o23,
	                 F_WCF  = 5'o24, F_WCR  = 5'o27, F_WRP  = 5'o30,
	                 F_WRG  = 5'o31, F_RDF  = 5'o34, F_XSNS = 5'o35,
	                 F_RDR  = 5'o37;

	/* ------------------------------------------------ the registers */
	reg   [4:0] d_fn;                // CS: the data transfer function
	reg         d_new;               // ... given, not taken yet
	reg   [5:0] er_f, er_c;          // ER: failure and interrupt code
	reg         r_ser;               // CA
	reg   [2:0] r_fmt;
	reg   [3:0] r_skp;
	reg   [5:0] r_rcnt;
	reg   [1:0] r_unit;
	reg  [15:0] r_bc;                // BC
	reg  [11:0] r_ds;                // DS<15:4>
	reg  [15:0] r_sn;                // SN
	reg   [5:0] ne_f, ne_c;          // NER
	reg   [1:0] ne_u;
	reg   [7:0] n_cnt0, n_cnt1, n_cnt2, n_cnt3;     // NCS
	reg   [4:0] n_fn0, n_fn1, n_fn2, n_fn3;
	reg   [3:0] n_new;               // given, not taken yet
	reg   [3:0] n_act;               // given, no final interrupt yet
	reg         ata;
	reg         rdy, ilr, hold;
	reg  [15:0] r_ia;
	// the ROMs' revisions: those VMS wants, V4.6 as V7.3 (TFDRIVER)
	reg   [3:0] rom_rev;
	always @*
		case (r_ia[13:11])
		3'd0: rom_rev = 4'd6;
		3'd1: rom_rev = 4'd5;
		3'd2: rom_rev = 4'd6;
		3'd3: rom_rev = 4'd4;
		3'd4: rom_rev = 4'd2;
		3'd5: rom_rev = 4'd3;
		3'd6: rom_rev = 4'd8;
		3'd7: rom_rev = 4'd3;
		endcase
	wire        at_rev = hold && r_ia[15:14] == 2'd0 && r_ia[10:0] == 11'h7FE;
	reg  [19:0] ini_t;               // initialization: until TM RDY

	/* ------------------------------------------------ the transports */
	reg   [1:0] onl;                 // a tape loaded, on line
	reg   [1:0] wrl;                 // no write ring
	reg   [1:0] pe;                  // the tape's density: PE
	reg   [1:0] rew, dse;            // rewinding, erasing
	reg   [1:0] rint;                // ... and an interrupt when done
	reg   [1:0] wrs;                 // written since it left the beginning
	reg   [1:0] ltm;                 // a tape mark was the last thing passed
	reg   [1:0] ev_rew, ev_onl;      // interrupts to come: rewound, loaded
	reg  [28:0] pos0, pos1;          // where the image is at
	reg  [28:0] siz0, siz1;          // and its size, bytes
	reg  [27:0] tps0, tps1;          // where the tape is at, 1/6250 inch
	initial begin
		onl = 2'b00; wrl = 2'b00; pe = 2'b00; rew = 2'b00; dse = 2'b00;
		siz0 = 29'd0; siz1 = 29'd0;
		pos0 = 29'd0; pos1 = 29'd0; tps0 = 28'd0; tps1 = 28'd0;
		ini_t = 20'd0;
	end

	/* ------------------------------------------- the command in hand */
	localparam [4:0]
		S_IDLE = 5'd0,  S_DCHK = 5'd1,  S_NCHK = 5'd2,  S_HDR  = 5'd3,
		S_OBJ0 = 5'd4,  S_OBJ  = 5'd5,  S_DATA = 5'd6,  S_SKIP = 5'd7,
		S_TAIL = 5'd8,  S_RECE = 5'd9,  S_WHDR = 5'd10, S_WDAT = 5'd11,
		S_WPAD = 5'd12, S_WTRL = 5'd13, S_WEOM = 5'd14, S_WFL  = 5'd15,
		S_WEND = 5'd16, S_XS   = 5'd17, S_EBL  = 5'd18, S_ERG  = 5'd19;
	reg   [4:0] st;
	reg   [1:0] ph;                  // steps within a state
	reg   [2:0] k;                   // bytes of a length
	reg   [1:0] u;                   // the transport
	wire        i = u[0];
	reg   [4:0] fn;
	reg         dt;                  // a data transfer
	reg         rev;                 // backwards
	reg         x_occ, x_exc;
	reg         more;                // another record of the same transfer
	reg  [28:0] a;                   // the byte of the image
	reg  [31:0] hw;                  // a record's length, as the image has it
	reg  [23:0] cnt;                 // bytes of the record to go
	reg  [16:0] xrem;                // ... that the adapter gets
	reg         o_bot, o_tm, o_eom, o_gap;          // what comes on the tape
	reg         o_long, o_shrt;
	reg         x_hi;                // the second byte of a word
	reg  [15:0] x_word;
	reg   [7:0] tk;                  // until the next character
	reg  [20:0] gap_t;               // until the gap has passed
	reg         o_1st;               // nothing passed by yet
	reg   [1:0] wfin;                // what a write ends with
	localparam [1:0] W_OK = 2'd0, W_FULL = 2'd1, W_QUIET = 2'd2;
	reg         tm2;                 // close file: the second tape mark
	reg   [4:0] xs_n;                // extended sense: the word
	reg   [4:0] l_fn;                // the last transfer that failed, for it
	reg   [5:0] l_f, l_c;
	reg   [7:0] l_ca;                // its CA's upper half

	wire        swap  = (r_fmt == 3'd1);
	wire        i_pe  = pe[i];
	wire [28:0] pos_i = i ? pos1 : pos0;
	wire [28:0] siz_i = i ? siz1 : siz0;
	wire [27:0] tps_i = i ? tps1 : tps0;
	wire [16:0] bcx   = {(r_bc == 16'd0), r_bc};
	wire        d_ill = !(fn == F_WCF || fn == F_WCR || fn == F_WRP ||
	                      fn == F_WRG || fn == F_RDF || fn == F_XSNS ||
	                      fn == F_RDR);
	wire        f_tm  = (fn == F_WTMP || fn == F_WTMG);
	wire        f_cls = (fn == F_CLSP || fn == F_CLSG);
	wire        f_erg = (fn == F_ERGP || fn == F_ERGG);
	wire        f_wr  = (fn == F_WRP || fn == F_WRG);
	wire        f_rec = (fn == F_SRF || fn == F_SRR);
	wire        f_eit = (fn == F_SEF || fn == F_SER);

	// near the end of a short image: 256 KB from it
	wire [11:0] room  = siz_i[28:17] - pos_i[28:17];
	wire        i_eot = (tps_i >= P_EOT) || (wrs[i] && room <= 12'd2);

	// the count of the non-data command in hand
	wire  [7:0] n_cnt = (u == 2'd0) ? n_cnt0 : (u == 2'd1) ? n_cnt1 :
	                    (u == 2'd2) ? n_cnt2 : n_cnt3;
	wire        n_last = (n_cnt <= 8'd1);
	task n_set(input [7:0] n);
		case (u)
		2'd0: n_cnt0 <= n;
		2'd1: n_cnt1 <= n;
		2'd2: n_cnt2 <= n;
		default: n_cnt3 <= n;
		endcase
	endtask

	// a transport's status, DS<15:4>; transports 2 and 3 are not there
	wire  [1:0] mb = {(pos1 == 29'd0) && !rew[1] && !dse[1],
	                  (pos0 == 29'd0) && !rew[0] && !dse[0]};
	wire [11:0] i_ds = u[1] ? 12'd0 :
	                   {onl[i] & ~rew[i] & ~dse[i], 1'b1, onl[i], rew[i],
	                    onl[i] & i_pe, onl[i] & mb[i], onl[i] & i_eot,
	                    onl[i] & wrl[i], 1'b1, 1'b0, 1'b0, dse[i]};

	wire [15:0] i_sn = u[1] ? 16'd0 : i ? SN1 : SN0;

	/* ------------------------------------------- the next interrupt */
	reg         po_v;                // waits for ATN to be cleared
	reg         po_s;                // a sense: its status goes with it
	reg   [1:0] po_u;
	reg   [5:0] po_f, po_c;
	reg  [11:0] po_ds;

	/* ------------------------------------------------- control bus */
	reg         dem_q;
	reg   [7:0] tra_t;
	reg         tra_r;
	reg  [15:0] cr_q;
	wire        dem_rise = mb_dem && !dem_q;
	wire        sel      = (mb_ds == UNIT) && (mb_rs != 5'o04);

	assign mb_tra  = tra_r && mb_dem;
	assign mb_cr   = (mb_tra ? cr_q : 16'd0) |
	                 ((mb_dem && mb_rs == 5'o04 && !mb_ctod) ?
	                  ({15'd0, ata} << UNIT) : 16'd0);
	assign mb_attn = ata;

	reg  [15:0] reg_q;
	always @* begin
		case (mb_rs)
		5'o00: reg_q = {4'b0000, 1'b1, 5'b00000, d_fn, x_occ};
		5'o01: reg_q = {er_f, 1'b0, 1'b1, 2'b00, er_c};
		5'o02: reg_q = {r_ser, r_fmt, r_skp, r_rcnt, r_unit};
		5'o05: reg_q = r_bc;
		5'o06: reg_q = 16'o142101;
		5'o07: reg_q = {r_ds, 4'd0};
		5'o10: reg_q = r_sn;
		5'o13: reg_q = {ne_f, ne_u, 2'b00, ne_c};
		5'o14: reg_q = {n_cnt0, 2'b00, n_fn0, n_act[0]};
		5'o15: reg_q = {n_cnt1, 2'b00, n_fn1, n_act[1]};
		5'o16: reg_q = {n_cnt2, 2'b00, n_fn2, n_act[2]};
		5'o17: reg_q = {n_cnt3, 2'b00, n_fn3, n_act[3]};
		5'o20: reg_q = r_ia;
		5'o21: reg_q = {rdy, 2'b00, ilr, 2'b00, hold, hold, 4'd0,
		                at_rev ? rom_rev : 4'd0};
		default: reg_q = 16'd0;
		endcase
	end

	/* ------------------------------------------------- the sectors */
	// two 512-byte buffers (slots), each holding a sector of an image
	localparam [2:0] SL_EMPTY = 3'd0, SL_RDREQ = 3'd1, SL_RDING = 3'd2,
	                 SL_VALID = 3'd3, SL_DIRTY = 3'd4, SL_WRING = 3'd5,
	                 SL_FILL  = 3'd6;
	reg   [2:0] sl_st0, sl_st1;
	reg  [20:0] sl_tag0, sl_tag1;    // transport, sector
	reg         sd_slot;             // the slot the HPS transfer is for
	reg         sd_busy;
	reg         sd_stale;            // the image changed meanwhile

	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] buf_ram [0:1023];
	reg   [9:0] b_adr;
	reg   [7:0] b_din, b_q;
	reg         b_we;
	wire        sd_ackd = |sd_ack;
	always @(posedge clk) begin
		if (sd_buff_wr && sd_ackd)
			buf_ram[{sd_slot, sd_buff_addr}] <= sd_buff_dout;
		sd_buff_din <= buf_ram[{sd_slot, sd_buff_addr}];
	end
	always @(posedge clk) begin
		if (b_we)
			buf_ram[b_adr] <= b_din;
		b_q <= buf_ram[b_adr];
	end

	// the slot with the byte at a: to read it, to write it
	wire [20:0] a_tag = {i, a[28:9]};
	wire        is0   = (sl_tag0 == a_tag);
	wire        is1   = (sl_tag1 == a_tag);
	wire        hit0  = is0 && (sl_st0 == SL_VALID || sl_st0 == SL_FILL);
	wire        hit1  = is1 && (sl_st1 == SL_VALID || sl_st1 == SL_FILL);
	wire        hit   = hit0 || hit1;
	// ... on its way in, or out
	wire        pend  = (is0 && sl_st0 != SL_EMPTY) || (is1 && sl_st1 != SL_EMPTY);
	wire        free0 = (sl_st0 == SL_EMPTY || sl_st0 == SL_VALID);
	wire        free1 = (sl_st1 == SL_EMPTY || sl_st1 == SL_VALID);
	// the sector that comes after it, to be read ahead
	wire [19:0] n_lba = rev ? a[28:9] - 20'd1 : a[28:9] + 20'd1;
	wire [20:0] n_tag = {i, n_lba};
	wire        n_ok  = rev ? (a[28:9] != 20'd0)
	                        : (n_lba != siz_i[28:9] || siz_i[8:0] != 9'd0);
	wire        nx0   = (sl_st0 != SL_EMPTY) && (sl_tag0 == n_tag);
	wire        nx1   = (sl_st1 != SL_EMPTY) && (sl_tag1 == n_tag);

	wire        a_end = (a >= siz_i);        // past the image's end

	task want;                      // the sector with a: read it
		if (!pend) begin
			if (free0) begin
				sl_tag0 <= a_tag; sl_st0 <= SL_RDREQ;
			end else if (free1) begin
				sl_tag1 <= a_tag; sl_st1 <= SL_RDREQ;
			end
		end
	endtask

	// a byte into the image at a; p_ok says that it goes in this clock.
	// A sector begun at its first byte is not read before: what it had is
	// behind the end of the tape now
	wire        p_ok = hit && !a_end;
	task put(input [7:0] d);
		begin
			if (hit) begin
				b_adr <= {hit1, a[8:0]};
				b_din <= d;
				b_we  <= 1'b1;
				a     <= a + 29'd1;
				if (hit1) sl_st1 <= (&a[8:0]) ? SL_DIRTY : SL_FILL;
				else      sl_st0 <= (&a[8:0]) ? SL_DIRTY : SL_FILL;
			end else if (a[8:0] != 9'd0)
				want;
			else if (!pend) begin
				if (free0) begin
					sl_tag0 <= a_tag; sl_st0 <= SL_FILL;
				end else if (free1) begin
					sl_tag1 <= a_tag; sl_st1 <= SL_FILL;
				end
			end
		end
	endtask

	/* ----------------------------------------- the tape's movement */
	// one adder for both transports: the one in hand, or a rewinding one
	reg         t_go, t_sub, t_i, t_rw;
	reg  [15:0] t_amt;
	wire [27:0] t_cur = t_i ? tps1 : tps0;
	wire [28:0] t_new = t_sub ? {1'b0, t_cur} - {13'd0, t_amt}
	                          : {1'b0, t_cur} + {13'd0, t_amt};
	reg   [6:0] rw_t;
	reg   [7:0] er_t;                // the erasing speed
	task move(input [15:0] n);
		begin
			t_go <= 1'b1; t_rw <= 1'b0; t_i <= i; t_sub <= rev; t_amt <= n;
		end
	endtask
	wire [15:0] p_chr = i_pe ? 16'd4 : 16'd1;

	task gap;                       // the gap before a record
		begin
			gap_t <= i_pe ? T_GAPP[20:0] : T_GAPG[20:0];
			move(i_pe ? P_GAPP : P_GAPG);
		end
	endtask

	task pos_set(input [28:0] n);   // the image's place of the one in hand
		if (i) pos1 <= n;
		else   pos0 <= n;
	endtask
	task at_bot;                    // it is at the tape's beginning
		begin
			pos_set(29'd0);
			if (i) tps1 <= 28'd0;
			else   tps0 <= 28'd0;
			wrs[i] <= 1'b0;
			ltm[i] <= 1'b0;
		end
	endtask

	/* ----------------------------------------------- how things end */
	task d_end(input [5:0] f, input [5:0] c);       // a data transfer
		begin
			er_f  <= f;
			er_c  <= c;
			if (c != C_DONE) begin
				l_fn <= fn;
				l_f  <= f;
				l_c  <= c;
				l_ca <= {r_ser, r_fmt, r_skp};
			end
			x_exc <= (c != C_DONE);
			ph    <= 2'd0;
			st    <= S_EBL;
		end
	endtask
	task n_end(input [5:0] f, input [5:0] c);       // a non-data command
		begin
			po_v  <= 1'b1;
			po_s  <= 1'b0;
			po_u  <= u;
			po_f  <= f;
			po_c  <= c;
			st    <= S_IDLE;
		end
	endtask
	task end_with(input [5:0] f, input [5:0] c);    // either
		if (dt) d_end(f, c);
		else    n_end(f, c);
	endtask

	// the end of a tape mark or a record spaced over: done, or the next
	task n_step;
		begin
			n_set(n_cnt - 8'd1);
			if (n_last)
				n_end(6'd0, C_DONE);
			else begin
				gap;
				st <= S_HDR;
			end
		end
	endtask

	assign mb_occ = x_occ;
	assign mb_exc = x_exc;
	assign active = x_occ || (st != S_IDLE) || sd_busy;

	wire   w_st   = (st == S_WHDR || st == S_WDAT || st == S_WPAD ||
	                 st == S_WTRL || st == S_WEOM || st == S_WFL ||
	                 st == S_WEND);
	task w_quit(input [1:0] w);     // a write given up: the end mark is put
		begin                   // where the record began
			wfin <= w;
			a    <= pos_i;
			k    <= 3'd0;
			ph   <= 2'd0;
			st   <= S_WEOM;
		end
	endtask

	// the extended sense's words, the even byte (counted from 1) above: the
	// last transfer's codes, then the formatter's hardware registers, the
	// transport's own and the microprogram's notes, all with nothing wrong.
	// Bytes of read channels, counters and data that nobody looks at after a
	// good transfer are 0
	wire        l_wr = (l_fn[4:1] == 4'b1100);      // it was a write
	wire        l_rv = &l_fn[2:0];                  // or in reverse
	wire        i_pr = i_ds[10];                    // the transport is there
	reg  [15:0] xs_q;
	always @*
		case (xs_n)
		5'd0:    xs_q = {2'b00, l_c, 2'b00, l_fn, 1'b1};    // 2, 1
		5'd1:    xs_q = {8'd0, 2'b00, l_f};                 // 3
		5'd14:   xs_q = {3'b000, i_pr, 12'd0};              // 30: PRES
		5'd15:   xs_q = {4'b0100, ata, UNIT, 8'd0};         // 32: TM RDY, ATA
		5'd16:   xs_q = {8'd0, 8'b00000011};                // 33: -5 V, ONL
		5'd23:   xs_q = {8'b00100100, 8'd0};                // 48: power, port A
		5'd24:   xs_q = {8'd0, i_ds[11:4]};                 // 49: its status
		5'd25:   xs_q = {i_sn[15:8], 1'b0, i_ds[7], 1'b0, i_pr, 1'b0,
		                 i_pr, i_pr, 1'b0};                 // 52: SN; 51: PE,
		                                                    //  port switch at A
		5'd26:   xs_q = {1'b0, i_pr, 1'b0, i_ds[5], 4'd0,   // 54: no WR, EOT
		                 i_sn[7:0]};                        // 53
		5'd28:   xs_q = {2'b00, 3'd2, 1'b0, !l_wr,          // 58: the clocks
		                 !l_wr & i_ds[7],
		                 1'b0, i_pr & ltm[i], l_wr, l_rv, 1'b0, i_pr, 2'b00};
		                                                    // 57: TM WRT REV PRES
		5'd29:   xs_q = {8'd0, l_ca};                       // 59
		default: xs_q = 16'd0;
		endcase

	integer j;
	reg     clr;                     // blocking: INIT or TM CLR in this clock

	always @(posedge clk) begin
		mb_sclk <= 1'b0;
		mb_dr   <= 16'd0;
		mb_ebl  <= 1'b0;
		b_we    <= 1'b0;
		t_go    <= 1'b0;
		dem_q   <= mb_dem;
		clr     = mb_init;

		if (tk != 8'd0)
			tk <= tk - 8'd1;
		if (gap_t != 21'd0)
			gap_t <= gap_t - 21'd1;

		/* ------------------------------ rewinding, erasing transports */
		rw_t <= (rw_t == T_REW - 1) ? 7'd0 : rw_t + 7'd1;
		er_t <= (er_t == T_CHG - 1) ? 8'd0 : er_t + 8'd1;
		for (j = 0; j < 2; j = j + 1)
			if (rew[j] ? (rw_t == j * 4) : (dse[j] && er_t == j * 4)) begin
				t_go  <= 1'b1;
				t_rw  <= 1'b1;
				t_i   <= j;
				t_sub <= rew[j];
				t_amt <= P_STEP;
			end
		if (t_go) begin
			if (t_i) tps1 <= (t_sub && t_new[28]) ? 28'd0 : t_new[27:0];
			else     tps0 <= (t_sub && t_new[28]) ? 28'd0 : t_new[27:0];
			if (t_rw && t_sub && (t_new[28] || t_new[27:0] == 28'd0)) begin
				// rewound
				rew[t_i] <= 1'b0;
				if (rint[t_i])
					ev_rew[t_i] <= 1'b1;
			end
			if (t_rw && !t_sub && t_new[27:0] >= P_DSE) begin
				dse[t_i] <= 1'b0;
				rew[t_i] <= 1'b1;
			end
		end

		if (rst) begin
			d_fn <= 5'd0; d_new <= 1'b0;
			er_f <= 6'd0; er_c <= 6'd0; ne_f <= 6'd0; ne_c <= 6'd0; ne_u <= 2'd0;
			{r_ser, r_fmt, r_skp, r_rcnt, r_unit} <= 16'd0;
			r_bc <= 16'd0; r_ds <= 12'd0; r_sn <= 16'd0;
			{n_cnt0, n_cnt1, n_cnt2, n_cnt3} <= 32'd0;
			{n_fn0, n_fn1, n_fn2, n_fn3} <= 20'd0;
			n_new <= 4'd0; n_act <= 4'd0;
			ata <= 1'b0; rdy <= 1'b0; ilr <= 1'b0; hold <= 1'b0;
			r_ia <= 16'd0;
			ini_t <= T_INI[19:0];
			tra_r <= 1'b0; tra_t <= 8'd0;
			st <= S_IDLE; ph <= 2'd0; k <= 3'd0; dt <= 1'b0;
			x_occ <= 1'b0; x_exc <= 1'b0; po_v <= 1'b0; po_s <= 1'b0;
			l_fn <= 5'd0; l_f <= 6'd0; l_c <= 6'd0; l_ca <= 8'd0;
			tk <= 8'd0; gap_t <= 21'd0; rw_t <= 7'd0; er_t <= 8'd0;
			t_go <= 1'b0;
			u <= 2'd0; rev <= 1'b0; wfin <= W_OK;
			// the operator has the tapes ready: loaded, on line, at
			// their beginning
			pos0 <= 29'd0; pos1 <= 29'd0; tps0 <= 28'd0; tps1 <= 28'd0;
			onl <= {siz1 != 29'd0, siz0 != 29'd0};
			rew <= 2'b00; dse <= 2'b00; rint <= 2'b00; wrs <= 2'b00;
			ltm <= 2'b00; ev_rew <= 2'b00; ev_onl <= 2'b00;
			if (!sd_busy) begin
				sl_st0 <= SL_EMPTY; sl_st1 <= SL_EMPTY;
			end else
				sd_stale <= 1'b1;
		end else begin
			/* ------------------------------------- initialization */
			if (ini_t != 20'd0)
				ini_t <= ini_t - 20'd1;
			else if (st == S_IDLE)
				rdy <= 1'b1;

			/* --------------------------------------- control bus */
			if (!mb_dem) begin
				tra_r <= 1'b0;
				tra_t <= 8'd0;
			end else if (dem_rise && sel) begin
				tra_t <= 8'd1;
			end else if (tra_t != 8'd0 && !tra_r) begin
				tra_t <= tra_t + 8'd1;
				if (tra_t == T_250)
					tra_r <= 1'b1;
			end

			if (dem_rise && mb_rs == 5'o04 && mb_ctod) begin
				// attention summary write: every drive looks at its bit
				if (mb_cw[UNIT])
					ata <= 1'b0;
			end else if (dem_rise && sel) begin
				cr_q <= reg_q;
				if (mb_rs > 5'o21)
					ilr <= 1'b1;
				else if (mb_ctod)
					case (mb_rs)
					5'o00: if (rdy && mb_cw[0]) begin
						d_fn <= mb_cw[5:1];
						if (mb_cw[5] && mb_cw[4:3] != 2'b00) begin
							// 51 to 77: the data bus is taken
							d_new <= 1'b1;
							x_occ <= 1'b1;
							x_exc <= 1'b0;
						end else begin
							er_f <= 6'o01;
							er_c <= C_FLTA;
						end
					end
					5'o02: {r_ser, r_fmt, r_skp, r_rcnt, r_unit} <= mb_cw;
					5'o05: r_bc <= mb_cw;
					5'o14: if (rdy) begin
						n_cnt0 <= mb_cw[15:8]; n_fn0 <= mb_cw[5:1];
						n_new[0] <= mb_cw[0]; n_act[0] <= mb_cw[0];
					end
					5'o15: if (rdy) begin
						n_cnt1 <= mb_cw[15:8]; n_fn1 <= mb_cw[5:1];
						n_new[1] <= mb_cw[0]; n_act[1] <= mb_cw[0];
					end
					5'o16: if (rdy) begin
						n_cnt2 <= mb_cw[15:8]; n_fn2 <= mb_cw[5:1];
						n_new[2] <= mb_cw[0]; n_act[2] <= mb_cw[0];
					end
					5'o17: if (rdy) begin
						n_cnt3 <= mb_cw[15:8]; n_fn3 <= mb_cw[5:1];
						n_new[3] <= mb_cw[0]; n_act[3] <= mb_cw[0];
					end
					5'o20: r_ia <= mb_cw;
					5'o21: begin
						hold <= mb_cw[8];
						if (mb_cw[14])
							clr = 1'b1;
					end
					default: ;              // read only
					endcase
			end

			/* ------------------------- the interrupt, one at a time */
			if (po_v && !ata) begin
				po_v <= 1'b0;
				ata  <= 1'b1;
				ne_f <= po_f;
				ne_c <= po_c;
				ne_u <= po_u;
				if (po_c != C_RWDG)
					n_act[po_u] <= 1'b0;
				if (po_s) begin
					r_ds <= po_ds;
					r_sn <= po_u[1] ? 16'd0 : po_u[0] ? SN1 : SN0;
				end
			end

			/* ------------------------------- the formatter at work */
			case (st)
			S_IDLE: begin
				ph   <= 2'd0;
				k    <= 3'd0;
				x_hi <= 1'b0;
				tm2  <= 1'b0;
				wfin <= W_OK;
				if (hold || !rdy) begin
					// held by the host, or not there yet
				end else if (d_new) begin
					d_new <= 1'b0;
					dt    <= 1'b1;
					u     <= r_unit;
					fn    <= d_fn;
					st    <= S_DCHK;
				end else if (po_v) begin
					// the last status is still to be taken
				end else if (ev_rew != 2'b00) begin
					// a tape has been rewound (or erased and rewound)
					po_v <= 1'b1; po_s <= 1'b0;
					po_f <= 6'd0; po_c <= C_DONE;
					po_u <= ev_rew[0] ? 2'd0 : 2'd1;
					if (ev_rew[0]) begin
						ev_rew[0] <= 1'b0; rint[0] <= 1'b0;
					end else begin
						ev_rew[1] <= 1'b0; rint[1] <= 1'b0;
					end
				end else if (ev_onl != 2'b00) begin
					// a tape has been put on
					po_v <= 1'b1; po_s <= 1'b0;
					po_f <= 6'd0; po_c <= C_ONL;
					po_u <= ev_onl[0] ? 2'd0 : 2'd1;
					if (ev_onl[0]) ev_onl[0] <= 1'b0;
					else           ev_onl[1] <= 1'b0;
				end else if (n_new != 4'd0) begin
					dt <= 1'b0;
					st <= S_NCHK;
					if (n_new[0]) begin
						u <= 2'd0; fn <= n_fn0; n_new[0] <= 1'b0;
					end else if (n_new[1]) begin
						u <= 2'd1; fn <= n_fn1; n_new[1] <= 1'b0;
					end else if (n_new[2]) begin
						u <= 2'd2; fn <= n_fn2; n_new[2] <= 1'b0;
					end else begin
						u <= 2'd3; fn <= n_fn3; n_new[3] <= 1'b0;
					end
				end
			end

			S_DCHK: begin
				// a data transfer: can it be done
				rev   <= (fn == F_WCR || fn == F_RDR);
				a     <= pos_i;
				o_1st <= 1'b1;
				xs_n  <= 5'd0;
				if (d_ill)
					d_end(6'o01, C_FLTA);
				else if (n_act[u])
					d_end(6'o02, C_FLTA);
				else if (fn == F_XSNS)
					st <= S_XS;
				else if (r_fmt[2:1] != 2'b00)
					d_end(6'o03, C_FLTA);
				else if (u[1])
					d_end(6'd0, C_NONX);
				else if (!onl[i])
					d_end(6'd0, C_OFFL);
				else if (rew[i] || dse[i])
					d_end(6'o01, C_NRDY);
				else if (f_wr && wrl[i])
					d_end(6'd0, C_FPT);
				else begin
					ph <= 2'd0;
					if (f_wr) begin
						if (pos_i == 29'd0)
							pe[i] <= (fn == F_WRP);
						st <= S_WHDR;
					end else
						st <= S_HDR;
					// (rev as it was a clock ago does not matter for the
					// time; the place is corrected at the beginning)
					gap_t <= i_pe ? T_GAPP[20:0] : T_GAPG[20:0];
					t_go  <= 1'b1; t_rw <= 1'b0; t_i <= i;
					t_sub <= (fn == F_WCR || fn == F_RDR);
					t_amt <= i_pe ? P_GAPP : P_GAPG;
				end
			end

			S_NCHK: begin
				// a non-data command
				rev <= (fn == F_SRR || fn == F_SFR || fn == F_SER);
				a   <= pos_i;
				o_1st <= 1'b1;
				if (n_cnt == 8'd0)
					n_set(8'd1);         // 0 and 1 are both once
				if (fn == F_NOOP) begin
					n_set(8'd0);
					n_end(6'd0, C_NOOP);
				end else if (fn == F_SNS) begin
					n_set(8'd0);
					n_end(6'd0, C_DONE);
					po_s  <= 1'b1;
					po_ds <= i_ds;
				end else if (fn == 5'd0 || fn > F_SFLE)
					n_end(6'o01, C_FLTA);
				else if (u[1])
					n_end(6'd0, C_NONX);
				else if (!onl[i])
					n_end(6'd0, C_OFFL);
				else if (rew[i] || dse[i])
					n_end(6'o01, C_NRDY);
				else if (fn == F_UNLD) begin
					// done as soon as it is given; the tape is gone
					onl[i] <= 1'b0;
					at_bot;
					n_set(8'd0);
					n_end(6'd0, C_DONE);
				end else if (fn == F_REW) begin
					n_set(8'd0);
					pos_set(29'd0);
					wrs[i] <= 1'b0;
					ltm[i] <= 1'b0;
					if (pos_i == 29'd0) begin
						at_bot;
						n_end(6'd0, C_DONE);
					end else begin
						rew[i]  <= 1'b1;
						rint[i] <= 1'b1;
						n_end(6'd0, C_RWDG);
					end
				end else if ((f_tm || f_cls || f_erg || fn == F_DSE) && wrl[i])
					n_end(6'd0, C_FPT);
				else begin
					ph    <= 2'd0;
					gap_t <= i_pe ? T_GAPP[20:0] : T_GAPG[20:0];
					t_go  <= 1'b1; t_rw <= 1'b0; t_i <= i;
					t_sub <= (fn == F_SRR || fn == F_SFR || fn == F_SER);
					t_amt <= i_pe ? P_GAPP : P_GAPG;
					if (f_tm || f_cls || f_erg || fn == F_DSE) begin
						if (pos_i == 29'd0 && fn != F_DSE)
							pe[i] <= ~fn[0];
						st <= f_erg ? S_ERG : (fn == F_DSE) ? S_WEOM : S_WHDR;
					end else
						st <= S_HDR;
				end
			end

			S_ERG: if (gap_t == 21'd0) begin
				// three inches of blank tape, count times
				move(P_ERG);
				gap_t <= T_ERG[20:0];
				n_set(n_cnt - 8'd1);
				if (n_last)
					st <= S_WEOM;
			end

			S_HDR: case (ph)
				// the length before the record, or, backwards, the one
				// after it
				2'd0: begin
					o_bot <= 1'b0;
					if (rev && a == 29'd0) begin
						o_bot <= 1'b1;
						st    <= S_OBJ0;
					end else begin
						if (rev)
							a <= a - 29'd1;
						ph <= 2'd1;
					end
				end
				2'd1: if (a_end) begin
						hw <= 32'hFFFFFFFF;
						ph <= 2'd0;
						st <= S_OBJ0;
					end else if (hit) begin
						b_adr <= {hit1, a[8:0]};
						ph    <= 2'd2;
					end else
						want;
				2'd2: ph <= 2'd3;
				default: begin
					hw <= rev ? {hw[23:0], b_q} : {b_q, hw[31:8]};
					if (!rev)
						a <= a + 29'd1;
					k  <= k + 3'd1;
					ph <= 2'd0;
					if (k == 3'd3)
						st <= S_OBJ0;
				end
				endcase

			S_OBJ0: begin
				k      <= 3'd0;
				o_tm   <= (hw == 32'd0);
				o_gap  <= (hw == 32'hFFFFFFFE);
				o_eom  <= (hw[31:24] == 8'hFF);
				o_long <= (hw[23:0] > {7'd0, bcx});
				o_shrt <= (hw[23:0] < {7'd0, bcx});
				cnt    <= hw[23:0];
				st     <= S_OBJ;
			end

			S_OBJ: if (gap_t == 21'd0) begin
				ph   <= 2'd0;
				x_hi <= 1'b0;
				tk   <= 8'd0;
				xrem <= o_long ? bcx : cnt[16:0];
				if (o_bot) begin
					at_bot;
					end_with(o_1st ? 6'o01 : 6'o02, C_BOT);
				end else if (o_gap)
					// erased tape: what is behind it
					st <= S_HDR;
				else if (o_eom) begin
					// nothing recorded from here on
					ltm[i] <= 1'b0;
					if (pos_i == 29'd0)
						end_with(6'o01, C_NCAP);
					else
						end_with(6'o10, C_BADT);
				end else if (o_tm) begin
					if (!(fn == F_SLEOT && ltm[i]))
						pos_set(a);
					ltm[i] <= !rev;
					o_1st  <= 1'b0;
					if (dt || f_rec)
						end_with(6'd0, C_TM);
					else if (fn == F_SLEOT) begin
						if (ltm[i]) begin
							// between the two
							ltm[i] <= 1'b0;
							n_set(8'd0);
							n_end(6'd0, C_DONE);
						end else begin
							gap;
							st <= S_HDR;
						end
					end else if (fn == F_SFLE && ltm[i])
						n_end(6'd0, C_LEOT);
					else
						n_step;
				end else begin
					ltm[i] <= 1'b0;
					if (rev && hw[0])
						a <= a - 29'd1;       // the padding
					st <= dt ? S_DATA : S_SKIP;
				end
			end

			S_DATA: case (ph)
				// a character at a time to the adapter
				2'd0: if (xrem == 17'd0)
						st <= S_SKIP;
					else if (tk == 8'd0) begin
						tk <= i_pe ? T_CHP - 1 : T_CHG - 1;
						move(p_chr);
						if (rev)
							a <= a - 29'd1;
						ph <= 2'd1;
					end
				2'd1: if (a_end) begin
						// a record the image does not have whole
						hw[31] <= 1'b1;
						ph <= 2'd3;
					end else if (hit) begin
						b_adr <= {hit1, a[8:0]};
						ph    <= 2'd2;
						// read the next sector ahead
						if (n_ok && !nx0 && !nx1) begin
							if (hit0 && free1) begin
								sl_tag1 <= n_tag; sl_st1 <= SL_RDREQ;
							end else if (hit1 && free0) begin
								sl_tag0 <= n_tag; sl_st0 <= SL_RDREQ;
							end
						end
					end else
						want;
				2'd2: ph <= 2'd3;
				default: begin
					if (!rev)
						a <= a + 29'd1;
					cnt  <= cnt - 24'd1;
					xrem <= xrem - 17'd1;
					ph   <= 2'd0;
					x_hi <= ~x_hi;
					if (!x_hi)
						x_word[7:0] <= b_q;
					if (x_hi || xrem == 17'd1) begin
						mb_sclk <= 1'b1;
						if (swap)
							mb_dr <= x_hi ? {x_word[7:0], b_q} : {b_q, 8'd0};
						else
							mb_dr <= x_hi ? {b_q, x_word[7:0]} : {8'd0, b_q};
					end
				end
				endcase

			S_SKIP: if (cnt == 24'd0) begin
				k  <= (hw[0] && !rev) ? 3'd5 : 3'd4;
				st <= S_TAIL;
			end else if (tk == 8'd0) begin
				tk  <= i_pe ? T_SKP - 1 : T_SKG - 1;
				move(p_chr);
				a   <= rev ? a - 29'd1 : a + 29'd1;
				cnt <= cnt - 24'd1;
			end

			S_TAIL: begin
				// the padding and the other length
				a <= rev ? a - 29'd1 : a + 29'd1;
				k <= k - 3'd1;
				if (k == 3'd1)
					st <= S_RECE;
			end

			S_RECE: begin
				o_1st <= 1'b0;
				pos_set(a);
				if (!dt) begin
					if (f_rec || f_eit)
						n_step;
					else begin
						gap;
						st <= S_HDR;
					end
				end else if (hw[31]) begin
					r_bc <= hw[15:0];
					d_end(6'o10, C_UNRD);
				end else if (o_long || o_shrt) begin
					r_bc <= hw[15:0];
					d_end(6'd0, o_long ? C_LONG : C_SHRT);
				end else begin
					if (r_rcnt != 6'd0)
						r_rcnt <= r_rcnt - 6'd1;
					more <= (r_rcnt != 6'd1);
					d_end(6'd0, i_eot ? C_EOT : C_DONE);
				end
			end

			S_XS: if (tk == 8'd0) begin
				// extended sense
				tk <= T_CHG - 1;
				if (xs_n == 5'd30) begin
					er_f <= 6'd0; er_c <= C_DONE;
					more <= 1'b0;
					st   <= S_EBL;
				end else begin
					mb_dr   <= xs_q;
					mb_sclk <= 1'b1;
					xs_n    <= xs_n + 5'd1;
				end
			end

			S_EBL: begin
				// the end of a record; RUN says whether the adapter
				// wants another
				ph <= 2'd0;
				k  <= 3'd0;
				if (!x_exc && more && mb_run) begin
					mb_ebl <= 1'b1;
					a <= pos_i;
					gap;
					st <= f_wr ? S_WHDR : S_HDR;
				end else if (!x_exc && mb_run)
					x_exc <= 1'b1;       // it does, but this was the last
				else begin
					mb_ebl <= 1'b1;
					x_occ  <= 1'b0;
					x_exc  <= 1'b0;
					dt     <= 1'b0;
					st     <= S_IDLE;
				end
			end

			S_WHDR: if (gap_t == 21'd0) begin
				// a record's length, or a tape mark
				if (a_end) begin
					w_quit(W_FULL);
				end else begin
					put(!dt ? 8'd0 : k == 3'd0 ? r_bc[7:0] :
					    k == 3'd1 ? r_bc[15:8] :
					    k == 3'd2 ? {7'd0, bcx[16]} : 8'd0);
					if (p_ok) begin
						k <= k + 3'd1;
						if (k == 3'd3) begin
							k    <= 3'd0;
							cnt  <= {7'd0, bcx};
							x_hi <= 1'b0;
							ph   <= 2'd0;
							if (dt)
								st <= S_WDAT;
							else if (f_cls) begin
								// two of them, the tape between them
								tm2 <= 1'b1;
								if (!tm2) begin
									pos_set(a + 29'd1);
									gap;
								end else
									st <= S_WEOM;
							end else begin
								pos_set(a + 29'd1);
								n_set(n_cnt - 8'd1);
								if (n_last)
									st <= S_WEOM;
								else
									gap;
							end
						end
					end
				end
			end

			S_WDAT: case (ph)
				// the data, a word from the adapter for two characters
				2'd0: if (tk == 8'd0) begin
						tk <= i_pe ? T_CHP - 1 : T_CHG - 1;
						move(p_chr);
						if (!x_hi) begin
							mb_sclk <= 1'b1;
							ph <= 2'd1;
						end else
							ph <= 2'd2;
					end
				2'd1: if (mb_wclk) begin
						x_word <= mb_dw;
						ph     <= 2'd2;
					end
				default: if (a_end) begin
						w_quit(W_FULL);
					end else begin
						put((x_hi ^ swap) ? x_word[15:8] : x_word[7:0]);
						if (p_ok) begin
							ph   <= 2'd0;
							x_hi <= ~x_hi;
							cnt  <= cnt - 24'd1;
							if (cnt == 24'd1)
								st <= r_bc[0] ? S_WPAD : S_WTRL;
						end
					end
				endcase

			S_WPAD: if (a_end) begin
				w_quit(W_FULL);
			end else begin
				put(8'd0);
				if (p_ok)
					st <= S_WTRL;
			end

			S_WTRL: if (a_end) begin
				w_quit(W_FULL);
			end else begin
				put(k == 3'd0 ? r_bc[7:0] : k == 3'd1 ? r_bc[15:8] :
				    k == 3'd2 ? {7'd0, bcx[16]} : 8'd0);
				if (p_ok) begin
					k <= k + 3'd1;
					if (k == 3'd3) begin
						k  <= 3'd0;
						pos_set(a + 29'd1);
						st <= S_WEOM;
					end
				end
			end

			S_WEOM: if (k[2] || a_end)
				// the end of what is recorded; at the image's end no
				// mark is needed
				st <= S_WFL;
			else begin
				put(8'hFF);
				if (p_ok)
					k <= k + 3'd1;
			end

			S_WFL: begin
				// everything on the card first, so that a finished
				// command is on the tape, as on the drive
				wrs[i] <= 1'b1;
				ltm[i] <= f_tm && !dt;
				k      <= 3'd0;
				if (sl_st0 == SL_FILL) sl_st0 <= SL_DIRTY;
				if (sl_st1 == SL_FILL) sl_st1 <= SL_DIRTY;
				if (free0 && free1 && !sd_busy)
					st <= S_WEND;
			end

			S_WEND: begin
				if (wfin == W_QUIET)
					st <= S_IDLE;
				else if (wfin == W_FULL)
					end_with(6'o10, dt ? C_EOTE : C_BADT);
				else if (dt) begin
					if (r_rcnt != 6'd0)
						r_rcnt <= r_rcnt - 6'd1;
					more <= (r_rcnt != 6'd1);
					d_end(6'd0, i_eot ? C_EOT : C_DONE);
				end else if (fn == F_DSE) begin
					// the rest of the tape beside everything else
					dse[i]  <= 1'b1;
					rint[i] <= 1'b1;
					pos_set(29'd0);
					wrs[i]  <= 1'b0;
					n_set(8'd0);
					st      <= S_IDLE;
				end else begin
					if (f_cls)
						n_set(8'd0);
					n_end(6'd0, i_eot ? C_EOT : C_DONE);
				end
			end

			default: st <= S_IDLE;
			endcase

			/* ------------------- the adapter's EXC ends a transfer */
			if (x_occ && mb_exci && st != S_EBL) begin
				mb_ebl <= 1'b1;
				x_occ  <= 1'b0;
				x_exc  <= 1'b0;
				d_new  <= 1'b0;
				dt     <= 1'b0;
				er_f   <= 6'd0;
				er_c   <= C_RTRY;
				if (dt) begin
					if (w_st) w_quit(W_QUIET);
					else      st <= S_IDLE;
				end
			end

			/* ------------------------ Massbus INIT, or TM CLR */
			if (clr) begin
				ata <= 1'b0; po_v <= 1'b0; d_new <= 1'b0;
				n_new <= 4'd0; n_act <= 4'd0; rint <= 2'b00;
				ev_rew <= 2'b00; ev_onl <= 2'b00;
				er_f <= 6'd0; er_c <= 6'd0; ne_f <= 6'd0; ne_c <= 6'd0;
				x_occ <= 1'b0; x_exc <= 1'b0; dt <= 1'b0;
				ilr <= 1'b0; rdy <= 1'b0;
				if (mb_init)
					hold <= 1'b0;
				ini_t <= T_INI[19:0];
				if (w_st && wfin != W_QUIET) w_quit(W_QUIET);
				else if (!w_st)              st <= S_IDLE;
			end
		end

		/* ------------------------------ a tape loaded or taken away */
		for (j = 0; j < 2; j = j + 1)
			if (img_mounted[j]) begin
				if (j == 0) begin
					siz0 <= (img_size[63:29] != 35'd0) ? 29'h1FFFFFFF : img_size[28:0];
					pos0 <= 29'd0; tps0 <= 28'd0;
				end else begin
					siz1 <= (img_size[63:29] != 35'd0) ? 29'h1FFFFFFF : img_size[28:0];
					pos1 <= 29'd0; tps1 <= 28'd0;
				end
				onl[j] <= (img_size != 64'd0);
				wrl[j] <= img_readonly;
				pe[j]  <= 1'b0;
				rew[j] <= 1'b0; dse[j] <= 1'b0; rint[j] <= 1'b0;
				wrs[j] <= 1'b0; ltm[j] <= 1'b0; ev_rew[j] <= 1'b0;
				if (t_i == j)
					t_go <= 1'b0;
				ev_onl[j] <= !rst && rdy && (img_size != 64'd0);
				if (sl_tag0[20] == j) sl_st0 <= SL_EMPTY;
				if (sl_tag1[20] == j) sl_st1 <= SL_EMPTY;
				if (sd_busy && (sd_slot ? sl_tag1[20] : sl_tag0[20]) == j)
					sd_stale <= 1'b1;
				if (!rst && st != S_IDLE && u == j) begin
					// in the middle of a command
					if (dt) begin
						er_f <= 6'd0; er_c <= C_OFFL;
						x_exc <= 1'b1; more <= 1'b0;
						st <= S_EBL;
					end else if (wfin == W_QUIET)
						st <= S_IDLE;
					else
						n_end(6'd0, C_OFFL);
				end
			end

		/* ---------------------------------------- the SD card side */
		if (!sd_busy) begin
			if (sl_st0 == SL_DIRTY || sl_st1 == SL_DIRTY) begin
				if (sl_st0 == SL_DIRTY) begin
					sd_slot <= 1'b0;
					sd_lba  <= {12'd0, sl_tag0[19:0]};
					sd_wr[sl_tag0[20]] <= 1'b1;
					sl_st0  <= SL_WRING;
				end else begin
					sd_slot <= 1'b1;
					sd_lba  <= {12'd0, sl_tag1[19:0]};
					sd_wr[sl_tag1[20]] <= 1'b1;
					sl_st1  <= SL_WRING;
				end
				sd_busy  <= 1'b1;
				sd_stale <= 1'b0;
			end else if (sl_st0 == SL_RDREQ) begin
				sd_slot <= 1'b0;
				sd_lba  <= {12'd0, sl_tag0[19:0]};
				sd_rd[sl_tag0[20]] <= 1'b1;
				sl_st0  <= SL_RDING;
				sd_busy  <= 1'b1;
				sd_stale <= 1'b0;
			end else if (sl_st1 == SL_RDREQ) begin
				sd_slot <= 1'b1;
				sd_lba  <= {12'd0, sl_tag1[19:0]};
				sd_rd[sl_tag1[20]] <= 1'b1;
				sl_st1  <= SL_RDING;
				sd_busy  <= 1'b1;
				sd_stale <= 1'b0;
			end
		end else if (sd_ackd) begin
			sd_rd <= 2'b00;
			sd_wr <= 2'b00;
		end else if (sd_rd == 2'b00 && sd_wr == 2'b00) begin
			// the HPS is done with it
			sd_busy <= 1'b0;
			if (sd_slot) sl_st1 <= sd_stale ? SL_EMPTY : SL_VALID;
			else         sl_st0 <= sd_stale ? SL_EMPTY : SL_VALID;
		end
	end

	initial begin
		dem_q = 1'b0;
		sd_rd = 2'b00; sd_wr = 2'b00; sd_busy = 1'b0; sd_stale = 1'b0;
		sd_slot = 1'b0;
		sl_st0 = SL_EMPTY; sl_st1 = SL_EMPTY;
		sl_tag0 = 21'd0; sl_tag1 = 21'd0;
	end

endmodule

`default_nettype wire
