// tb.cpp - Verilator driver for the MiSTer port of r-vax.
//
//   ./obj/Vtb_top prog.bin [load_base_index] [keys] [frame.ppm]
//
// 1. power-up (SDRAM init), 2. download prog.bin through the ioctl port
// (like the HPS does), 3. autostart types FR<addr>CR G into the monitor,
// 4. waits for the program, 5. types [keys] on the PS/2 keyboard
// ('~' = Enter, uppercase letters use Shift, '^X' = Ctrl+X, '{' = cursor
// up, which sends the three bytes ESC [ A), 6. dumps the
// terminal text RAM and one video frame (PPM).
//
// Environment:
//   NOTEST      power-on memory test off       PHASE=n   force read phase n-1
//   DIAG=n      the OSD's fault finding option: 1 cache off, 2 translation
//               buffer off, 3 both
//   CPU8600     the OSD's CPU Speed: VAX 8600
//   START200    start address 0x200            NOAUTO    no autostart
//   BOOT        the program is loaded as the OSD's Boot entry loads VMB.EXE
//               (at 200) and started as the 8600 console starts it (R0-R5,
//               SP; BOOTUNIT=n the RP07 unit, or BOOTDEV=n the OSD's Boot
//               Device: 0 DBA0, 1 DBA1, 2 CSA1, the console RL02;
//               BOOTR5=x the boot flags, hex)
//   NOHPSRST    do not imitate the HPS holding the core in reset after it
//               sends the SDRAM size (MiSTer Main does: size, then status[0]
//               for the whole time it loads the saved settings)
//   HPSRST=n    length of that reset in clocks (default 2000000 = 40 ms)
//   MEMFILL=x   fill the whole SDRAM with 16-bit value x before anything
//               runs (default: zero); MEMFILL=rand for pseudo-random data,
//               which is what a real module holds at power-up
//   RTC         the time of day the HPS sends at load (TODR, vax_toy.v):
//               "YYYY-MM-DD HH:MM:SS" (default 2026-11-27 10:00:00), or none
//   TERM7       the OSD's Terminal 7 bits: bit 7 of what the CPU prints is
//               parity, left out on the screen, the UART and in TTOLOG/SESSION
//   UARTDZ      the OSD's UART = DZ11 line 0: the MiSTer UART is the DZ11's
//               line 0 instead of the console's copy
//   UARTBAUD=n  the bench's end of the MiSTer UART (default 115200); with
//               UARTPAR=E or O it sends 7 bits and that parity, and takes
//               7 bits (the parity bit left out); UARTLOG=file keeps all
//               it took
//   PCEVERY=n   the clock count and the PC every n clocks
//   UNTIL/UNTIL2/BUDGET/HALT/BANNER/FAULT/SESSION  see below
//   SESSION     tokens separated by '|': text is typed, "@text" waits for
//               text to appear on the console (BUDGET clocks at most) after
//               the last text typed began, and after the last text found,
//               "!R" is an OSD reset, "!Wn" runs n clocks, "!Lfile" loads
//               another program (OSD Load Program, whatever is running;
//               "!L+wfile" / "!L+rfile" first wait until the CPU has a
//               write / read cycle in flight, so the load lands on one),
//               "!Cfile" writes a checkpoint (make -C sim save; RESTORE=file
//               starts from it, see save_state),
//               "!Dfile@a:n" writes n longwords of memory from a (hex) into
//               a file, "!Bn" sets the OSD Load Address (0 = 1000, 1 = 0, 2 = 200,
//               3 = 10000), "!S0" / "!S1" the Start Address (load address
//               or 200) for the loads after it, "!P1" / "!P0" press and
//               release the console RL02's WRITE PROT button (OSD; CSWPROT
//               at power-up), "!K1" / "!K0" turn the 8600's terminal switch
//               to Local/Disable and to Local, "!Mnfile" puts another image
//               in drive n (0, 1 the RP07s, 2 the console's RL02, 3, 4 the
//               tapes, 5 to 8 the UDA50's; no file: none); "#text" types text on the
//               MiSTer UART (UARTBAUD; '~' = CR, '^X' = Ctrl+X) and
//               "%text" waits for text from it, as "@text" does on the
//               console
//   PRELOAD=f@a put file f into memory at hex address a after the memory
//               test, as if a previous program had left it there
//   MEMDUMP=a:n,... at the end, print n longwords of memory from hex a
//               (as "M addr value" lines, like the CPU bench)
//   TAPETRACE=1 the TM78's commands as they end, with their codes (octal)
//   MBATRACE=1  the RH780's register accesses, interrupt request and DMA
//               references (from clock MBATRACE_FROM on)
//   DISK0/DISK1 the images of RP07 units 0 and 1 (an image file or a
//               generated disk, see hpsdisk.h; SDLAT, SDTRACE too), mounted
//               after the SDRAM is ready, before the HPS's reset
//   DISK2       the console pack's image (the console's RL02, vax_stx.v),
//               mounted the same way
//   CONSOLE     the OSD's Console at VAX 8600: halt, boot, rb or rh, where its
//               Restart Switch is (DISK2 has to be a pack that boots; LOCDIS=1
//               for the Terminal Switch at Local/Disable)
//   TAPE0/TAPE1 the tapes of TU78 units 0 and 1 (vax_tm78.v, .tap images)
//   DUA0-DUA3   the images of the UDA50's disks (vax_uda.v), mounted the same
//               way; NOUDA=1 takes the UDA50 off the Unibus (the OSD's UDA50
//               Off), UDAMECH=1 gives its drives their seeks and rotation.
//               UDATRACE=1 prints its registers' references and interrupts;
//               UDATRACE=a,b, two addresses of its firmware (udafw.s, ACCEPT
//               and SENT: python3 tools/mkudafw.py -s accept), its packets
//   DEUNA       the DEUNA on the Unibus (the OSD's DEUNA On); its network is
//               ethpeer.h: a host 10.0.2.2 that answers ARP and ping, by way
//               of the mailbox in the HPS's DDR3 (hpsddr.h: DDRSHM for the
//               real program on the host, NETLATE); DENET the OSD's network;
//               ETHLOG=1 prints the frames; DETRACE=1 its register
//               references, commands, interrupt bits and interrupts
//   PROFILE     clocks per opcode, from one decode to the next; STATEPROF
//               clocks in each state of the CPU's state machine (both
//               printed at the end, counted while the CPU runs)

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include <algorithm>
#include "hpsdisk.h"
#include "hpsddr.h"
#include "Vtb_top.h"
#include "Vtb_top___024root.h"
#include "verilated.h"

static Vtb_top *tb;
static uint64_t cycles = 0;
static HpsDisk hps;                     // the disk images (hpsdisk.h)
static HpsDdr eth;                      // the DEUNA's network (hpsddr.h, ethpeer.h)
static uint64_t nhit = 0, nmiss = 0, nrun = 0, ninst = 0;
static FILE *itr = 0;                   // ITRACE file
static int      halted_d = 1, state_d = 0;
static std::string tto_log;

#define R (tb->rootp)

