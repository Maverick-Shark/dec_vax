//============================================================================
//
//  DEC VAX (r-vax) for MiSTer - emu top level.
//
//  r-vax VAX CPU (c) 2021 Anders Magnusson, BSD 2-Clause.
//  MiSTer glue based on Template_MiSTer.
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//
//============================================================================

module emu
(
	`include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;

assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

assign AUDIO_MIX = 0;

assign LED_POWER = 0;
assign BUTTONS = 0;

//////////////////////////////////////////////////////////////////

wire [1:0] ar = status[122:121];

assign VIDEO_ARX = (!ar) ? 12'd4 : (ar - 1'd1);
assign VIDEO_ARY = (!ar) ? 12'd3 : 12'd0;

// Status bits
//  0       reset
//  2:1     load address
//  3       start address (0 = load address, 1 = 0x200)
//  4       autostart (0 = yes)
//  6:5     text colour
//  7       keyboard layout
//  8       accept input from the MiSTer UART
//  9       power-on memory test (0 = on)
//  10      run the memory test now (trigger)
//  13:11   SDRAM read phase: 0 = calibrated, 1..4 = force phase 0..3
//  14      halt the CPU now (trigger), as Ctrl+P does
//  15      Ctrl+P: 0 = halts the CPU, 1 = goes to the program as a character
//  16      disk LED: 0 = disk activity, 1 = CPU running
//  18:17   fault finding: 1 = cache off, 2 = translation buffer off, 3 = both
//  19      (unused: was the boot device, now 28:27)
//  21:20   boot flags (R5): 0 = 0, 1 = 10 (diagnostic supervisor),
//          2 = 1 (conversational), 3 = 8 (boot block)
//  22      VMB memory test: 0 = on, 1 = off (R5<7>)
//  23      terminal: 0 = 8 bits, 1 = 7 bits (the eighth bit is parity)
//  24      the MiSTer UART: 0 = the console's copy, 1 = the DZ11's line 0
//  25      the DEUNA on the Unibus: 0 = off, 1 = on
//  26      the console RL02's WRITE PROT button: 0 = off, 1 = on
//  28:27   boot device: 0 = DBA0, 1 = DBA1 (RP07 unit 0, 1), 2 = CSA1 (the
//          console RL02: VMB's device type 40, as BOOT CS1)
//  29      CPU speed: 0 = full, 1 = a VAX 8600's
//  30      console: 0 = the monitor, 1 = the 8600's own, from its pack
//  32:31   the 8600's restart switch: 0 = halt, 1 = boot, 2 = restart/boot,
//          3 = restart/halt
//  33      its terminal switch: 0 = local, 1 = local/disable
//  35:34   the network the DEUNA is on, for the program on the HPS
//          (tools/net): 0 = eth0, 1 = eth1, 2 = wlan0, 3 = tap0
//  122:121 aspect ratio

`include "build_id.v"
localparam CONF_STR = {
	"DEC_VAX;UART9600:300:1200:2400:4800:19200:115200;",
	"-;",
	"F1,BINEXE,Load Program;",
	"S0,DSKIMG,RP07 Unit 0;",
	"S1,DSKIMG,RP07 Unit 1;",
	"S2,DSKIMG,Console RL02 (CSA1);",
	"O[26],Console RL02 Write Protect,Off,On;",
	"S3,TAP,TU78 Unit 0;",
	"S4,TAP,TU78 Unit 1;",
	"S5,DSKIMG,UDA50 Disk 0 (DUA0);",
	"S6,DSKIMG,UDA50 Disk 1 (DUA1);",
	"O[36],UDA50,On,Off;",
	"F2,EXE,Boot (VMB.EXE);",
	"O[28:27],Boot Device,DBA0,DBA1,CSA1 (console RL02),DUA0;",
	"O[21:20],Boot Flags,0 VMS,10 Diagnostics,1 Conversational,8 Boot block;",
	"O[22],VMB Memory Test,On,Off;",
	"O[2:1],Load Address,0x00001000,0x00000000,0x00000200,0x00010000;",
	"O[3],Start Address,Load address,0x00000200;",
	"O[4],Autostart,Yes,No;",
	"O[29],CPU Speed,Full,VAX 8600;",
	"-;",
	"O[30],Console,Monitor,VAX 8600 (pack);",
	"O[32:31],Restart Switch,Halt,Boot,Restart/Boot,Restart/Halt;",
	"O[33],Terminal Switch,Local,Local/Disable;",
	"-;",
	"O[6:5],Text Color,Green,Amber,White;",
	"O[7],Keyboard,US,ES;",
	"O[23],Terminal,8 bits,7 bits;",
	"O[24],UART,Console copy,DZ11 line 0;",
	"O[25],DEUNA,Off,On;",
	"O[35:34],DEUNA Network,eth0,eth1,wlan0,tap0;",
	"O[8],UART Console In,Off,On;",
	"O[15],Ctrl+P,Halts the CPU,Is a character;",
	"T[14],Halt CPU (Ctrl+P);",
	"O[122:121],Aspect Ratio,Original,Full Screen,[ARC1],[ARC2];",
	"O[16],Disk LED,Disk activity,CPU running;",
	"-;",
	"O[9],Power-on Memory Test,On,Off;",
	"O[13:11],SDRAM Read Phase,Calibrated,Force 0,Force 1,Force 2,Force 3;",
	"T[10],Run Memory Test;",
	"O[18:17],Fault Finding,Off,Cache off,TB off,Both off;",
	"-;",
	"T[0],Reset;",
	"R[0],Reset and close OSD;",
	"v,0;",
	"V,v",`BUILD_DATE
};

wire         forced_scandoubler;
wire   [1:0] buttons;
wire [127:0] status;
wire  [10:0] ps2_key;

wire         ioctl_download;
wire  [15:0] ioctl_index;
wire         ioctl_wr;
wire  [26:0] ioctl_addr;
wire   [7:0] ioctl_dout;
wire         ioctl_wait;
wire  [15:0] sdram_sz;

// the disk images, 512-byte blocks: block devices 0 and 1 the RP07s', 2 the
// console pack (the console's RL02), 3 and 4 the TU78s' tapes, 5 and 6 the
// UDA50's disks. (It could have four; but MiSTer's Main tells which image it
// has mounted with a byte, <7> set for one that is read only: 7 is the last
// device that it could name, and never one that can be written.)
wire  [31:0] dk_lba0, dk_lba1, dk_lba2;
wire   [1:0] dk_rd, dk_wr, dk_ack;
wire         dk_rd2, dk_wr2, dk_ack2;
wire  [31:0] tp_lba;
wire   [1:0] tp_rd, tp_wr, tp_ack;
wire   [7:0] tp_buff_din;
wire  [31:0] du_lba;
wire   [5:0] du_blk_cnt;
wire   [3:0] du_rd, du_wr;
wire   [1:0] du_ack;
wire   [7:0] du_buff_din;
wire  [13:0] dk_buff_addr;
wire   [7:0] dk_buff_dout, dk_buff_din0, dk_buff_din1, dk_buff_din2;
wire         dk_buff_wr;
wire   [6:0] img_mounted;
wire         img_readonly;
wire  [63:0] img_size;
wire  [64:0] rtc;           // the time of day, sent once when the core loads

hps_io #(.CONF_STR(CONF_STR), .VDNUM(7)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(),

	.forced_scandoubler(forced_scandoubler),

	.buttons(buttons),
	.status(status),
	.status_menumask(16'd0),

	.ps2_key(ps2_key),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait),

	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba('{dk_lba0, dk_lba1, dk_lba2, tp_lba, tp_lba, du_lba, du_lba}),
	.sd_blk_cnt('{6'd0, 6'd0, 6'd0, 6'd0, 6'd0, du_blk_cnt, du_blk_cnt}),
	.sd_rd({du_rd[1:0], tp_rd, dk_rd2, dk_rd}),
	.sd_wr({du_wr[1:0], tp_wr, dk_wr2, dk_wr}),
	.sd_ack({du_ack, tp_ack, dk_ack2, dk_ack}),
	.sd_buff_addr(dk_buff_addr),
	.sd_buff_dout(dk_buff_dout),
	.sd_buff_din('{dk_buff_din0, dk_buff_din1, dk_buff_din2, tp_buff_din, tp_buff_din,
	               du_buff_din, du_buff_din}),
	.sd_buff_wr(dk_buff_wr),

	.sdram_sz(sdram_sz),
	.RTC(rtc)
);


///////////////////////   CLOCKS   ///////////////////////////////

wire clk_sys;      // 50 MHz
wire pll_locked;

pll pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.locked(pll_locked)
);

// power-up reset for the SDRAM controller: PLL lock plus a few cycles
reg [7:0] rst_cnt = 0;
reg       rst_mem = 1;
always @(posedge clk_sys) begin
	if (!pll_locked) begin
		rst_cnt <= 0;
		rst_mem <= 1;
	end else if (rst_cnt != 8'hFF) begin
		rst_cnt <= rst_cnt + 1'd1;
	end else
		rst_mem <= 0;
end

reg rst_sys = 1;
always @(posedge clk_sys)
	rst_sys <= RESET | status[0] | buttons[1];

// the OSD "trigger" bits arrive as a level that flips; make them pulses
reg st_go = 0, st_d = 0;
reg hl_go = 0, hl_d = 0;
always @(posedge clk_sys) begin
	st_d  <= status[10];
	st_go <= status[10] & ~st_d;
	hl_d  <= status[14];
	hl_go <= status[14] & ~hl_d;
end

///////////////////////   SDRAM   ///////////////////////////////

wire [15:0] sd_dq_o;
wire        sd_dq_oe;

assign SDRAM_DQ  = sd_dq_oe ? sd_dq_o : 16'hZZZZ;
assign SDRAM_CKE = 1'b1;

// SDRAM clock = inverted clk_sys, forwarded through a DDR output register
altddio_out
#(
	.extend_oe_disable("OFF"),
	.intended_device_family("Cyclone V"),
	.invert_output("OFF"),
	.lpm_hint("UNUSED"),
	.lpm_type("altddio_out"),
	.oe_reg("UNREGISTERED"),
	.power_up_high("OFF"),
	.width(1)
)
sdramclk_ddr
(
	.datain_h(1'b0),
	.datain_l(1'b1),
	.outclock(clk_sys),
	.dataout(SDRAM_CLK),
	.aclr(1'b0),
	.aset(1'b0),
	.oe(1'b1),
	.outclocken(1'b1),
	.sclr(1'b0),
	.sset(1'b0)
);

///////////////////////   VAX   ///////////////////////////////

wire        ce_pix, hs, vs, hblank, vblank;
wire  [7:0] vr, vg, vb;
wire [15:0] audio;
wire        led, led_run, disk_act;

vax_system #(.CLK_HZ(50000000), .CPB(`CLKPERBIT), .UART_CPB(434), .CACHEIDX(`CACHEIDX)) vax
(
	.clk            (clk_sys),
	.rst_mem        (rst_mem),
	.rst_sys        (rst_sys),

	.ioctl_download (ioctl_download),
	.ioctl_index    (ioctl_index),
	.ioctl_wr       (ioctl_wr),
	.ioctl_addr     (ioctl_addr),
	.ioctl_dout     (ioctl_dout),
	.ioctl_wait     (ioctl_wait),

	.load_base      (status[2:1]),
	.start_200      (status[3]),
	.autostart      (~status[4]),
	.boot_dev       (status[28:27]),
	.boot_r5        ({24'd0, status[22], 2'b00,
	                  status[21:20] == 2'd1, status[21:20] == 2'd3,
	                  2'b00, status[21:20] == 2'd2}),
	.color          (status[6:5]),
	.kbd_es         (status[7]),
	.term_7bit      (status[23]),
	.uart_console   (status[8]),
	.uart_dz        (status[24]),
	.ctrlp_halt     (~status[15]),
	.halt_osd       (hl_go),
	.selftest_en    (~status[9]),
	.selftest_go    (st_go),
	.rdphase_sel    (status[13:11]),
	.diag           (status[18:17]),
	.cpu_8600       (status[29]),
	.sdram_sz       (sdram_sz),
	.rtc            (rtc),

	.ps2_key        (ps2_key),
	.uart_rxd       (UART_RXD),
	.uart_txd       (UART_TXD),

	.sd_a           (SDRAM_A),
	.sd_ba          (SDRAM_BA),
	.sd_ncs         (SDRAM_nCS),
	.sd_nras        (SDRAM_nRAS),
	.sd_ncas        (SDRAM_nCAS),
	.sd_nwe         (SDRAM_nWE),
	.sd_dqml        (SDRAM_DQML),
	.sd_dqmh        (SDRAM_DQMH),
	.sd_dq_o        (sd_dq_o),
	.sd_dq_oe       (sd_dq_oe),
	.sd_dq_i        (SDRAM_DQ),

	.dk_lba0        (dk_lba0),
	.dk_lba1        (dk_lba1),
	.dk_rd          (dk_rd),
	.dk_wr          (dk_wr),
	.dk_ack         (dk_ack),
	.dk_buff_addr   (dk_buff_addr[8:0]),
	.dk_buff_dout   (dk_buff_dout),
	.dk_buff_wr     (dk_buff_wr),
	.dk_buff_din0   (dk_buff_din0),
	.dk_buff_din1   (dk_buff_din1),
	.img_mounted    (img_mounted[1:0]),
	.img_readonly   (img_readonly),
	.img_size       (img_size),
	.disk_active    (disk_act),
	.dk_lba2        (dk_lba2),
	.dk_rd2         (dk_rd2),
	.dk_wr2         (dk_wr2),
	.dk_ack2        (dk_ack2),
	.dk_buff_din2   (dk_buff_din2),
	.img_mounted2   (img_mounted[2]),
	.cs_wprot       (status[26]),
	.con_8600       (status[30]),
	.sw_restart     (status[32:31]),
	.sw_disable     (status[33]),
	.tp_lba         (tp_lba),
	.tp_rd          (tp_rd),
	.tp_wr          (tp_wr),
	.tp_ack         (tp_ack),
	.tp_buff_din    (tp_buff_din),
	.tp_mounted     (img_mounted[4:3]),
	.uda            (~status[36]),
	.du_mech        (status[29]),
	.du_lba         (du_lba),
	.du_blk_cnt     (du_blk_cnt),
	.du_rd          (du_rd),
	.du_wr          (du_wr),
	.du_ack         ({ 2'b00, du_ack }),
	.du_buff_addr   (dk_buff_addr[12:0]),
	.du_buff_din    (du_buff_din),
	.du_mounted     ({ 2'b00, img_mounted[6:5] }),

	.deuna          (status[25]),
	.net            (status[35:34]),
	.ddr_busy       (DDRAM_BUSY),
	.ddr_addr       (DDRAM_ADDR),
	.ddr_dout       (DDRAM_DOUT),
	.ddr_dout_ready (DDRAM_DOUT_READY),
	.ddr_rd         (DDRAM_RD),
	.ddr_din        (DDRAM_DIN),
	.ddr_be         (DDRAM_BE),
	.ddr_we         (DDRAM_WE),

	.ce_pix         (ce_pix),
	.hs             (hs),
	.vs             (vs),
	.hblank         (hblank),
	.vblank         (vblank),
	.r              (vr),
	.g              (vg),
	.b              (vb),

	.audio          (audio),
	.led_user       (led),
	.led_disk       (led_run)
);

// the HPS's DDR3, a quadword at a time: the mailboxes of the DEUNA
// (vax_ethmb.v) and of the DZ11's terminals (vax_dzmb.v)
assign DDRAM_CLK      = clk_sys;
assign DDRAM_BURSTCNT = 8'd1;

assign CLK_VIDEO = clk_sys;
assign CE_PIXEL  = ce_pix;

assign VGA_DE = ~(hblank | vblank);
assign VGA_HS = hs;
assign VGA_VS = vs;
assign VGA_R  = vr;
assign VGA_G  = vg;
assign VGA_B  = vb;

assign AUDIO_S = 1;
assign AUDIO_L = audio;
assign AUDIO_R = audio;

assign LED_USER = led;

// The disk LED: the disks' activity (a seek, a transfer, a sector going to
// or from the SD card), held for 50 ms so that one sector shows; or, with
// the OSD option, the CPU running.
reg [21:0] dk_led_t = 22'd0;
always @(posedge clk_sys)
	if (disk_act)
		dk_led_t <= 22'd2500000;
	else if (dk_led_t != 22'd0)
		dk_led_t <= dk_led_t - 22'd1;

assign LED_DISK = {1'b1, status[16] ? led_run : (dk_led_t != 22'd0)};

endmodule
