//============================================================================
//  vax_csl.v - the VAX 8600's console module (L0201, "CSL"): a T-11 with
//  256 KB of memory that runs DEC's own console software, RT-11FB and the
//  console program, from the console pack (the RL02).
//
//  What the console software sees (octal addresses of the T-11), found out
//  from the software itself and from DEC's descriptions: VAX 8600/8650
//  Console Software Specification (EY-4818E-DX-0001), VAX 8600 Fault
//  Isolation manual (EK-8600S-MM-004), RLV12 Disk Controller User's Guide
//  (EK-RLV12-UG):
//
//    000000-163777  memory, 256 KB behind a map of 16 pages of 4 KB:
//    176000-176017  the map, a 6-bit physical page for each 4 KB page of
//                   the T-11's space; on while MCSR0<3> (176040) is set
//    164000-173777  the PROM (8 KB in two segments): power-up tests, the
//                   ROM> command loop, the bootstrap
//    174000-174043  the CBUS RAM, which the E-box shares: TXDB, TXCS, RXCS,
//                   RXDB, STXCS, STXDB, TODR and the packets to and from
//                   the console support microcode (CSM)
//    174400-174403  the serial diagnostic bus (SDB): control stores,
//                   visibility signals, the clock module, the front panel
//    175000-175007  the time of year clock (an Am9513)
//    175400-175427  three PCIs (2661): the console terminal, the remote
//                   port, the environmental monitoring module (EMM)
//    176020-176043  the machine's serial number and the module's four
//                   control and status registers, MCSR0-3
//    176400-176407  the Q-bus adapter, with the RLV12 at 174400 behind it
//
//  Built out of logic here: the memory, the map, and what the SDB shifts.
//  Everything else is played by the module's own firmware (rtl/mister/
//  cslfw.s), which runs on the same processor in its second register set
//  (t11.v, context 1). The registers of the I/O page are cells of a small
//  memory; each cell has two marks, "watched on write" and "watched on
//  read". When the console software touches a watched cell, the firmware
//  runs before the software's next instruction: it finds the address and
//  the data in EVWA and EVWD (EVRA for a read), does what the hardware
//  would have done, and leaves in the cells what the software will read. An
//  instruction fetched from the PROM's addresses, or a HALT, stops the
//  software, and the firmware goes on from there as the PROM would.
//
//  The firmware's own registers (160000-160077, words; context 1 only):
//
//    00 EV    events: 0 watched write, 1 watched read, 2 the T-11 stopped,
//             3 a millisecond, 4 a character from the terminal, 5 the
//             terminal takes a character, 6 the CPU wrote TXCS or TXDB, 7
//             the CPU wrote RXCS or read RXDB, 8 the CPU wrote STXCS, 9 the
//             CPU wrote CRBT, 10 the CPU is halted, 11 the CPU's console
//             port is free, 12 the disk is free, 13 another pack.
//             0, 1: reading EVWA, EVRA clears them; 2, 3, 6-9, 13: writing
//             a 1; 4, 5, 10-12: they are levels
//    02 EVM   the events that wake the firmware (it can be read back)
//    04 EVWA  the watched write's address<10:0>, <15> a byte
//    06 EVWD  its data
//    10 EVRA  the watched read's address<10:0>
//    12 GO    <0> the T-11 runs (a stop clears it)
//    14 IRQ   the T-11's interrupt: <10:8> priority, <7:0> vector
//    16 PSW0  the T-11's PSW
//    20 SDBL  the last 16 bits the SDB shifted one by one (the last is <0>)
//    22 SDBH  <2:0> the 3 before those; <15:8> the byte in 174401
//    24 SDSR  the last two bytes it shifted out by eights
//    26 SDCK  a check sum of the bytes for the E-box control store
//             (channel 16, control 1): each time rotated left, plus the
//             byte; a write clears it
//    30, 32   VA: the address for the CPU's console port, low and high
//    34, 36   VD: its data, both ways
//    40 VC    write: <1:0> 0 physical memory, 1 virtual, 2 general
//             register, 3 processor register, <2> write, <3> go on with the
//             next longwords up to the end of the 256 KB (a fill), <5:4> 0
//             a longword, 1 a word, 2 a byte; it starts the operation.
//             Read: <7:0> the CPU's halt code, <8> it is halted
//    42 VGO   write: <0> the CPU goes on, <1> with it: one instruction, <2>
//             stop it, <4> while set TODR stands still
//    44 CTY   the terminal: read takes the character, write sends one
//    46 DLBA  the block of the console pack
//    50 DCMD  write: <0> read it, <1> write it; read: <0> a pack is in the
//             drive, <1> read only, <2> the WRITE PROT button; <15:3> its
//             size, in units of 8 blocks (all ones: more)
//    52 VTX   read: <7:0> TXDB, <11:8> the enable mask, <15> TXDB written;
//             write: <3:0> the line offered next, TXCS<11:8>, with TXCS<7>
//    54 VRX   read: <3:0> RXCS<19:16>, <7> RXDB is full; write: RXDB:
//             <15:12> the carriers, <11:8> the line, <7:0> the byte
//    56 VSTA  read: STXCS<23:8>, the block; write: <7:0> STXCS<31:24>, the
//             answer, with RDY
//    60 VSTF  read: <3:0> STXCS<3:0>, the function
//    62 VSTD  STXDB, both ways
//    64 PANEL the switches: <7:4> Halt, Boot, Restart/Halt, Restart/Boot,
//             <3:0> -Local/Disable, -Local, -Remote/Disable, -Remote.
//             Write: <3:0> the lights, 0 is on: VAX STATE, REMOTE ENABLE,
//             REMOTE ACTIVE, ALERT
//    66, 70   the time of year, in TODR's form
//    1000-1777  the block buffer, 512 bytes
//
//  Its memory, 000000-037777, is one block of memory with the firmware in
//  it at power-up. 174000-177777 are the T-11's cells, without the marks;
//  the T-11's memory and registers it reaches with MFPI and MTPI.
//
//  Written for the MiSTer port of r-vax.
//  SPDX-License-Identifier: BSD-2-Clause
//============================================================================

