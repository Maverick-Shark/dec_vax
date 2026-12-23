/*
 * csl_tb.cpp - the 8600's console module (rtl/mister/vax_csl.v with t11.v and
 * its firmware) alone: a console pack, a terminal, and a model of what the
 * CPU answers on its console port. DEC's console program runs on it as in
 * the whole machine, several times faster to simulate.
 *
 *   make -C sim csl
 *   sim/obj_csl/Vcsl PACK [options]            (from the project's root)
 *
 *   PACK      an image of the console pack; it is written to
 *   -p XX     the front panel's switches, hex (8B: HALT and LOCAL; 4B: BOOT)
 *   -i text   what the operator types: ~ is Return, ^X Ctrl+X, | a pause;
 *             \- takes the pack out of the drive, \+ puts it back; {text}
 *             waits until the console has printed text
 *   -w N      a pause, in clocks (20 million)
 *   -c N      when the CPU runs it prints the digits and the letters over and
 *             over, writing TXDB N clocks after it finds TXCS<7> set; at the
 *             end it says how many were lost, and how long one takes
 *   -n N      how long, in millions of clocks (300)
 *   -q        to end a pause after the last thing was typed
 *   -t file   a trace: the console software's accesses to the I/O page (but
 *             the busiest), the packets for the CSM, what the CPU was asked,
 *             the lights
 *   -T A B    from clock A to B, all of the accesses, and the firmware's PC
 *   -P file A the console software's PC at every instruction, from clock A
 *   -B PC     stop there (octal; from -P's clock on)
 *   -d file   at the end, the console's memory
 *
 * tests/console/run.py runs it. SPDX-License-Identifier: BSD-2-Clause
 */
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <string>
#include "Vcsl.h"
#include "Vcsl___024root.h"
#include "verilated.h"

typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64;
typedef unsigned long long ull;

static Vcsl *top;
#define V(name) (top->rootp->vax_csl__DOT__##name)
#define T(name) (top->rootp->vax_csl__DOT__t11__DOT__##name)

static u64 clk;
static FILE *trace;

/* ------------------------------------------------------------- the pack */
static FILE *pack;
static u64 psize, mount_at = 30;
static bool packin = true;

static void disk()
{
	static int st, n;
	static u8 buf[512];

	top->sd_buff_wr = 0;
	switch (st) {
	case 0:                                 /* a request? */
		if (top->sd_rd || top->sd_wr) {
			st = top->sd_rd ? 1 : 4;
			n = 400;
		}
		break;
	case 1:                                 /* read: after a while */
		if (--n)
			break;
		if (trace)
			fprintf(trace, "%llu read block %u\n", (ull)clk, top->sd_lba);
		memset(buf, 0, 512);
		fseek(pack, (long)top->sd_lba * 512, SEEK_SET);
		if (fread(buf, 1, 512, pack)) {}
		top->sd_ack = 1;
		st = 2;
		n = 0;
		break;
	case 2:                                 /* a byte every two clocks */
		if (n < 1024) {
			if (!(n & 1)) {
				top->sd_buff_addr = n >> 1;
				top->sd_buff_dout = buf[n >> 1];
				top->sd_buff_wr = 1;
			}
			n++;
		} else {
			top->sd_ack = 0;
			st = 3;
			n = 4;
		}
		break;
	case 3:
		if (!--n)
			st = 0;
		break;
	case 4:                                 /* write */
		if (--n)
			break;
		top->sd_ack = 1;
		top->sd_buff_addr = 0;
		st = 5;
		n = 0;
		break;
	case 5:
		if ((n & 3) == 3) {
			buf[n >> 2] = top->sd_buff_din;
			if (n >> 2 == 511) {
				fseek(pack, (long)top->sd_lba * 512, SEEK_SET);
				fwrite(buf, 1, 512, pack);
				fflush(pack);
				if (trace)
					fprintf(trace, "%llu write block %u\n", (ull)clk, top->sd_lba);
				top->sd_ack = 0;
				st = 3;
				n = 4;
				break;
			}
			top->sd_buff_addr = (n >> 2) + 1;
		}
		n++;
		break;
	}
}

/* -------------------------------------------------------------- the CPU
 * 32 MB, the registers, the PAMM and an SBIA on ABus slot 0. It does not run
 * programs: it runs until it is stopped. */
static u32 *vm, gpr[32], ipr[128], sbia[64], pamloc;
static long prints = -1;                /* -c */
static u64 printed, p_from, p_to;
static u8 pamm[1024], haltpos;
static bool running;

static u32 rd1(int sp, u32 a)
{
	switch (sp) {
	case 0: case 1:
		if (a >> 29 & 1) {
			if (pamm[512 + (a >> 20 & 511)] == 0x18 &&
			    (a & 0xFFFFF) >= 0x80000 && (a & 0xFFFFF) < 0x80100)
				return sbia[(a & 0xFF) >> 2];
			return 0;
		}
		return pamm[a >> 20 & 511] > 7 ? 0 : vm[(a & 0x1FFFFFF) >> 2];
	case 2:
		return gpr[a & 31];
	default:
		if ((a & 127) == 0x40)
			return (pamloc & 0x3FF00000) | pamm[(pamloc >> 20) & 1023];
		return ipr[a & 127];
	}
}

