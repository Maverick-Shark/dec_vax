/*
 * t11_tb.cpp - the console processor (rtl/mister/t11.v) against a model of
 * the DCT11's instructions, one instruction at a time, over random
 * instructions, registers and memory.
 *
 *   make -C sim t11 && sim/obj_t11/Vt11 [first seed] [programs]
 *
 * Both have 64 KB of flat memory with the same random contents. After every
 * instruction (the core's next fetch) the registers, the PSW and the memory
 * words written are compared. Interrupts are requested at random too; the
 * model takes one when the core does.
 *
 * SPDX-License-Identifier: BSD-2-Clause
 */
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include "Vt11.h"
#include "Vt11___024root.h"
#include "verilated.h"

typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32;

static u8 mem[65536], ref[65536];
static u16 r[8];
static u8 psw;
static bool waiting, halted, tpend;
static u32 wadr[8]; static int nw;      /* what the model wrote */

static u32 seed;
static u32 rnd() { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return seed; }

enum { C = 1, V = 2, Z = 4, N = 8, T = 16 };

/* ------------------------------------------------------------ the model */
static u16 rw(u16 a) { a &= ~1; return ref[a] | ref[a + 1] << 8; }
static void ww(u16 a, u16 v) { a &= ~1; ref[a] = v; ref[a + 1] = v >> 8; wadr[nw++ & 7] = a; }
static void wb(u16 a, u8 v) { ref[a] = v; wadr[nw++ & 7] = a & ~1; }
static void push(u16 v) { r[6] -= 2; ww(r[6], v); }
static u16 pop() { u16 v = rw(r[6]); r[6] += 2; return v; }
static void trapto(u16 v) { push(psw); push(r[7]); r[7] = rw(v); psw = rw(v + 2); waiting = false; tpend = false; }
#define REG 0x10000
static u32 ea(int m, bool byte)
{
	int n = m & 7; u16 a; int inc = byte && n < 6 ? 1 : 2;
	switch (m >> 3) {
	case 0: return REG + n;
	case 1: return r[n];
	case 2: a = r[n]; r[n] += inc; return a;
	case 3: a = r[n]; r[n] += 2; return rw(a);
	case 4: r[n] -= inc; return r[n];
	case 5: r[n] -= 2; return rw(r[n]);
	case 6: a = rw(r[7]); r[7] += 2; return (u16)(a + r[n]);
	default: a = rw(r[7]); r[7] += 2; return rw(a + r[n]);
	}
}
static u16 get(u32 a, bool byte) { if (a >= REG) return byte ? r[a & 7] & 255 : r[a & 7]; return byte ? ref[a] : rw(a); }
static void put(u32 a, u16 v, bool byte)
{
	if (a >= REG) r[a & 7] = byte ? (r[a & 7] & 0xFF00) | (v & 255) : v;
	else if (byte) wb(a, v); else ww(a, v);
}
static void nz(u16 v, bool byte)
{
	psw &= ~(N | Z);
	if (byte ? v & 0200 : v & 0100000) psw |= N;
	if (!(byte ? v & 255 : v)) psw |= Z;
}
static void step()
{
	u16 op = rw(r[7]); bool trace = psw & T; r[7] += 2;
	bool b = op >> 15; u32 s, d; u16 x, y, z; u16 sg = b ? 0200 : 0100000, ms = b ? 0377 : 0177777;
	int o3 = op >> 12 & 7;
	tpend = trace;
	if (o3 >= 1 && o3 <= 6) {
		bool by = b && o3 != 6;
		s = ea(op >> 6 & 63, by); x = get(s, by);
		d = ea(op & 63, by);
		if (o3 == 1) {
			psw &= ~V; nz(x, by);
			if (by && d >= REG) r[d & 7] = (u16)(int16_t)(int8_t)x; else put(d, x, by);
			return;
		}
		y = get(d, by);
		switch (o3) {
		case 2: z = (x - y) & ms; psw &= ~15; nz(z, by); if ((x ^ y) & ~(y ^ z) & sg) psw |= V; if (x < y) psw |= C; return;
		case 3: psw &= ~V; nz(x & y, by); return;
		case 4: z = y & ~x; psw &= ~V; nz(z, by); put(d, z, by); return;
		case 5: z = y | x; psw &= ~V; nz(z, by); put(d, z, by); return;
		case 6: psw &= ~15;
			if (!b) { z = x + y; if (~(x ^ y) & (x ^ z) & 0100000) psw |= V; if (z < x) psw |= C; }
			else { z = y - x; if ((x ^ y) & ~(x ^ z) & 0100000) psw |= V; if (y < x) psw |= C; }
			nz(z, false); put(d, z, false); return;
		}
	}
	if (o3 == 7) {
		int f = op >> 9 & 7;
		if (!b && f == 4) { x = r[op >> 6 & 7]; d = ea(op & 63, false); z = get(d, false) ^ x; psw &= ~V; nz(z, false); put(d, z, false); return; }
		if (!b && f == 7) { if (--r[op >> 6 & 7]) r[7] -= 2 * (op & 63); return; }
		trapto(010); return;
	}
	if (!(op & 004000) && (b || (op & 003400))) {
		bool n = psw & N, zf = psw & Z, v = psw & V, c = psw & C, t = false;
		switch ((op >> 8 & 7) | (b ? 8 : 0)) {
		case 1: t = true; break; case 2: t = !zf; break; case 3: t = zf; break;
		case 4: t = n == v; break; case 5: t = n != v; break;
		case 6: t = !zf && n == v; break; case 7: t = zf || n != v; break;
		case 8: t = !n; break; case 9: t = n; break; case 10: t = !c && !zf; break; case 11: t = c || zf; break;
		case 12: t = !v; break; case 13: t = v; break; case 14: t = !c; break; case 15: t = c; break;
		}
		if (t) r[7] += 2 * (int8_t)(op & 255);
		return;
	}
	if ((op & 0177000) == 004000) {
		if (!(op & 070)) { trapto(4); return; }
		d = ea(op & 63, false); push(r[op >> 6 & 7]); r[op >> 6 & 7] = r[7]; r[7] = d; return;
	}
	if ((op & 0177000) == 0104000) { trapto(op & 0400 ? 034 : 030); return; }
	if ((op & 0177700) == 0000100) { if (!(op & 070)) { trapto(4); return; } r[7] = ea(op & 63, false); return; }
	if ((op & 0177700) == 0000300) { d = ea(op & 63, false); z = get(d, false); z = z >> 8 | z << 8; put(d, z, false); psw &= ~15; nz(z, true); return; }
	if ((op & 0177770) == 0000200) { r[7] = r[op & 7]; r[op & 7] = pop(); return; }
	if ((op & 0177740) == 0000240) { if (op & 020) psw |= op & 15; else psw &= ~(op & 15); return; }
	if (op < 8) switch (op) {
		case 0: halted = true; return;
		case 1: waiting = true; return;
		case 2: r[7] = pop(); psw = pop(); tpend = psw & T; return;
		case 6: r[7] = pop(); psw = pop(); tpend = false; return;
		case 3: trapto(014); return;
		case 4: trapto(020); return;
		case 5: return;
		case 7: r[0] = 4; return;
	}
	switch (op & 077700) {
	case 005000: d = ea(op & 63, b); psw = (psw & ~15) | Z; put(d, 0, b); return;
	case 005100: d = ea(op & 63, b); z = ~get(d, b) & ms; psw &= ~V; psw |= C; nz(z, b); put(d, z, b); return;
	case 005200: d = ea(op & 63, b); z = (get(d, b) + 1) & ms; psw &= ~V; if (z == sg) psw |= V; nz(z, b); put(d, z, b); return;
	case 005300: d = ea(op & 63, b); z = (get(d, b) - 1) & ms; psw &= ~V; if (z == sg - 1) psw |= V; nz(z, b); put(d, z, b); return;
	case 005400: d = ea(op & 63, b); z = -get(d, b) & ms; psw &= ~15; if (z == sg) psw |= V; if (z) psw |= C; nz(z, b); put(d, z, b); return;
	case 005500: d = ea(op & 63, b); x = get(d, b); y = psw & C; z = (x + y) & ms; psw &= ~15; if (y && z == sg) psw |= V; if (y && !z) psw |= C; nz(z, b); put(d, z, b); return;
	case 005600: d = ea(op & 63, b); x = get(d, b); y = psw & C; z = (x - y) & ms; psw &= ~15; if (y && x == sg) psw |= V; if (y && !x) psw |= C; nz(z, b); put(d, z, b); return;
	case 005700: d = ea(op & 63, b); z = get(d, b); psw &= ~15; nz(z, b); return;
	case 006000: d = ea(op & 63, b); x = get(d, b); z = x >> 1 | (psw & C ? sg : 0); psw &= ~15; if (x & 1) psw |= C; break;
	case 006100: d = ea(op & 63, b); x = get(d, b); z = (x << 1 | (psw & C)) & ms; psw &= ~15; if (x & sg) psw |= C; break;
	case 006200: d = ea(op & 63, b); x = get(d, b); z = x >> 1 | (x & sg); psw &= ~15; if (x & 1) psw |= C; break;
	case 006300: d = ea(op & 63, b); x = get(d, b); z = x << 1 & ms; psw &= ~15; if (x & sg) psw |= C; break;
	case 006400: if (!b) { trapto(010); return; } d = ea(op & 63, true); psw = (psw & T) | (get(d, true) & ~T); return;
	case 006700: d = ea(op & 63, b);
		if (b) { x = psw; psw &= ~V; nz(x, true); if (d >= REG) r[d & 7] = (u16)(int16_t)(int8_t)x; else wb(d, x); return; }
		z = psw & N ? 0177777 : 0; psw &= ~(Z | V); if (!z) psw |= Z; put(d, z, false); return;
	default: trapto(010); return;
	}
	nz(z, b); if (!!(psw & N) != !!(psw & C)) psw |= V;
	put(d, z, b);
}