// software UART receiver on UART_TXD, 115200 baud equivalent (435 clocks/bit;
// UARTBAUD sets another speed)
static std::string uart_log;
static int uart_cpb = 435;
static int uart_par = 0;                  // UARTPAR: 0 none, 'E' even, 'O' odd
static void uart_sample() {
	static int phase = -1, bit = 0, val = 0;
	static int cnt = 0;
	if (phase < 0) {
		if (!tb->uart_txd) { phase = 0; cnt = uart_cpb / 2; bit = 0; val = 0; }
		return;
	}
	if (--cnt > 0) return;
	cnt = uart_cpb;
	if (phase == 0) {                 // middle of the start bit
		if (tb->uart_txd) { phase = -1; return; }
		phase = 1;
		return;
	}
	if (bit < 8) { val |= tb->uart_txd << bit; bit++; return; }
	if (tb->uart_txd)                         // stop bit present
		uart_log.push_back((char)(uart_par ? val & 0x7f : val));
	phase = -1;
}

// and a transmitter on UART_RXD (the "#text" of SESSION): 8 bits, or 7 and
// the parity of UARTPAR, one stop bit
static std::string uart_out;
static void uart_send() {
	static int bit = -1, cnt = 0, frame = 0;
	if (bit < 0) {
		if (uart_out.empty()) { tb->uart_rxd = 1; return; }
		int c = (unsigned char)uart_out[0];
		uart_out.erase(0, 1);
		if (uart_par) {
			int p = __builtin_parity(c & 0x7f) ^ (uart_par == 'O');
			c = (c & 0x7f) | (p << 7);
		}
		frame = (1 << 9) | (c << 1);       // start 0, 8 bits, stop 1
		bit = 0; cnt = uart_cpb;
		tb->uart_rxd = frame & 1;
		return;
	}
	if (--cnt > 0) return;
	if (++bit == 10) { bit = -1; tb->uart_rxd = 1; return; }
	cnt = uart_cpb;
	tb->uart_rxd = (frame >> bit) & 1;
}

static int prof_on = 0, prof_last = -1;
static uint64_t prof_t, prof_cyc[256], prof_cnt[256];
// STATEPROF: clocks in each state of the CPU's main state machine (cpu.v)
// while it runs, printed at the end
static int sprof_on = 0;
static uint64_t sprof_cyc[256], sprof_ent[256];
static void sprof_print() {
	static const char *nm[32] = { "S_HALT", "S_FETCH", "S_WREG", "S_FILLUP",
		"MCODE", "S_READMEM", "S_READMEM2", "S_WRITEMEM", "S_WRITEMEM2", "S_GOV",
		"S_DECODE", "WRITEIPR", "IPRWAIT", "ASETUP", "ARG_GETBWL", "ARG_ADDTO",
		"ARG_INDIR", "ARG_READ", "ARGEND", "ENDINST", "PREEXEC", "EXEC",
		"XFAULT", "DUWAIT", "CM_DECODE", "CM_NEXT", "CM_SPEC", "CM_MEM",
		"CM_OPND", "CM_SEND", "CM_REG", "CM_REG2" };
	uint64_t tot = 0;
	int idx[256];
	for (int i = 0; i < 256; i++) { tot += sprof_cyc[i]; idx[i] = i; }
	std::sort(idx, idx + 256, [](int a, int b) { return sprof_cyc[a] > sprof_cyc[b]; });
	printf("state profile: %llu clocks with the CPU running\n", (unsigned long long)tot);
	for (int k = 0; k < 32 && sprof_cyc[idx[k]]; k++)
		printf("  %-12s %12llu clocks %5.1f%%  %10llu times, %5.2f clocks each\n",
		       idx[k] < 32 ? nm[idx[k]] : "?",
		       (unsigned long long)sprof_cyc[idx[k]], 100.0 * sprof_cyc[idx[k]] / tot,
		       (unsigned long long)sprof_ent[idx[k]],
		       sprof_ent[idx[k]] ? (double)sprof_cyc[idx[k]] / sprof_ent[idx[k]] : 0.0);
}

static void prof_print() {
	uint64_t tot = 0;
	int idx[256];
	for (int i = 0; i < 256; i++) { tot += prof_cyc[i]; idx[i] = i; }
	std::sort(idx, idx + 256, [](int a, int b) { return prof_cyc[a] > prof_cyc[b]; });
	printf("profile: %llu clocks between decodes\n", (unsigned long long)tot);
	for (int k = 0; k < 25 && prof_cyc[idx[k]]; k++) {
		int i = idx[k];
		printf("  %02X  %10llu insts %12llu clocks %5.1f%%  %6.1f per inst\n", i,
		       (unsigned long long)prof_cnt[i], (unsigned long long)prof_cyc[i],
		       100.0 * prof_cyc[i] / tot, (double)prof_cyc[i] / prof_cnt[i]);
	}
}