static void wr1(int sp, u32 a, u32 v)
{
	switch (sp) {
	case 0: case 1:
		if (a >> 29 & 1) {
			if ((a & 0xFFFFF) >= 0x80004 && (a & 0xFFFFF) < 0x80100)
				sbia[(a & 0xFF) >> 2] = v;
		} else if (pamm[a >> 20 & 511] <= 7)
			vm[(a & 0x1FFFFFF) >> 2] = v;
		return;
	case 2:
		gpr[a & 31] = v;
		return;
	default:
		if ((a & 127) == 0x40) pamm[v >> 20 & 1023] = v & 31;
		else if ((a & 127) == 0x41) pamloc = v;
		else ipr[a & 127] = v;
	}
}

static void cpu()
{
	static int wait;
	static bool step;
	static u64 since;
	static const char *space[4] = { "memory", "virtual", "register", "IPR" };
	int sp = top->v_vmem ? 1 : top->v_reg ? 2 : top->v_ipr ? 3 : 0;
	u32 a = top->v_adr, sh = 0, mask = ~0u;

	if (sp < 2 && top->v_size != 2) {       /* a byte, a word: to the right */
		sh = 8 * (a & 3);
		mask = top->v_size ? 0xFFFF : 0xFF;
		a &= ~3;
	}
	if (!top->v_stb)
		top->v_ack = 0;
	else if (!running && !top->v_ack && ++wait >= 6) {
		wait = 0;
		if (top->v_we)
			wr1(sp, a, (rd1(sp, a) & ~(mask << sh)) | (top->v_wdat & mask) << sh);
		else
			top->v_rdat = rd1(sp, a) >> sh & mask;
		if (trace && !(top->v_we && !sp && !top->v_wdat))
			fprintf(trace, "%llu   CPU %s %s %08X = %08X\n", (ull)clk,
			        top->v_we ? "write" : "read", space[sp], top->v_adr,
			        top->v_we ? top->v_wdat : top->v_rdat);
		top->v_ack = 1;
	}
	if (top->v_cont && !running) {
		running = true;
		step = top->v_step;
		since = clk;
		if (trace)
			fprintf(trace, "%llu   CPU runs from %08X%s\n", (ull)clk, gpr[15],
			        step ? ", one instruction" : "");
	} else if (running && step && clk > since + 40) {
		running = false;
		haltpos = 3;                    /* cpu.v's HALT_STEP */
		gpr[15] += 2;
	}
	if (top->v_halt && running) {
		running = false;
		haltpos = 0x11;
		gpr[15] += 6;
		if (trace)
			fprintf(trace, "%llu   CPU stopped\n", (ull)clk);
	}
	top->v_halted = !running;
	top->v_haltpos = haltpos;

	/* TXCS and TXDB */
	static bool rdy;
	static u64 at;
	top->tx_ev = top->tx_dbev = 0;
	if (top->tx_set) {
		rdy = top->tx_id == 0;
		at = clk + prints;
	} else if (prints >= 0 && running && !step && rdy && clk >= at) {
		top->tx_db = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"[printed++ % 36];
		top->tx_ev = top->tx_dbev = 1;
		rdy = false;
		if (!p_from) p_from = clk;
		p_to = clk;
	}
}

/* --------------------------------------------------------- the terminal */
static const char *typed = "";
static u64 pause_clk = 20000000, typed_at;
static std::string said;
static size_t heard;

static void terminal()
{
	static u64 type_at, busy;

	if (top->tx_wr) {
		putchar(top->tx_data & 127);
		fflush(stdout);
		said += (char)(top->tx_data & 127);
		busy = clk + 200;
	}
	top->tx_rdy = clk >= busy && !top->tx_wr;
	if (top->rx_take)
		top->rx_rdy = 0;
	else if (*typed && !top->rx_rdy && clk >= type_at) {
		typed_at = clk;
		if (*typed == '|') {
			typed++;
			type_at = clk + pause_clk;
		} else if (*typed == '{') {
			const char *e = strchr(typed, '}');
			std::string want(typed + 1, e ? e - typed - 1 : strlen(typed + 1));
			size_t at = said.find(want, heard);
			if (at == std::string::npos) {
				type_at = clk + 1000;
				return;
			}
			heard = at + want.size();
			typed = e ? e + 1 : "";
			type_at = clk + 200000;
		} else if (*typed == '\\' && (typed[1] == '-' || typed[1] == '+')) {
			packin = typed[1] == '+';
			mount_at = clk + 1;
			typed += 2;
		} else {
			int c = *typed++;
			if (c == '~') c = 13;
			else if (c == '^') c = *typed++ & 31;
			top->rx_data = c;
			top->rx_rdy = 1;
			type_at = clk + 30000;
		}
	}
}