`default_nettype none

module vax_csl #(
	parameter CLK_HZ = 50000000,
	// the firmware, low and high bytes, and which cells of the I/O page it
	// watches: made by tools/mkcslfw.py
`ifdef MISTER
	parameter FW_LO  = "rtl/mister/cslfw_lo.hex",
	parameter FW_HI  = "rtl/mister/cslfw_hi.hex",
	parameter MARKS  = "rtl/mister/cslmarks.hex"
`else
	parameter FW_LO  = "cslfw_lo.hex",
	parameter FW_HI  = "cslfw_hi.hex",
	parameter MARKS  = "cslmarks.hex"
`endif
) (
	input             clk,
	input             rst,

	// the front panel and what the machine is told from outside
	input       [7:0] panel,
	output reg  [3:0] leds,          // 0: on
	input      [31:0] toy,

	// the console terminal's line
	input       [7:0] rx_data,
	input             rx_rdy,
	output reg        rx_take,
	output reg  [7:0] tx_data,
	output reg        tx_wr,
	input             tx_rdy,

	// the CPU's console port (cpu.v)
	output reg [31:0] v_adr,
	output reg [31:0] v_wdat,
	output reg        v_we,
	output reg        v_stb,
	output reg        v_pmem,
	output reg        v_vmem,
	output reg        v_reg,
	output reg        v_ipr,
	output reg  [1:0] v_size,        // opcodes.vh: 0 byte, 1 word, 2 longword
	input      [31:0] v_rdat,
	input             v_ack,
	output reg        v_cont,
	output reg        v_step,
	input             v_halted,
	input       [7:0] v_haltpos,
	output reg        v_halt,        // stop the CPU, one clock
	output reg        v_todrhold,

	// the CPU's console registers (cons86.v, vax_stx.v)
	input       [7:0] tx_db,
	input       [3:0] tx_mask,
	input             tx_ev,         // TXCS or TXDB written, one clock
	input             tx_dbev,       // TXDB, with it
	output reg  [3:0] tx_id,
	output reg        tx_set,        // TXCS<11:8> := tx_id, TXCS<7> := 1
	input       [3:0] rx_dtr,
	input             rx_full,
	input             rx_ev,         // RXCS written or RXDB read
	output reg [15:0] rx_val,
	output reg        rx_set,        // RXDB := rx_val, RXCS<7> := 1
	input      [15:0] st_blk,
	input       [3:0] st_fn,
	input      [15:0] st_dbi,
	input             st_ev,         // STXCS written: a request
	output reg  [7:0] st_ans,
	output reg        st_set,        // STXCS<31:24> := st_ans, <7> := 1
	output reg [15:0] st_dbo,
	output reg        st_dbset,
	input             crbt_ev,       // CRBT written

	// the console pack's image (hps_io block device, 512-byte blocks)
	output reg [31:0] sd_lba,
	output reg        sd_rd,
	output reg        sd_wr,
	input             sd_ack,
	input       [8:0] sd_buff_addr,
	input       [7:0] sd_buff_dout,
	input             sd_buff_wr,
	output      [7:0] sd_buff_din,
	input             img_mounted,
	input             img_readonly,
	input      [63:0] img_size,
	input             wprot,
	output            active
);

	// ------------------------------------------------------- the processor
	reg         go0;
	wire        ctx, halt0, stb, we, alt, fetch;
	wire  [1:0] be;
	wire [15:0] adr, dout;
	reg  [15:0] din;
	reg         rdy;                // the second clock of an access
	reg   [2:0] irq_pri;
	reg   [7:2] irq_vec;
	reg         psw0_we;
	reg   [7:0] psw0_wd;
	wire  [7:0] psw0_q;
	wire        ev1;
	wire        ack = stb && rdy;

	t11 t11 (
		.clk     (clk),
		.rst     (rst),
		.go0     (go0),
		.ev1     (ev1),
		.start1  (1'b0),
		.ctx     (ctx),
		.halt0   (halt0),
		.irq_pri (irq_pri),
		.irq_vec (irq_vec),
		.psw0_we (psw0_we),
		.psw0_wd (psw0_wd),
		.psw0_q  (psw0_q),
		.adr     (adr),
		.stb     (stb),
		.we      (we),
		.be      (be),
		.dout    (dout),
		.alt     (alt),
		.fetch   (fetch),
		.ack     (ack),
		.din     (din)
	);

	initial rdy = 1'b0;
	always @(posedge clk)
		rdy <= stb && !rdy && !rst;

	// ---------------------------------------------------------- the spaces
	wire        c0     = !ctx || alt;               // the T-11's space
	wire        top    = &adr[15:13] && adr[12:11] != 2'b00;
	wire        s_ram  = c0 && !top;
	wire        s_prom = c0 && top && !(&adr[12:11]);
	wire        s_cell = &adr[15:11];               // both contexts
	wire        s_fw   = !c0 && adr[15:14] == 2'd0;
	wire        s_reg  = !c0 && adr[15:9] == 7'b1110000;
	wire        s_buf  = !c0 && adr[15:9] == 7'b1110001;
	wire        first  = stb && !rdy;               // an access's first clock
	wire        wr     = first && we;

	// ------------------------------------------------ the map, the memory
	(* ramstyle = "MLAB, no_rw_check" *) reg [5:0] map [0:15];
	reg         map_on;
	integer i;
	initial begin
		map_on = 1'b0;
		for (i = 0; i < 16; i = i + 1) map[i] = 6'd0;
	end
	wire        map_a  = s_cell && adr[10:4] == 7'o100;     // 176000-17
	wire        map_wr = wr && map_a && c0;
	wire  [3:0] map_i  = map_a ? adr[3:0] : adr[15:12];
	wire  [5:0] map_q  = map[map_i];
	// one page a clock: a word at an even address writes two of them
	reg         map_w2;
	reg   [3:0] map_i2;
	reg   [5:0] map_d2;
	wire  [3:0] map_wa = map_w2 ? map_i2 : adr[3:0];
	wire  [5:0] map_wd = map_w2 ? map_d2 : be[0] ? dout[5:0] : dout[13:8];
	always @(posedge clk)
		if (map_wr || map_w2)
			map[map_wa] <= map_wd;
	always @(posedge clk) begin
		map_w2 <= map_wr && (&be);
		map_i2 <= adr[3:0] | 4'd1;
		map_d2 <= dout[13:8];
		if (wr && s_cell && adr[10:0] == 11'o2040 && be[0])
			map_on <= dout[3];
		if (rst)
			map_on <= 1'b0;
	end

	wire [16:0] ram_a = { map_on ? map_q : { 2'b00, adr[15:12] }, adr[11:1] };
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] ram0 [0:131071];
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] ram1 [0:131071];
	reg  [15:0] ram_q;
	always @(posedge clk) begin
		if (wr && s_ram && be[0]) ram0[ram_a] <= dout[7:0];
		ram_q[7:0] <= ram0[ram_a];
	end
	always @(posedge clk) begin
		if (wr && s_ram && be[1]) ram1[ram_a] <= dout[15:8];
		ram_q[15:8] <= ram1[ram_a];
	end

	// ------------------------------------------------- the firmware's memory
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] fw0 [0:8191];
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] fw1 [0:8191];
	initial begin
		$readmemh(FW_LO, fw0);
		$readmemh(FW_HI, fw1);
	end
	reg  [15:0] fw_q;
	always @(posedge clk) begin
		if (wr && s_fw && be[0]) fw0[adr[13:1]] <= dout[7:0];
		fw_q[7:0] <= fw0[adr[13:1]];
	end
	always @(posedge clk) begin
		if (wr && s_fw && be[1]) fw1[adr[13:1]] <= dout[15:8];
		fw_q[15:8] <= fw1[adr[13:1]];
	end

	// ------------------------------------------ the I/O page's cells
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] cell0 [0:1023];
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] cell1 [0:1023];
	reg  [15:0] cell_q;
	always @(posedge clk) begin
		if (wr && s_cell && be[0]) cell0[adr[10:1]] <= dout[7:0];
		cell_q[7:0] <= cell0[adr[10:1]];
	end
	always @(posedge clk) begin
		if (wr && s_cell && be[1]) cell1[adr[10:1]] <= dout[15:8];
		cell_q[15:8] <= cell1[adr[10:1]];
	end

	// the marks: <1:0> watched on write (odd, even byte), <3:2> on read
	(* ramstyle = "M10K" *) reg [3:0] marks [0:1023];
	initial $readmemh(MARKS, marks);
	reg   [3:0] mark_q;
	always @(posedge clk)
		mark_q <= marks[adr[10:1]];

	// --------------------------------------------- the serial diagnostic bus
	reg   [7:0] sdb_dat, sdb_sel;           // copies of 174401, 174402
	reg  [18:0] sdb_bits;
	reg  [15:0] sdb_sr, sdb_ck;
	wire        cw       = wr && s_cell && !ctx;
	// a command is a byte written to 174403; a word to 174402 only puts the
	// two registers back
	wire        sdb_wr   = cw && adr[10:1] == 10'o201 && be[1];
	wire        sdb_cmd  = sdb_wr && !be[0];
	wire  [2:0] sdb_c    = dout[10:8];
	wire  [4:0] sdb_ch   = sdb_sel[7:3];
	// channels whose doings the firmware follows: the clock module (07), the
	// memory configuration (12, 24), the E-box control store (16), the micro
	// PC (17), the front panel (34)
	wire        sdb_hot  = sdb_ch == 5'o07 || sdb_ch == 5'o12 ||
	                       sdb_ch == 5'o16 || sdb_ch == 5'o17 ||
	                       sdb_ch == 5'o24 || sdb_ch == 5'o34;
	// what goes out byte by byte, and the E-box control store's address bit
	// by bit, is only collected; the clock module acts on single shifts
	reg   [1:0] sdb_ie;                     // the CPU interrupts' enables
	wire        sdb_quiet = dout[12:11] == sdb_ie && (be[0] || sdb_c == 3'd2 ||
	                        (sdb_c == 3'd6 && sdb_ch != 5'o07) ||
	                        (!sdb_hot && sdb_c != 3'd1));
	reg         sdb_q;                      // no event for this command
	always @(posedge clk) begin
		// the firmware leaves here what comes in
		if (wr && s_cell && adr[10:1] == 10'o200 && be[1])
			sdb_dat <= dout[15:8];
		if (cw && adr[10:1] == 10'o201 && be[0])
			sdb_sel <= dout[7:0];
		if (first)
			sdb_q <= sdb_wr && sdb_quiet;
		if (sdb_wr)
			sdb_ie <= dout[12:11];
		if (sdb_cmd && sdb_c == 3'd2) begin
			sdb_sr <= { sdb_sr[7:0], sdb_dat };
			if (sdb_sel == { 5'o16, 3'd1 })
				sdb_ck <= { sdb_ck[14:0], sdb_ck[15] } + { 8'd0, sdb_dat };
		end
		if (sdb_cmd && sdb_c == 3'd6)
			sdb_bits <= { sdb_bits[17:0], sdb_dat[7] };
		if (rg_wr && rg == 5'o13)
			sdb_ck <= 16'd0;
	end

	// ------------------------------------------------------------- events
	reg         ev_w, ev_r, ev_stop, ev_ms, ev_tx, ev_rx, ev_st, ev_crbt,
	            ev_pack;
	reg  [15:0] evm;
	reg  [11:0] evw_a;
	reg  [15:0] evw_d;
	reg  [10:0] evr_a;
	wire        v_busy, d_busy;
	wire [15:0] ev = { 2'b00, ev_pack, !d_busy, !v_busy,
	                   v_halted && !v_cont,
	                   ev_crbt, ev_st, ev_rx, ev_tx, tx_rdy && !tx_wr, rx_rdy,
	                   ev_ms, ev_stop, ev_r, ev_w };
	assign ev1 = |(ev & evm);

	reg  [15:0] ms_cnt;
	/* verilator lint_off WIDTHTRUNC */
	localparam [15:0] MS = CLK_HZ / 1000 - 1;
	/* verilator lint_on WIDTHTRUNC */

	wire        cell_ack = ack && s_cell && !ctx && !fetch;
	wire        hit_w = cell_ack && we && |(mark_q[1:0] & be) && !sdb_q;
	wire        hit_r = cell_ack && !we && |(mark_q[3:2] & be);

	// the firmware's registers
	wire  [4:0] rg    = adr[5:1];
	wire        rg_wr = wr && s_reg;
	wire        rg_rd = ack && s_reg && !we;        // at its end

	initial begin
		go0 = 1'b0; ev_w = 1'b0; ev_r = 1'b0; ev_stop = 1'b0; ev_ms = 1'b0;
		ev_tx = 1'b0; ev_rx = 1'b0; ev_st = 1'b0; ev_crbt = 1'b0;
		ev_pack = 1'b0; evm = 16'd0;
		ms_cnt = 16'd0; irq_pri = 3'd0; psw0_we = 1'b0; leds = 4'hF;
	end
	always @(posedge clk) begin
		psw0_we <= 1'b0;
		ms_cnt <= ms_cnt == MS ? 16'd0 : ms_cnt + 16'd1;
		if (rg_wr)
			case (rg)
			5'o00: begin
				if (dout[2]) ev_stop <= 1'b0;
				if (dout[3]) ev_ms <= 1'b0;
				if (dout[6]) ev_tx <= 1'b0;
				if (dout[7]) ev_rx <= 1'b0;
				if (dout[8]) ev_st <= 1'b0;
				if (dout[9]) ev_crbt <= 1'b0;
				if (dout[13]) ev_pack <= 1'b0;
			end
			5'o01: evm <= dout;
			5'o05: go0 <= dout[0];
			5'o06: begin irq_pri <= dout[10:8]; irq_vec <= dout[7:2]; end
			5'o07: begin psw0_we <= 1'b1; psw0_wd <= dout[7:0]; end
			5'o32: leds <= dout[3:0];
			default: ;
			endcase
		if (rg_rd && rg == 5'o02) ev_w <= 1'b0;
		if (rg_rd && rg == 5'o04) ev_r <= 1'b0;
		if (hit_w) begin
			ev_w  <= 1'b1;
			evw_a <= { !(&be), adr[10:0] };
			evw_d <= dout;
		end
		if (hit_r) begin
			ev_r  <= 1'b1;
			evr_a <= adr[10:0];
		end
		if (halt0) begin
			ev_stop <= 1'b1;
			go0 <= 1'b0;
		end
		if (ms_cnt == MS) ev_ms <= 1'b1;
		if (tx_ev) ev_tx <= 1'b1;
		if (rx_ev) ev_rx <= 1'b1;
		if (st_ev) ev_st <= 1'b1;
		if (crbt_ev) ev_crbt <= 1'b1;
		if (img_mounted) ev_pack <= 1'b1;
		if (rst) begin
			go0 <= 1'b0;
			ev_w <= 1'b0; ev_r <= 1'b0; ev_stop <= 1'b0; ev_ms <= 1'b0;
			ev_tx <= 1'b0; ev_rx <= 1'b0; ev_st <= 1'b0; ev_crbt <= 1'b0;
			evm <= 16'd0;
			irq_pri <= 3'd0;
			leds <= 4'h0;           // on until the PROM's tests pass
		end
	end

	// ------------------------------------------------ the CPU's console port
	reg   [1:0] v_st;               // 0 free, 1 asked, 2 until ack goes away
	reg         v_fill;
	wire [16:0] v_next = { 1'b0, v_adr[17:2] } + 17'd1;
	initial begin
		v_st = 2'd0; v_stb = 1'b0; v_we = 1'b0; v_pmem = 1'b0; v_vmem = 1'b0;
		v_reg = 1'b0; v_ipr = 1'b0; v_cont = 1'b0; v_step = 1'b0;
		v_halt = 1'b0; v_todrhold = 1'b0;
		v_fill = 1'b0; v_size = 2'd2;
	end
	assign v_busy = v_st != 2'd0 || v_cont;
	always @(posedge clk) begin
		v_halt <= 1'b0;
		if (rg_wr)
			case (rg)
			5'o14: v_adr[15:0]  <= dout;
			5'o15: v_adr[31:16] <= dout;
			5'o16: v_wdat[15:0] <= dout;
			5'o17: v_wdat[31:16] <= dout;
			5'o20: begin
				v_pmem <= dout[1:0] == 2'd0;
				v_vmem <= dout[1:0] == 2'd1;
				v_reg  <= dout[1:0] == 2'd2;
				v_ipr  <= dout[1:0] == 2'd3;
				v_we   <= dout[2];
				v_fill <= dout[3];
				v_size <= 2'd2 - dout[5:4];
				v_stb  <= 1'b1;
				v_st   <= 2'd1;
			end
			5'o21: begin
				v_cont <= dout[0];
				v_step <= dout[1];
				v_halt <= dout[2];
				v_todrhold <= dout[4];
			end
			default: ;
			endcase
		if (v_st == 2'd1 && v_ack) begin
			if (!v_we)
				v_wdat <= v_rdat;
			v_stb <= 1'b0;
			if (!v_fill) begin
				v_we <= 1'b0;
				v_pmem <= 1'b0; v_vmem <= 1'b0;
				v_reg <= 1'b0; v_ipr <= 1'b0;
			end
			v_st <= 2'd2;
		end
		if (v_st == 2'd2 && !v_ack) begin
			v_st <= 2'd0;
			if (v_fill) begin
				v_adr[17:2] <= v_next[15:0];
				if (v_next[16]) begin
					v_fill <= 1'b0;
					v_we <= 1'b0;
					v_pmem <= 1'b0;
				end else begin
					v_stb <= 1'b1;
					v_st <= 2'd1;
				end
			end
		end
		if (v_cont && !v_halted)
			v_cont <= 1'b0;
		if (rst) begin
			v_st <= 2'd0; v_stb <= 1'b0; v_we <= 1'b0; v_cont <= 1'b0;
			v_pmem <= 1'b0; v_vmem <= 1'b0; v_reg <= 1'b0; v_ipr <= 1'b0;
			v_todrhold <= 1'b0; v_fill <= 1'b0;
		end
	end

	// ------------------------------ the terminal, the CPU's registers
	reg         tx_new;
	initial begin
		rx_take = 1'b0; tx_wr = 1'b0; tx_set = 1'b0; rx_set = 1'b0;
		st_set = 1'b0; st_dbset = 1'b0; tx_new = 1'b0;
	end
	always @(posedge clk) begin
		rx_take  <= rg_rd && rg == 5'o22;
		tx_wr    <= rg_wr && rg == 5'o22;
		tx_set   <= rg_wr && rg == 5'o25;
		rx_set   <= rg_wr && rg == 5'o26;
		st_set   <= rg_wr && rg == 5'o27;
		st_dbset <= rg_wr && rg == 5'o31;
		if (rg_wr) begin
			if (rg == 5'o22) tx_data <= dout[7:0];
			if (rg == 5'o25) tx_id <= dout[3:0];
			if (rg == 5'o26) rx_val <= dout;
			if (rg == 5'o27) st_ans <= dout[7:0];
			if (rg == 5'o31) st_dbo <= dout;
		end
		if (tx_dbev) tx_new <= 1'b1;
		else if (tx_set) tx_new <= 1'b0;
	end

	// ------------------------------------------------------ the console pack
	reg         mol, wrl;
	reg  [12:0] nblk;
	reg         d_run;
	initial begin
		mol = 1'b0; wrl = 1'b0; nblk = 13'd0;
		sd_rd = 1'b0; sd_wr = 1'b0; d_run = 1'b0; sd_lba = 32'd0;
	end
	assign d_busy = d_run;
	assign active = d_run;
	// not reset: a transfer the HPS has begun ends
	always @(posedge clk) begin
		if (img_mounted) begin
			mol  <= img_size != 64'd0;
			wrl  <= img_readonly;
			nblk <= |img_size[63:25] ? 13'h1FFF : img_size[24:12];
		end
		if (rg_wr && rg == 5'o23)
			sd_lba <= { 16'd0, dout };
		if (rg_wr && rg == 5'o24) begin
			sd_rd <= dout[0];
			sd_wr <= dout[1];
			d_run <= 1'b1;
		end else if (sd_rd || sd_wr) begin
			if (sd_ack) begin
				sd_rd <= 1'b0;
				sd_wr <= 1'b0;
			end
		end else if (d_run && !sd_ack)
			d_run <= 1'b0;
	end

	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] buf0 [0:255];
	(* ramstyle = "M10K, no_rw_check" *) reg [7:0] buf1 [0:255];
	reg   [7:0] hq0, hq1;
	reg         hsel;
	reg  [15:0] buf_q;
	always @(posedge clk) begin
		if (sd_ack && sd_buff_wr && !sd_buff_addr[0])
			buf0[sd_buff_addr[8:1]] <= sd_buff_dout;
		hq0 <= buf0[sd_buff_addr[8:1]];
	end
	always @(posedge clk) begin
		if (sd_ack && sd_buff_wr && sd_buff_addr[0])
			buf1[sd_buff_addr[8:1]] <= sd_buff_dout;
		hq1 <= buf1[sd_buff_addr[8:1]];
	end
	always @(posedge clk) hsel <= sd_buff_addr[0];
	assign sd_buff_din = hsel ? hq1 : hq0;
	always @(posedge clk) begin
		if (wr && s_buf && be[0]) buf0[adr[8:1]] <= dout[7:0];
		buf_q[7:0] <= buf0[adr[8:1]];
	end
	always @(posedge clk) begin
		if (wr && s_buf && be[1]) buf1[adr[8:1]] <= dout[15:8];
		buf_q[15:8] <= buf1[adr[8:1]];
	end

	// ------------------------------------------------------------- reading
	reg  [15:0] rg_q;
	always @(posedge clk)
		case (rg)
		5'o00: rg_q <= ev;
		5'o01: rg_q <= evm;
		5'o02: rg_q <= { evw_a[11], 4'd0, evw_a[10:0] };
		5'o03: rg_q <= evw_d;
		5'o04: rg_q <= { 5'd0, evr_a };
		5'o05: rg_q <= { 15'd0, go0 };
		5'o07: rg_q <= { 8'd0, psw0_q };
		5'o10: rg_q <= sdb_bits[15:0];
		5'o11: rg_q <= { sdb_dat, 5'd0, sdb_bits[18:16] };
		5'o12: rg_q <= sdb_sr;
		5'o13: rg_q <= sdb_ck;
		5'o16: rg_q <= v_wdat[15:0];
		5'o17: rg_q <= v_wdat[31:16];
		5'o20: rg_q <= { 7'd0, v_halted, v_haltpos };
		5'o22: rg_q <= { 8'd0, rx_data };
		5'o24: rg_q <= { nblk, wprot, wrl, mol };
		5'o25: rg_q <= { tx_new, 3'd0, tx_mask, tx_db };
		5'o26: rg_q <= { 8'd0, rx_full, 3'd0, rx_dtr };
		5'o27: rg_q <= st_blk;
		5'o30: rg_q <= { 12'd0, st_fn };
		5'o31: rg_q <= st_dbi;
		5'o32: rg_q <= { 8'd0, panel };
		5'o33: rg_q <= toy[15:0];
		5'o34: rg_q <= toy[31:16];
		default: rg_q <= 16'd0;
		endcase

	always @* begin
		if (s_cell)      din = cell_q;
		else if (s_ram)  din = ram_q;
		else if (s_fw)   din = fw_q;
		else if (s_buf)  din = buf_q;
		else if (s_prom) din = { 15'd0, !fetch }; // a HALT if it is fetched;
		                                          // read, its version
		else             din = rg_q;
	end

endmodule

`default_nettype wire