static void tick() {
	hps.step(cycles);
	tb->clk = 1; tb->eval();
	tb->clk = 0; tb->eval();
	cycles++;
	eth.step(tb, cycles);
	uart_sample();
	uart_send();
	if (R->tb_top__DOT__sys__DOT__core__DOT__cache__DOT__stat_hit)  nhit++;
	if (R->tb_top__DOT__sys__DOT__core__DOT__cache__DOT__stat_miss) nmiss++;
	// cycles with the CPU actually running, and instructions decoded
	int h = R->tb_top__DOT__sys__DOT__cpu_halted;
	if (!h) nrun++;
	int st = R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__state;
	// S_DECODE is one clock an instruction, but for one that first takes the
	// longword its branch displacement is in (br_load)
	int dec = st == 10 && !R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__br_load;
	if (dec) ninst++;
	// EXCTRACE: every entry into the CPU's fault microcode (XFAULT): 2 reserved
	// operand, 4 memory management, 5 kernel stack not valid, 7 reserved
	// instruction; and every halt
	static int exctrace = getenv("EXCTRACE") ? 1 : 0;
	if (exctrace && st == 22 && state_d != 22)
		printf("\n[%llu] XFAULT entry %d pc %08X opcode %02X psl %08X\n",
		       (unsigned long long)cycles,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__xentry,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__oldpc,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cur_inst,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__oldpsl);
	if (exctrace && st == 0 && state_d != 0)
		printf("\n[%llu] HALT code %X pc %08X oldpc %08X opcode %02X psl %08X\n",
		       (unsigned long long)cycles,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__haltpos,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__curpc,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__oldpc,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cur_inst,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__psl);
	// TAPETRACE: the TM78's commands as they end: the function, the
	// transport, the interrupt and failure codes, where the tape is then
	static int tapetrace = getenv("TAPETRACE") ? 1 : 0;
	if (tapetrace) {
#define TM(x) R->tb_top__DOT__sys__DOT__core__DOT__io__DOT__tm0__DOT__##x
		static int occ_d = 0, ata_d = 0;
		if (!TM(x_occ) && occ_d)
			printf("\n[%llu] TAPE %02o unit %d: %02o fail %02o, count %d, at %u\n",
			       (unsigned long long)cycles, TM(d_fn) * 2 + 1, TM(r_unit),
			       TM(er_c), TM(er_f), TM(r_bc),
			       (unsigned)(TM(r_unit) & 1 ? TM(pos1) : TM(pos0)));
		occ_d = TM(x_occ);
		if (TM(ata) && !ata_d) {
			int f[4] = { TM(n_fn0), TM(n_fn1), TM(n_fn2), TM(n_fn3) };
			int n[4] = { TM(n_cnt0), TM(n_cnt1), TM(n_cnt2), TM(n_cnt3) };
			int u = TM(ne_u);
			printf("\n[%llu] TAPE %02o unit %d: %02o fail %02o, %d left, at %u%s\n",
			       (unsigned long long)cycles, f[u] * 2 + 1, u, TM(ne_c), TM(ne_f),
			       n[u], (unsigned)(u & 1 ? TM(pos1) : TM(pos0)),
			       TM(po_s) ? " (sense)" : "");
		}
		ata_d = TM(ata);
#undef TM
	}
	// UDATRACE: the UDA50's register references and interrupts, and its
	// packets: what comes in (ACCEPT) and goes out (SENT), R5 of context 1
	static const char *uts = getenv("UDATRACE");
	if (uts) {
#define DU(x) R->tb_top__DOT__sys__DOT__core__DOT__du__DOT__##x
		static unsigned a1 = 0, a2 = 0;
		static int ss_d = 0;
		static bool first = true;
		if (first) { sscanf(uts, "%u,%u", &a1, &a2); first = false; }
		if (DU(ub_ssyn) && !ss_d)
			printf("\n[%llu] UDA50 %s %s %04X\n", (unsigned long long)cycles,
			       (DU(ub_c) & 2) ? "write" : "read", (DU(ub_a) & 2) ? "SA" : "IP",
			       (DU(ub_c) & 2) ? DU(ub_d) : DU(ub_rd));
		ss_d = DU(ub_ssyn);
		if (DU(ub_intr))
			printf("\n[%llu] UDA50 interrupt\n", (unsigned long long)cycles);
		if (a2 && DU(ack) && DU(ctx) && DU(t11__DOT__fetch) &&
		    (DU(adr) == a1 || DU(adr) == a2)) {
			unsigned p = DU(t11__DOT__rf)[13] >> 1;
			printf("\n[%llu] UDA50 %s", (unsigned long long)cycles, DU(adr) == a1 ? "<" : ">");
			for (int k = 2; k < 28; k++)
				printf(" %02X%02X", DU(mem1)[p + k], DU(mem0)[p + k]);
			printf("\n");
		}
#undef DU
	}
	// DETRACE: the DEUNA's register references, port commands, interrupt
	// bits, states and interrupts; DETRACE=2: its DMA too
	static int detrace = getenv("DETRACE") ? atoi(getenv("DETRACE")) : 0;
	if (detrace) {
		static int ss_d = 0, ev_d = 0, st_d = 2, in_d = 0, cr_d = 0;
		int ss = R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__ub_ssyn;
		if (ss && !ss_d) {
			unsigned a = R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__ub_a;
			unsigned c = R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__ub_c;
			if (c & 2)
				printf("\n[%llu] DEUNA write %06o %06o%s\n", (unsigned long long)cycles, a,
				       R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__ub_d, (c & 1) ? " (byte)" : "");
			else
				printf("\n[%llu] DEUNA read %06o = %06o\n", (unsigned long long)cycles, a,
				       R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__ub_rd);
		}
		ss_d = ss;
		int cr = R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__cmd_req;
		if (cr && !cr_d)
			printf("\n[%llu] DEUNA port command %d\n", (unsigned long long)cycles,
			       R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__pcmd);
		cr_d = cr;
		int ev = R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__ev_int;
		if (ev && ev != ev_d)
			printf("\n[%llu] DEUNA sets %02X (function %02X)\n", (unsigned long long)cycles, ev,
			       R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__pcb0);
		ev_d = ev;
		int stt = R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__state;
		if (stt != st_d)
			printf("\n[%llu] DEUNA state %d\n", (unsigned long long)cycles, stt);
		st_d = stt;
		int in = R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__ub_intr;
		if (in && !in_d)
			printf("\n[%llu] DEUNA interrupt\n", (unsigned long long)cycles);
		in_d = in;
		if (detrace > 1 && R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__dma_done) {
			unsigned c = R->tb_top__DOT__sys__DOT__core__DOT__dv_c;
			printf("\n[%llu] DEUNA %s %06o %04X%s\n", (unsigned long long)cycles,
			       (c & 2) ? "DATO" : "DATI", R->tb_top__DOT__sys__DOT__core__DOT__dv_a,
			       (c & 2) ? R->tb_top__DOT__sys__DOT__core__DOT__dv_d
			               : R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__dma_rdat,
			       R->tb_top__DOT__sys__DOT__core__DOT__de__DOT__dma_err ? " (no answer)" : "");
		}
	}
	// DZTRACE: the DZ11's register references, but for the ones there are
	// for every character (CSR, RBUF, TBUF); DZTRACE=2: those too
	static int dztrace = getenv("DZTRACE") ? atoi(getenv("DZTRACE")) : 0;
	if (dztrace) {
		static int ss_d = 0;
		int ss = R->tb_top__DOT__sys__DOT__core__DOT__dz__DOT__ub_ssyn;
		if (ss && !ss_d) {
			unsigned a = R->tb_top__DOT__sys__DOT__core__DOT__dz__DOT__ub_a;
			unsigned c = R->tb_top__DOT__sys__DOT__core__DOT__dz__DOT__ub_c;
			unsigned d = R->tb_top__DOT__sys__DOT__core__DOT__dz__DOT__ub_d;
			static const char *const rn[4] = { "CSR", "RBUF", "TCR", "MSR" },
			                  *const wn[4] = { "CSR", "LPR", "TCR", "TDR" };
			unsigned r = a >> 1 & 3;
			bool often = c & 2 ? r == 0 || (r == 3 && (c & 1) && !(a & 1)) : r < 2;
			if (dztrace > 1 || !often) {
				if (c & 2)
					printf("\n[%llu] DZ11 write %s%s %04X\n", (unsigned long long)cycles,
					       wn[r], !(c & 1) ? "" : a & 1 ? "<15:8>" : "<7:0>", d);
				else
					printf("\n[%llu] DZ11 read %s = %04X\n", (unsigned long long)cycles, rn[r],
					       (unsigned)R->tb_top__DOT__sys__DOT__core__DOT__dz__DOT__ub_rd);
			}
		}
		ss_d = ss;
	}
	// ITRACE=file: PC, PSL and opcode of every instruction, from cycle
	// ITRACE_FROM on (for comparing with a reference simulator's trace);
	// ITRACE_CYC puts the clock count first on each line (timing a
	// program's waits), ITRACE_REGS adds R0-R14
	static uint64_t itr_from = 0;
	static int itr_init = 0;
	if (!itr_init) {
		itr_init = 1;
		if (const char *f = getenv("ITRACE")) {
			itr = fopen(f, "w");
			if (const char *fr = getenv("ITRACE_FROM")) itr_from = strtoull(fr, 0, 0);
		}
	}
	// PROFILE: clocks from one instruction decode to the next, per opcode
	// (operand decode, execution, the following fetch and any interrupt or
	// exception in between), printed at the end
	if (sprof_on && !h) {
		sprof_cyc[st & 0xff]++;
		if (st != state_d) sprof_ent[st & 0xff]++;
	}
	if (prof_on && dec && !h) {
		if (prof_last >= 0) {
			prof_cyc[prof_last] += cycles - prof_t;
			prof_cnt[prof_last]++;
		}
		prof_last = R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cur_inst;
		prof_t = cycles;
	}
	// PCEVERY=n: every n clocks, the clock count and the PC on stdout (a
	// long run's progress, e.g. a diagnostic that prints only its errors)
	static uint64_t pc_every = getenv("PCEVERY") ? strtoull(getenv("PCEVERY"), 0, 0) : 0;
	if (pc_every && cycles % pc_every == 0)
		printf("\n[%llu] PC %08X\n", (unsigned long long)cycles,
		       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__oldpc);
	static int itr_regs = getenv("ITRACE_REGS") ? 1 : 0;
	static int itr_cyc = getenv("ITRACE_CYC") ? 1 : 0;
	if (itr && dec && cycles >= itr_from) {
		if (itr_cyc)		// ITRACE_CYC: the clock count first
			fprintf(itr, "%llu ", (unsigned long long)cycles);
		fprintf(itr, "%08X %08X %02X",
		        R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__oldpc,
		        R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__psl,
		        R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cur_inst);
		if (itr_regs)		// ITRACE_REGS: R0-R14 before the instruction
			for (int i = 0; i < 15; i++)
				fprintf(itr, " %08X", R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__general_reg[i]);
		fputc('\n', itr);
	}
	state_d = st; halted_d = h;
	// INTTRACE: every interrupt the CPU takes: PC, PSL, the level and the
	// request lines when it starts, and the SCB vector it ends up using
	static int inttrace = getenv("INTTRACE") ? 1 : 0;
	if (inttrace) {
		static int d_intr = 0;
		int di = R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__doing_intr;
		if (di && !d_intr)
			printf("\n[%llu] INTR pc %08X psl %08X intlvl %02X hwint %04X swint %04X\n",
			       (unsigned long long)cycles,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__curpc,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__psl,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__intlvl,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__hwint,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__swint);
		if (!di && d_intr)
			printf("[%llu] INTR end: vector %08X psl %08X\n", (unsigned long long)cycles,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__argd[1],
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__psl);
		d_intr = di;
	}
	// MBATRACE: the RH780's side of the SBI (register reads and writes with
	// their data, error confirmations, its interrupt request line, and its
	// DMA references), from clock MBATRACE_FROM on
	static int mbatrace = getenv("MBATRACE") ? 1 : 0;
	static uint64_t mbafrom = getenv("MBATRACE_FROM") ?
	    strtoull(getenv("MBATRACE_FROM"), 0, 0) : 0;
	if (mbatrace && cycles >= mbafrom) {
#define MBA(x) R->tb_top__DOT__sys__DOT__core__DOT__io__DOT__mba0__DOT__##x
		static int d_req = 0, d_dm = 0;
		if (MBA(nx_ack) || MBA(nx_err))
			printf("[%llu] MBA %s fn %X adr %08X msk %X w %08X r %08X\n",
			       (unsigned long long)cycles, MBA(nx_err) ? "ERR" : "ack",
			       MBA(sbi_fn), MBA(sbi_adr) << 2, MBA(sbi_msk), MBA(sbi_wdat),
			       MBA(nx_rdat));
		if (MBA(req) != d_req)
			printf("[%llu] MBA req %d\n", (unsigned long long)cycles, MBA(req));
		if (MBA(dm_req) && !d_dm)
			printf("[%llu] MBA dma fn %X adr %08X\n", (unsigned long long)cycles,
			       MBA(dm_fn), MBA(dm_adr) << 2);
		d_req = MBA(req);
		d_dm = MBA(dm_req);
#undef MBA
	}
	// RXTRACE: log the console receiver as the CPU sees it (RXCS, RXDB:
	// rtl/cons86.v)
	static int rxtrace = getenv("RXTRACE") ? 1 : 0;
	if (rxtrace) {
		static int d_done = 0, d_irq = 0, d_ie = 0;
		int done = R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cons86__DOT__rx_done;
		int irq  = R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cons86__DOT__rx_intreq;
		int ie   = R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cons86__DOT__rx_ie;
		if (done != d_done || irq != d_irq || ie != d_ie)
			printf("\n[%llu] RX done %d->%d irq %d->%d ie %d->%d line %X char %02X ipr_addr %02X ipl %02X pc %08X halted %d\n",
			       (unsigned long long)cycles, d_done, done, d_irq, irq, d_ie, ie,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cons86__DOT__rx_id,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cons86__DOT__rx_data,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__ipr_addr,
			       (R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__psl >> 16) & 0x1F,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__oldpc, h);
		d_done = done; d_irq = irq; d_ie = ie;
	}
	if (R->tb_top__DOT__sys__DOT__rx_valid) {
		unsigned char c = R->tb_top__DOT__sys__DOT__rx_data;
		if (tb->term_7bit) c &= 0x7f;	// what the terminal shows
		tto_log.push_back((char)c);
		if (c == 0x1b) fputs("<ESC>", stdout);
		else if (c == '\r') ;
		else if (c == '\n' || (c >= 0x20 && c < 0x7f)) fputc(c, stdout);
		else printf("<%02X>", c);
		fflush(stdout);
	}
}