int main(int argc, char **argv)
{
	const char *name = nullptr, *dumpf = nullptr;
	FILE *pcf = nullptr;
	u64 limit = 300, pcfrom = 0, tfrom = ~0ull, tto = 0;
	int panel = 0x8B, lights = -1;
	long brkpc = -1;
	bool quit = false;

	Verilated::commandArgs(argc, argv);
	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "-p")) panel = strtoul(argv[++i], 0, 16);
		else if (!strcmp(argv[i], "-i")) typed = argv[++i];
		else if (!strcmp(argv[i], "-q")) quit = true;
		else if (!strcmp(argv[i], "-n")) limit = strtoull(argv[++i], 0, 0);
		else if (!strcmp(argv[i], "-w")) pause_clk = strtoull(argv[++i], 0, 0);
		else if (!strcmp(argv[i], "-c")) prints = strtol(argv[++i], 0, 0);
		else if (!strcmp(argv[i], "-t")) trace = fopen(argv[++i], "w");
		else if (!strcmp(argv[i], "-T")) {
			tfrom = strtoull(argv[++i], 0, 0);
			tto = strtoull(argv[++i], 0, 0);
		} else if (!strcmp(argv[i], "-P")) {
			pcf = fopen(argv[++i], "w");
			pcfrom = strtoull(argv[++i], 0, 0);
		} else if (!strcmp(argv[i], "-B")) brkpc = strtoul(argv[++i], 0, 8);
		else if (!strcmp(argv[i], "-d")) dumpf = argv[++i];
		else if (argv[i][0] != '+') name = argv[i];
	}
	if (!name || !(pack = fopen(name, "r+b"))) {
		perror(name ? name : "PACK");
		return 1;
	}
	fseek(pack, 0, SEEK_END);
	psize = ftell(pack);

	vm = (u32 *)malloc(1 << 25);
	memset(vm, 0xA5, 1 << 25);
	memset(pamm, 31, sizeof pamm);
	sbia[0] = 0x10;
	top = new Vcsl;
	top->panel = panel;
	top->toy = 0x12345678;
	top->tx_mask = 1;
	top->v_halted = 1;

	for (clk = 0; clk < limit * 1000000; clk++) {
		if (quit && !*typed && clk > typed_at + pause_clk)
			break;
		top->rst = clk < 20;
		top->img_mounted = clk == mount_at;
		top->img_size = packin ? psize : 0;
		top->img_readonly = 0;
		if (clk % 500000 == 0)
			top->toy++;
		disk();
		cpu();
		terminal();
		top->clk = 0;
		top->eval();

		bool acc = V(stb) && V(rdy), c1 = V(ctx), fetch = T(state) == 2;
		bool all = clk >= tfrom && clk <= tto;
		unsigned a = V(adr);
		if (trace && acc && !c1 && a >= 0174000 &&
		    (all || ((a != 0174401 || !V(we)) && a != 0174402 && (a & ~017) != 0176000)))
			fprintf(trace, "%llu %06o %s %06o = %06o\n", (ull)clk, T(rf)[7],
			        V(we) ? "w" : "r", a, V(we) ? V(dout) : V(cell_q));
		if (trace && acc && c1 && V(we) && a == 0174012)
			fprintf(trace, "%llu   CSM answers %03o\n", (ull)clk, V(dout) & 255);
		if (trace && acc && c1 && fetch && all)
			fprintf(trace, "%llu      firmware %06o\n", (ull)clk, a);
		if (pcf && acc && !c1 && fetch && clk >= pcfrom)
			fprintf(pcf, "%06o\n", a);
		if (acc && !c1 && fetch && a == brkpc && clk >= pcfrom)
			break;

		top->clk = 1;
		top->eval();
		if (trace && top->leds != lights)
			fprintf(trace, "%llu   lights %X\n", (ull)clk, lights = top->leds);
	}

	if (dumpf) {
		FILE *f = fopen(dumpf, "wb");
		for (int i = 0; i < 131072; i++) {
			fputc(V(ram0)[i], f);
			fputc(V(ram1)[i], f);
		}
		fclose(f);
	}
	if (prints >= 0) {
		/* what was printed, in the console's output: runs of the sequence */
		static const char *abc = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ";
		size_t at = said.find("0123456789ABCDEFGHIJ");
		int next = 0, seen = 0, lost = 0;
		for (size_t i = at; i != std::string::npos && i < said.size(); i++) {
			const char *q = strchr(abc, said[i]);
			if (!said[i] || !q)
				continue;
			lost += (q - abc - next + 36) % 36;
			next = (q - abc + 1) % 36;
			seen++;
		}
		printf("\n[the CPU printed %llu characters, one in %llu clocks: %d seen, %d lost]",
		       (ull)printed, (ull)(printed > 1 ? (p_to - p_from) / (printed - 1) : 0), seen, lost);
	}
	printf("\n[%llu million clocks, T-11 at %06o, firmware at %06o%s]\n",
	       (ull)clk / 1000000, T(rf)[7], T(rf)[15], *typed ? ", not all typed" : "");
	return 0;
}