/* ------------------------------------------------------------- the core */
static Vt11 *top;
static bool pend;
static unsigned long clocks;
static void tick()
{
	/* the memory answers in the second clock, or later at random */
	top->clk = 0;
	top->ack = top->stb && pend;
	top->din = mem[top->adr & ~1] | mem[top->adr | 1] << 8;
	top->eval();
	if (top->stb && top->ack && top->we) {
		if (top->be & 1) mem[top->adr & ~1] = top->dout;
		if (top->be & 2) mem[top->adr | 1] = top->dout >> 8;
	}
	bool np = top->stb && !top->ack && (rnd() & 15) != 0;
	top->clk = 1; top->eval();
	pend = np;
	clocks++;
}
#define RF top->rootp->t11__DOT__rf
#define ST top->rootp->t11__DOT__state

static u16 pick()
{
	/* mostly instructions that do not leave the program */
	static const u16 ops[] = { 010000, 0110000, 020000, 0120000, 030000, 0130000, 040000, 0140000, 050000, 0150000, 060000, 0160000 };
	static const u16 sg[] = { 0300, 05000, 05100, 05200, 05300, 05400, 05500, 05600, 05700, 06000, 06100, 06200, 06300, 06700,
	    0105000, 0105100, 0105200, 0105300, 0105400, 0105500, 0105600, 0105700, 0106000, 0106100, 0106200, 0106300, 0106400, 0106700 };
	u32 k = rnd() % 100;
	if (k < 50) return ops[rnd() % 12] | (rnd() & 07777);
	if (k < 75) return sg[rnd() % 28] | (rnd() & 077);
	if (k < 80) return 074000 | (rnd() & 0777);
	if (k < 83) return 077000 | (rnd() & 0777);
	if (k < 90) return (rnd() & 0103400) | (rnd() & 0377);
	if (k < 92) return 0100 | (rnd() & 077);
	if (k < 94) return 04000 | (rnd() & 0777);
	if (k < 95) return 0200 | (rnd() & 077);
	if (k < 96) return rnd() & 7;
	return rnd();
}

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	u32 first = argc > 1 ? strtoul(argv[1], 0, 0) : 1, count = argc > 2 ? strtoul(argv[2], 0, 0) : 200;
	unsigned long ins = 0, traps = 0, ints = 0;
	top = new Vt11;
	for (u32 p = first; p < first + count; p++) {
		seed = p * 2654435761u + 1;
		for (int i = 0; i < 65536; i += 2) { u16 w = pick(); mem[i] = w; mem[i + 1] = w >> 8; }
		memcpy(ref, mem, sizeof mem);
		top->rst = 1; top->go0 = 0; top->ev1 = 0; top->irq_pri = 0; top->psw0_we = 0; pend = false;
		tick(); tick();
		/* context 1 waits at once; then context 0 gets its registers */
		mem[0] = 1; mem[1] = 0;
		top->rst = 0;
		while (top->ctx) tick();
		memcpy(mem, ref, sizeof mem);
		for (int i = 0; i < 8; i++) { r[i] = rnd(); if (rnd() & 1) r[i] &= ~1; RF[i] = r[i]; }
		r[7] &= ~1; RF[7] = r[7]; r[6] &= ~1; RF[6] = r[6];
		psw = rnd() & 0357;
		top->psw0_we = 1; top->psw0_wd = psw; tick(); top->psw0_we = 0;
		waiting = halted = tpend = false;
		top->go0 = 1;
		for (int n = 0; n < 400; n++) {
			/* odd addresses are of no interest: the T-11 has no trap */
			nw = 0;
			bool irq = rnd() % 40 == 0;
			u8 vec = rnd() & 0374; int pri = 1 + rnd() % 7;
			if (waiting) { irq = true; pri = 7; psw &= 0357; psw &= ~0340; top->psw0_we = 1; top->psw0_wd = psw; }
			top->irq_pri = irq ? pri : 0; top->irq_vec = vec >> 2;
			bool intr = false;
			if (tpend) { trapto(014); traps++; intr = true; }
			else if (irq && pri > psw >> 5) { trapto(vec); ints++; intr = true; }
			else if (waiting) { printf("stuck\n"); return 1; }
			else step();
			(void)intr;
			/* one instruction or trap of the core */
			int guard = 0;
			do { tick(); top->psw0_we = 0; } while (ST == 1 && ++guard < 100);
			top->irq_pri = 0;
			while (ST != 1 && ++guard < 400) tick();
			ins++;
			bool bad = guard >= 400;
			for (int i = 0; i < 8; i++) bad |= RF[i] != r[i];
			u8 q = top->psw0_q;
			bad |= q != psw;
			for (int i = 0; i < nw && i < 8; i++) bad |= mem[wadr[i]] != ref[wadr[i]] || mem[wadr[i] + 1] != ref[wadr[i] + 1];
			if (bad) {
				printf("seed %u, instruction %d: ir %06o\n", p, n, top->rootp->t11__DOT__ir);
				for (int i = 0; i < 8; i++) printf(" R%d %06o %06o%s\n", i, RF[i], r[i], RF[i] != r[i] ? " <--" : "");
				printf(" PSW %03o %03o\n", q, psw);
				for (int i = 0; i < nw && i < 8; i++) printf(" (%06o) %02x%02x %02x%02x\n", wadr[i], mem[wadr[i] + 1], mem[wadr[i]], ref[wadr[i] + 1], ref[wadr[i]]);
				return 1;
			}
			if (halted) break;
		}
		if (memcmp(mem, ref, sizeof mem)) { printf("seed %u: memory differs\n", p); return 1; }
	}
	printf("%u programs, %lu instructions (%lu interrupts, %lu trace traps), %.1f clocks each: ok\n",
	    count, ins, ints, traps, (double)clocks / ins);
	return 0;
}