static void run(uint64_t n) { while (n--) tick(); }

static int ps2_toggle = 0;
static void ps2_event(int code, int pressed, int ext) {
	ps2_toggle ^= 1;
	tb->ps2_key = (ps2_toggle << 10) | (pressed << 9) | (ext << 8) | (code & 0xff);
	run(2000);
}

static int scancode(char c, int *shift) {
	static const char *row = "abcdefghijklmnopqrstuvwxyz";
	static const int let[] = {0x1C,0x32,0x21,0x23,0x24,0x2B,0x34,0x33,0x43,0x3B,0x42,0x4B,0x3A,
	                          0x31,0x44,0x4D,0x15,0x2D,0x1B,0x2C,0x3C,0x2A,0x1D,0x22,0x35,0x1A};
	static const int dig[] = {0x45,0x16,0x1E,0x26,0x25,0x2E,0x36,0x3D,0x3E,0x46};
	*shift = 0;
	if (c >= 'A' && c <= 'Z') { *shift = 1; c = c - 'A' + 'a'; }
	if (c >= 'a' && c <= 'z') return let[strchr(row, c) - row];
	if (c >= '0' && c <= '9') return dig[c - '0'];
	switch (c) {
	case '~': return 0x5A;      // Enter
	case ' ': return 0x29;
	case '/': return 0x4A;
	case '?': *shift = 1; return 0x4A;
	case '.': return 0x49;
	case ',': return 0x41;
	case '-': return 0x4E;
	case '+': *shift = 1; return 0x55;
	case '=': return 0x55;
	case ';': return 0x4C;
	case ':': *shift = 1; return 0x4C;
	case '_': *shift = 1; return 0x4E;
	case '[': return 0x54;
	case ']': return 0x5B;
	case '<': *shift = 1; return 0x41;
	case '>': *shift = 1; return 0x49;
	case '\'': return 0x52;
	case '"': *shift = 1; return 0x52;
	case '\\': return 0x5D;
	}
	// over the digits (US layout): ) ! @ # $ % ^ & * (
	static const char *over = ")!@#$%^&*(";
	if (const char *p = c ? strchr(over, c) : 0) {
		*shift = 1;
		return dig[p - over];
	}
	return -1;
}

static void type(const char *s) {
	for (; *s; s++) {
		int ctrl = 0;
		if (*s == '{') {                              // { = cursor up (ESC [ A)
			ps2_event(0x75, 1, 1);
			ps2_event(0x75, 0, 1);
			run(250000);
			continue;
		}
		if (*s == '^' && s[1]) { ctrl = 1; s++; }    // ^X = Ctrl+X
		int sh, sc = scancode(*s, &sh);
		if (sc < 0) continue;
		if (ctrl) { sh = 0; ps2_event(0x14, 1, 0); }
		if (sh) ps2_event(0x12, 1, 0);
		ps2_event(sc, 1, 0);
		ps2_event(sc, 0, 0);
		if (sh) ps2_event(0x12, 0, 0);
		if (ctrl) ps2_event(0x14, 0, 0);
		run(250000);            // 5 ms between keys
	}
}

static char gfx2ascii(int g) {
	// DEC special graphics glyphs 00h-1Fh (for chars 5Fh-7Eh)
	static const char *map = " *#    +-  ++++++----_++++|<>p#L.";
	return (g < 32) ? map[g] : '?';
}

static void dump_screen() {
	int top = R->tb_top__DOT__sys__DOT__term__DOT__rmap[0];   // the first row's RAM row
	printf("\n+--------------------------------------------------------------------------------+\n");
	for (int r = 0; r < 30; r++) {
		std::string line;
		for (int c = 0; c < 80; c++) {
			int v = R->tb_top__DOT__sys__DOT__term__DOT__tram[(R->tb_top__DOT__sys__DOT__term__DOT__rmap[r] << 7) | c];
			int g = v & 0xff;
			char ch = (g < 0x20) ? gfx2ascii(g) : (g < 0x7f ? (char)g : '?');
			line.push_back(ch);
		}
		printf("|%s|\n", line.c_str());
	}
	printf("+--------------------------------------------------------------------------------+\n");
	int at = R->tb_top__DOT__sys__DOT__term__DOT__curs, row = 0;
	while (row < 29 && R->tb_top__DOT__sys__DOT__term__DOT__rmap[row] != at >> 7) row++;
	printf("cursor row %d col %d, top %d\n", row, at & 127, top);
}

static void grab_frame(const char *fn) {
	// wait for the start of vsync, then for the first active pixel
	while (!tb->vs) tick();
	while (tb->vs) tick();
	std::vector<unsigned char> img(640 * 480 * 3, 0);
	int x = 0, y = 0, n = 0, hs_last = 1, active_line = 0;
	while (y < 480) {
		tick();
		if (!tb->ce_pix) continue;
		// outputs were updated at the previous ce edge; sample like the scaler
		if (!tb->hblank && !tb->vblank) {
			if (x < 640) {
				img[(y * 640 + x) * 3 + 0] = tb->r;
				img[(y * 640 + x) * 3 + 1] = tb->g;
				img[(y * 640 + x) * 3 + 2] = tb->b;
			}
			x++; n++; active_line = 1;
		} else if (active_line) {
			if (x != 640) printf("line %d has %d pixels\n", y, x);
			x = 0; y++; active_line = 0;
		}
		(void)hs_last;
	}
	FILE *f = fopen(fn, "wb");
	fprintf(f, "P6\n640 480\n255\n");
	fwrite(img.data(), 1, img.size(), f);
	fclose(f);
	printf("frame written to %s (%d active pixels)\n", fn, n);
}

static void download(const std::vector<unsigned char> &data) {
	// BOOT: the OSD's Boot entry (index 2: loaded at 200, started as the
	// 8600 console starts VMB); BOOTUNIT and BOOTR5 are its options
	tb->ioctl_index = getenv("BOOT") ? 2 : 1;
	tb->ioctl_download = 1;
	run(10);
	for (size_t i = 0; i < data.size(); i++) {
		while (tb->ioctl_wait) tick();
		tb->ioctl_addr = i;
		tb->ioctl_dout = data[i];
		tb->ioctl_wr = 1; tick();
		tb->ioctl_wr = 0; run(3);
	}
	while (tb->ioctl_wait) tick();
	run(10);
	tb->ioctl_download = 0;
	printf("\n[%llu] downloaded %zu bytes\n", (unsigned long long)cycles, data.size());
}

static bool wait_done(uint64_t budget, const char *pat, size_t from = std::string::npos) {
	uint64_t limit = cycles + budget;
	// stop on the pattern, or (with HALT set) when the CPU halts again; the
	// pattern is looked for in what is printed from now on, or from "from"
	if (from == std::string::npos)
		from = tto_log.size();
	uint64_t limit0 = cycles;
	(void)limit0;
	bool usehalt = getenv("HALT") != 0;
	int seen_run = 0;
	while (cycles < limit) {
		tick();
		if (tto_log.find(pat ? pat : "DONE", from) != std::string::npos) break;
		if (usehalt) {
			if (!R->tb_top__DOT__sys__DOT__cpu_halted) seen_run = 1;
			else if (seen_run) break;
		}
	}
	run(200000);
	return tto_log.find(pat ? pat : "DONE", from) != std::string::npos;
}

// Checkpoints (a model built with --savable, make -C sim save): the whole
// model, the bench's counters and console log, and a copy of each mounted
// image file next to the checkpoint (file.d0, file.d1, file.d2), taken when
// the HPS side has no block request in flight. RESTORE=file starts from one
// instead of powering up, with the images DISK0/DISK1/DISK2 name (the
// copies, or the images as they were then) and goes on with SESSION.
#ifdef SAVABLE
#include "verilated_save.h"
static void save_state(const char *fn) {
	while (!hps.quiet()) tick();
	VerilatedSave os;
	os.open(fn);
	os << *tb;
	os << cycles << nhit << nmiss << nrun << ninst << (uint32_t)halted_d
	   << (uint32_t)state_d << (uint32_t)ps2_toggle << tto_log << uart_log;
	eth.save(os);
	os.close();
	for (int u = 0; u < HpsDisk::NU; u++) {
		const char *spec = getenv(HpsDisk::envname(u));
		if (!spec || !hps.disk[u].f) continue;
		std::string src(spec);
		if (src.size() > 3 && src.compare(src.size() - 3, 3, ":ro") == 0)
			src.resize(src.size() - 3);
		std::string dst = std::string(fn) + ".d" + std::to_string(u);
		fflush(hps.disk[u].f);
		std::string cmd = "cp --sparse=always '" + src + "' '" + dst + "'";
		if (system(cmd.c_str()) != 0) printf("\n(could not copy %s)\n", src.c_str());
	}
	printf("\n[%llu] --- checkpoint written to %s\n", (unsigned long long)cycles, fn);
}
static void restore_state(const char *fn) {
	VerilatedRestore os;
	os.open(fn);
	uint32_t hd, sd, pt;
	os >> *tb;
	os >> cycles >> nhit >> nmiss >> nrun >> ninst >> hd >> sd >> pt >> tto_log >> uart_log;
	eth.restore(os);
	os.close();
	halted_d = hd; state_d = sd; ps2_toggle = pt;
	printf("[%llu] --- restored from %s\n", (unsigned long long)cycles, fn);
}
#else
static void save_state(const char *) { printf("\n(checkpoints need make -C sim save)\n"); }
#endif

// SESSION: the steps of an interactive session (see the header)
static void run_session() {
	if (!getenv("SESSION")) return;
	char *sc = strdup(getenv("SESSION"));
	const char *bud2 = getenv("BUDGET");
	uint64_t sbudget = bud2 ? strtoull(bud2, 0, 0) : 40000000ULL;
	// "@text" looks for text printed after the last text typed began
	// (a prompt that comes back at once is not missed) and after the
	// last text it found
	size_t mark = tto_log.size();
	size_t umark = uart_log.size();         // the same on the MiSTer UART
	for (char *tok = strtok(sc, "|"); tok; tok = strtok(0, "|")) {
		if (tok[0] == '@') {
			bool ok = wait_done(sbudget, tok + 1, mark);
			printf("\n[%llu] --- waiting for \"%s\": %s\n",
			       (unsigned long long)cycles, tok + 1, ok ? "seen" : "NOT seen");
			size_t at = tto_log.find(tok + 1, mark);
			if (at != std::string::npos)
				mark = at + strlen(tok + 1);
			continue;
		}
		if (!strcmp(tok, "!R")) {               // OSD Reset
			printf("\n[%llu] --- OSD reset\n", (unsigned long long)cycles);
			tb->rst_sys = 1; run(100); tb->rst_sys = 0;
			run(300000);
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'C') {   // !Cfile: checkpoint
			save_state(tok + 2);
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'W') {   // !Wn: just run n clocks
			run(strtoull(tok + 2, 0, 0));
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'D') {   // !Dfile@addr:count (hex):
			// memory, count longwords from addr, into a file
			char *at = strrchr(tok, '@');
			if (!at) continue;
			*at = 0;
			unsigned a = strtoul(at + 1, 0, 16), n = 1;
			if (const char *c = strchr(at + 1, ':')) n = strtoul(c + 1, 0, 16);
			FILE *df = fopen(tok + 2, "wb");
			if (!df) { perror(tok + 2); continue; }
			for (unsigned k = 0; k < n; k++, a += 4) {
				unsigned lo = R->tb_top__DOT__sdram__DOT__mem[(a >> 1) & 0xFFFFFF];
				unsigned hi = R->tb_top__DOT__sdram__DOT__mem[((a >> 1) + 1) & 0xFFFFFF];
				unsigned v = (hi << 16) | lo;
				fwrite(&v, 4, 1, df);
			}
			fclose(df);
			printf("\n[%llu] --- memory written to %s\n", (unsigned long long)cycles, tok + 2);
			continue;
		}
		if (tok[0] == '#') {                    // #text: typed on the MiSTer UART
			printf("\n[%llu] --- on the UART: %s\n", (unsigned long long)cycles, tok + 1);
			for (const char *t = tok + 1; *t; t++) {
				if (*t == '~') uart_out.push_back('\r');
				else if (*t == '^' && t[1]) { t++; uart_out.push_back(*t & 0x1f); }
				else uart_out.push_back(*t);
			}
			umark = uart_log.size();
			while (!uart_out.empty()) tick();
			run(200000);
			continue;
		}
		if (tok[0] == '%') {                    // %text: waits for it on the UART
			uint64_t limit = cycles + sbudget;
			while (cycles < limit && uart_log.find(tok + 1, umark) == std::string::npos)
				tick();
			size_t at = uart_log.find(tok + 1, umark);
			printf("\n[%llu] --- waiting on the UART for \"%s\": %s\n",
			       (unsigned long long)cycles, tok + 1,
			       at != std::string::npos ? "seen" : "NOT seen");
			if (at != std::string::npos)
				umark = at + strlen(tok + 1);
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'P') {   // !P1, !P0: the console
			tb->cs_wprot = atoi(tok + 2);   // RL02's WRITE PROT button
			printf("\n[%llu] --- console RL02 write protect %s\n",
			       (unsigned long long)cycles, tb->cs_wprot ? "on" : "off");
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'M' && tok[2] >= '0' && tok[2] <= '8') {
			// !Mnfile: another image in the OSD (0, 1 the RP07s, 2 the
			// console pack, 3, 4 the tapes, 5 to 8 the UDA50's disks); no
			// file: the drive empty
			while (!hps.quiet()) tick();
			hps.change(tok[2] - '0', tok + 3, cycles);
			printf("\n[%llu] --- drive %c: %s\n", (unsigned long long)cycles,
			       tok[2], tok[3] ? tok + 3 : "empty");
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'K') {   // !K1, !K0: the 8600's
			tb->sw_disable = atoi(tok + 2); // front panel, Local/Disable
			printf("\n[%llu] --- terminal switch at %s\n", (unsigned long long)cycles,
			       tb->sw_disable ? "Local/Disable" : "Local");
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'B') {   // !Bn: OSD Load Address n
			tb->load_base = atoi(tok + 2);
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'S') {   // !S0, !S1: Start Address 200
			tb->start_200 = atoi(tok + 2);
			continue;
		}
		if (tok[0] == '!' && tok[1] == 'L') {   // !Lfile: OSD Load Program,
			// with whatever is running; !L+wfile waits for a CPU write
			// cycle to be in flight first, !L+rfile for a read cycle
			if (tok[2] == '+' && (tok[3] == 'w' || tok[3] == 'r')) {
				int want_w = tok[3] == 'w';
				for (int i = 0; i < 50000000; i++) {
					if (R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cpu_stb &&
					    R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cpu_write == want_w)
						break;
					tick();
				}
				tok += 2;
			}
			FILE *lf = fopen(tok + 2, "rb");
			if (!lf) { perror(tok + 2); continue; }
			std::vector<unsigned char> ld;
			int lc;
			while ((lc = fgetc(lf)) != EOF) ld.push_back(lc);
			fclose(lf);
			printf("\n[%llu] --- loading %s (CPU state %d, stb %d, write %d,"
			       " xpush %d)\n", (unsigned long long)cycles, tok + 2,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__state,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cpu_stb,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cpu_write,
			       R->tb_top__DOT__sys__DOT__core__DOT__cpu__DOT__cpu_xpush);
			download(ld);
			continue;
		}
		printf("\n[%llu] --- typing: %s\n", (unsigned long long)cycles, tok);
		mark = tto_log.size();
		type(tok);
		run(2000000);
	}
	free(sc);
}

// the end of a run: the screen, a frame, the counters, the logs
static int finish(const char *ppm) {
	dump_screen();
	// wait for the cursor blink phase so the frame shows the cursor
	while (!(R->tb_top__DOT__sys__DOT__term__DOT__frame & 16)) tick();
	grab_frame(ppm);
	printf("audio %d, cycles %llu\n", tb->audio, (unsigned long long)cycles);
	if (tb->deuna)
		printf("DEUNA: %llu frames sent, %llu received\n",
		       (unsigned long long)eth.ntx, (unsigned long long)eth.nrx);
	printf("MiSTer UART captured %zu bytes; last line: ", uart_log.size());
	{
		size_t e = uart_log.find_last_not_of("\r\n");
		size_t b = (e == std::string::npos) ? 0 : uart_log.find_last_of('\n', e);
		for (size_t i = (b == std::string::npos ? 0 : b + 1); i <= e && i < uart_log.size(); i++)
			putchar(uart_log[i] >= 0x20 ? uart_log[i] : '.');
		putchar('\n');
	}
	printf("cache: %llu hits, %llu misses (%.1f%% hit rate)\n",
	       (unsigned long long)nhit, (unsigned long long)nmiss,
	       (nhit + nmiss) ? 100.0 * nhit / (nhit + nmiss) : 0.0);
	printf("cpu: %llu instructions in %llu running clocks, CPI %.2f, %.3f MIPS at 50 MHz\n",
	       (unsigned long long)ninst, (unsigned long long)nrun,
	       ninst ? (double)nrun / ninst : 0.0,
	       nrun ? 50.0 * ninst / nrun : 0.0);
	if (itr) fclose(itr);
	if (prof_on) prof_print();
	if (sprof_on) sprof_print();
	if (const char *tl = getenv("TTOLOG")) {        // everything the CPU printed
		FILE *f = fopen(tl, "wb");
		if (f) { fwrite(tto_log.data(), 1, tto_log.size(), f); fclose(f); }
	}
	if (const char *ul = getenv("UARTLOG")) {       // everything on the MiSTer UART
		FILE *f = fopen(ul, "wb");
		if (f) { fwrite(uart_log.data(), 1, uart_log.size(), f); fclose(f); }
	}
	if (const char *md = getenv("MEMDUMP")) {       // addr:count,... (hex)
		std::string spec(md);
		size_t p = 0;
		while (p < spec.size()) {
			size_t e = spec.find(',', p);
			std::string it = spec.substr(p, e == std::string::npos ? std::string::npos : e - p);
			unsigned a = strtoul(it.c_str(), 0, 16), n = 1;
			size_t c = it.find(':');
			if (c != std::string::npos) n = strtoul(it.c_str() + c + 1, 0, 16);
			for (unsigned k = 0; k < n; k++, a += 4) {
				unsigned lo = R->tb_top__DOT__sdram__DOT__mem[(a >> 1) & 0xFFFFFF];
				unsigned hi = R->tb_top__DOT__sdram__DOT__mem[((a >> 1) + 1) & 0xFFFFFF];
				printf("M %08X %08X\n", a, (hi << 16) | lo);
			}
			if (e == std::string::npos) break;
			p = e + 1;
		}
	}
	delete tb;
	return 0;
}

int main(int argc, char **argv) {
	Verilated::commandArgs(argc, argv);
	tb = new Vtb_top;
	const char *prog = argc > 1 ? argv[1] : "software/hello.bin";
	int base = argc > 2 ? atoi(argv[2]) : 0;
	const char *keys = argc > 3 ? argv[3] : "";
	const char *ppm = argc > 4 ? argv[4] : "frame.ppm";

	tb->clk = 0; tb->rst_mem = 1; tb->rst_sys = 1;
	tb->load_base = base; tb->autostart = getenv("NOAUTO") ? 0 : 1; tb->color = 0; tb->kbd_es = 0;
	tb->term_7bit = getenv("TERM7") ? 1 : 0;	// the OSD's Terminal: 7 bits
	tb->ps2_key = 0; tb->ioctl_download = 0; tb->ioctl_wr = 0;
	tb->start_200 = getenv("START200") ? 1 : 0;
	tb->boot_dev = getenv("BOOTDEV") ? atoi(getenv("BOOTDEV")) & 3 :
	               getenv("BOOTUNIT") ? atoi(getenv("BOOTUNIT")) & 1 : 0;
	tb->boot_r5 = getenv("BOOTR5") ? strtoul(getenv("BOOTR5"), 0, 16) : 0;
	tb->selftest_en = getenv("NOTEST") ? 0 : 1;
	prof_on = getenv("PROFILE") ? 1 : 0;
	sprof_on = getenv("STATEPROF") ? 1 : 0;
	tb->selftest_go = 0; tb->uart_rxd = 1;
	tb->uart_dz = getenv("UARTDZ") ? 1 : 0;	// the OSD's UART: DZ11 line 0
	tb->deuna = getenv("DEUNA") ? 1 : 0;	// the OSD's DEUNA: on
	tb->uda = getenv("NOUDA") ? 0 : 1;	// the OSD's UDA50: on
	tb->du_mech = getenv("UDAMECH") ? 1 : 0;
	tb->net = getenv("DENET") ? atoi(getenv("DENET")) & 3 : 0;	// and its network
	tb->cs_wprot = getenv("CSWPROT") ? 1 : 0;	// the console RL02's WRITE PROT
	// the OSD's Console: VAX 8600, with its Restart Switch at CONSOLE: halt,
	// boot, rb (Restart/Boot), rh (Restart/Halt); LOCDIS: the terminal switch
	if (const char *con = getenv("CONSOLE")) {
		tb->con_8600 = 1;
		tb->sw_restart = !strcmp(con, "boot") ? 1 : !strcmp(con, "rb") ? 2 : !strcmp(con, "rh") ? 3 : 0;
	}
	tb->sw_disable = getenv("LOCDIS") ? 1 : 0;
	eth.init();
	if (const char *ub = getenv("UARTBAUD")) uart_cpb = 50000000 / atoi(ub);
	if (const char *up = getenv("UARTPAR")) uart_par = up[0];
	tb->rdphase_sel = getenv("PHASE") ? atoi(getenv("PHASE")) : 0;
	tb->diag = getenv("DIAG") ? atoi(getenv("DIAG")) & 3 : 0;
	tb->cpu_8600 = getenv("CPU8600") ? 1 : 0;	// the OSD's CPU Speed: VAX 8600
	tb->sdram_sz = 0;                       // the HPS reports it later
	hps.init(HpsPorts{{&tb->dk_lba0, &tb->dk_lba1, &tb->dk_lba2, &tb->dk_lba3, &tb->dk_lba4,
	                   &tb->dk_lba5, &tb->dk_lba5, &tb->dk_lba5, &tb->dk_lba5},
	                  &tb->dk_rd, &tb->dk_wr,
	                  &tb->dk_ack, &tb->dk_buff_addr, &tb->dk_buff_dout,
	                  &tb->dk_buff_wr, {&tb->dk_buff_din0, &tb->dk_buff_din1,
	                  &tb->dk_buff_din2, &tb->dk_buff_din3, &tb->dk_buff_din4,
	                  &tb->dk_buff_din5, &tb->dk_buff_din5, &tb->dk_buff_din5,
	                  &tb->dk_buff_din5},
	                  &tb->img_mounted, &tb->img_readonly, &tb->img_size,
	                  &tb->dk_blk_cnt5});
	run(20);
#ifdef SAVABLE
	if (const char *rf = getenv("RESTORE")) {      // from a checkpoint
		restore_state(rf);
		if (getenv("UARTDZ")) tb->uart_dz = 1;	// (the OSD can change it now)
		run_session();
		return finish(ppm);
	}
#endif
	// after the first eval, so the model's initial block has already run
	if (const char *mf = getenv("MEMFILL")) {
		unsigned v = strtoul(mf, 0, 0), x = 0x12345678;
		bool rnd = !strcmp(mf, "rand");
		for (unsigned i = 0; i < (1u << 24); i++) {
			if (rnd) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; }
			R->tb_top__DOT__sdram__DOT__mem[i] = rnd ? (x & 0xFFFF) : v;
		}
		printf("SDRAM filled with %s\n", rnd ? "pseudo-random data" : mf);
	}
	tb->rst_mem = 0;
	run(10);
	tb->rst_sys = 0;

	while (!R->tb_top__DOT__sys__DOT__mem_ready) tick();
	printf("[%llu] SDRAM ready\n", (unsigned long long)cycles);
	// the HPS announces the module a little later, as on real hardware
	run(30000);
	tb->sdram_sz = 0x8001;                  // valid, 32 MB
	run(20);
	// the time of day, as MiSTer Main sends it when the core loads
	// (hps_io RTC: BCD, local time): RTC="YYYY-MM-DD HH:MM:SS", default
	// 2026-11-27 10:00:00 so that runs repeat; RTC=none sends nothing
	{
		const char *rt = getenv("RTC");
		int Y = 2026, Mo = 11, D = 27, h = 10, mi = 0, se = 0;
		if (rt && strcmp(rt, "none") &&
		    sscanf(rt, "%d-%d-%d %d:%d:%d", &Y, &Mo, &D, &h, &mi, &se) != 6) {
			printf("RTC: use YYYY-MM-DD HH:MM:SS\n");
			return 1;
		}
		if (!rt || strcmp(rt, "none")) {
			auto b = [](int v) { return (unsigned)((v / 10) << 4 | (v % 10)); };
			tb->rtc[0] = b(se) | b(mi) << 8 | b(h) << 16 | b(D) << 24;
			tb->rtc[1] = b(Mo) | b(Y % 100) << 8 | 0x40u << 24;
			tb->rtc[2] = 1;                 // RTC<64> toggles: a new value
			printf("[%llu] RTC %04d-%02d-%02d %02d:%02d:%02d\n",
			       (unsigned long long)cycles, Y, Mo, D, h, mi, se);
		}
	}
	// the disk images the user has mounted
	for (int u = 0; u < HpsDisk::NU; u++)
		for (int k = 0; k < 3; k++) { hps.mount_step(u, k); tick(); }
	if (!getenv("NOHPSRST")) {
		// MiSTer Main: UIO_SET_MEMSZ, then status[0] = 1 a few microseconds
		// later, held while it loads the saved settings, then released
		uint64_t len = getenv("HPSRST") ? strtoull(getenv("HPSRST"), 0, 0) : 2000000ULL;
		run(1000);
		tb->rst_sys = 1;
		printf("[%llu] HPS holds the core in reset\n", (unsigned long long)cycles);
		run(len);
		tb->rst_sys = 0;
		printf("[%llu] HPS releases the reset\n", (unsigned long long)cycles);
	}
	{
		// optional fault injection: corrupt one longword once the test has
		// finished writing, to exercise the FAIL report
		const char *flt = getenv("FAULT");
		unsigned flw = flt ? strtoul(flt, 0, 0) : 0;
		bool done = !flt;
		while (R->tb_top__DOT__sys__DOT__st_pending || R->tb_top__DOT__sys__DOT__st_busy) {
			tick();
			if (!done && R->tb_top__DOT__sys__DOT__selftest__DOT__tst == 3) {
				R->tb_top__DOT__sdram__DOT__mem[flw * 2] ^= 0x0040;
				printf("[%llu] injected a fault at longword 0x%X\n",
				       (unsigned long long)cycles, flw);
				done = true;
			}
		}
	}
	printf("[%llu] self test done, fail=%d, phases ok=%X, using phase %d\n",
	       (unsigned long long)cycles,
	       R->tb_top__DOT__sys__DOT__st_fail,
	       R->tb_top__DOT__sys__DOT__selftest__DOT__ok,
	       R->tb_top__DOT__sys__DOT__st_best);
	run(200000);   // monitor prints the halt code after reset
	if (getenv("BANNER")) { dump_screen(); grab_frame(ppm); delete tb; return 0; }

	// PRELOAD=file@hexaddr: put a file straight into the SDRAM model, as if
	// an earlier program had been loaded there (memory left over from it)
	if (const char *pl = getenv("PRELOAD")) {
		std::string spec(pl);
		size_t at = spec.find('@');
		std::string fn = spec.substr(0, at);
		unsigned pa = (at == std::string::npos) ? 0 : strtoul(spec.c_str() + at + 1, 0, 16);
		FILE *pf = fopen(fn.c_str(), "rb");
		if (!pf) { perror(fn.c_str()); return 1; }
		int ch, n = 0;
		while ((ch = fgetc(pf)) != EOF) {
			unsigned a = pa + n++;
			unsigned short &w = R->tb_top__DOT__sdram__DOT__mem[a >> 1];
			w = (a & 1) ? ((w & 0x00FF) | (ch << 8)) : ((w & 0xFF00) | ch);
		}
		fclose(pf);
		printf("preloaded %s (%d bytes) at 0x%X\n", fn.c_str(), n, pa);
	}

	// ---- download like hps_io: one byte per ioctl_wr pulse, honour ioctl_wait
	FILE *f = fopen(prog, "rb");
	if (!f) { perror(prog); return 1; }
	std::vector<unsigned char> data;
	int c;
	while ((c = fgetc(f)) != EOF) data.push_back(c);
	fclose(f);
	download(data);

	// ---- verify memory through the SDRAM model
	static const unsigned bases[4] = {0x1000, 0x0, 0x200, 0x10000};
	unsigned b0 = getenv("BOOT") ? 0x200 : bases[base & 3];
	int bad = 0;
	for (size_t i = 0; i < data.size(); i++) {
		unsigned a = b0 + i;
		unsigned hw = R->tb_top__DOT__sdram__DOT__mem[a >> 1];
		unsigned v = (a & 1) ? (hw >> 8) : (hw & 0xff);
		if (v != data[i] && bad++ < 5)
			printf("mem[%x] = %02x, expected %02x\n", a, v, data[i]);
	}
	printf("memory check: %s (%d mismatches)\n", bad ? "FAIL" : "OK", bad);

	// ---- let autostart and the program run
	const char *bud = getenv("BUDGET");
	uint64_t budget = bud ? strtoull(bud, 0, 0) : 40000000ULL;
	const char *u1 = getenv("UNTIL");
	bool done = wait_done(budget, u1 ? u1 : "DONE");
	printf("\n[%llu] stage 1 (%s): %s\n", (unsigned long long)cycles,
	       u1 ? u1 : "DONE", done ? "matched" : "NOT matched");

	// ---- keyboard, then an optional second wait
	if (*keys) {
		printf("[%llu] typing \"%s\"\n", (unsigned long long)cycles, keys);
		type(keys);
		run(500000);
		const char *u2 = getenv("UNTIL2");
		if (u2) {
			bool d2 = wait_done(budget, u2);
			printf("\n[%llu] stage 2 (%s): %s\n", (unsigned long long)cycles,
			       u2, d2 ? "matched" : "NOT matched");
		}
	}

	if (argc > 5 && !strcmp(argv[5], "again")) {
		// user reset: memory must survive, then a second download + autostart
		printf("[%llu] OSD reset\n", (unsigned long long)cycles);
		tb->rst_sys = 1; run(100); tb->rst_sys = 0;
		run(300000);
		type("1000P~");
		run(300000);
		download(data);
		done = wait_done(40000000ULL, "DONE");
		printf("\n[%llu] second run finished: %s\n", (unsigned long long)cycles, done ? "yes" : "NO");
	}

	run_session();
	return finish(ppm);
}
