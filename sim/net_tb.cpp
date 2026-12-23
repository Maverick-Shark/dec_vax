// net_tb.cpp - random frames through the DEUNA and its mailbox (net_top.v:
// vax_deuna.v, vax_ethmb.v). The bench is the VAX's side of the Unibus - the
// DEUNA's registers, the memory its DMA reaches, the rings - and the HPS's
// side of the DDR3 (hpsddr.h), and knows what must come out at each end:
//
//   - what the VAX sends, from one to three entries, is in the transmit ring
//     of the mailbox, whole and in order, with the DEUNA's source address;
//   - what the HPS leaves there is in the VAX's receive ring if it is for the
//     DEUNA (its address, everybody's, a multicast address of its list),
//     with its CRC, over as many buffers as it takes, and not if it is not;
//   - when the VAX gives no receive buffers, twelve packets more wait in the
//     DEUNA for them, in their order, and the next are lost: RCBI, and the
//     counter;
//   - in internal loopback what the VAX sends to one of its addresses is in
//     its receive ring and nowhere else, and nothing comes from outside;
//     with HDPX clear it is in both, with the CRC error the guide says;
//   - a CRC the driver makes (DTCR) is the packet's, right or wrong: a wrong
//     one is a CRC error in loopback, and no frame for anybody on the wire;
//   - the maintenance messages the DEUNA answers on its own (User's Guide
//     4.10): loop messages of any skip count forwarded, request ID answered,
//     the system ID every so often; not with DMNT, not in the reset state;
//     while the DEUNA is ready and not running these and nothing else;
//   - a slot with no frame in it is passed over; frames for nobody are gone
//     when there is no program at the other end, or it stops, and the
//     DEUNA goes on; a program that starts again finds everything in place;
//   - the address the HPS gives is the DEUNA's from its next reset on.
//
//   make -C sim net && sim/obj_net/Vnet_top [seed] [rounds]
//
// SPDX-License-Identifier: BSD-2-Clause
#include <cstdarg>
#include "Vnet_top.h"
#include "Vnet_top___024root.h"
#include "verilated.h"
#include "hpsddr.h"

typedef std::vector<uint8_t> Frame;
static Vnet_top *top;
static uint64_t clk = 0;
static int errors = 0;
static uint32_t seed = 1;

static uint32_t rnd() {
	seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
	return seed;
}
static uint32_t rnd(uint32_t n) { return (rnd() >> 7) % n; }

static void bad(const char *fmt, ...) {
	va_list ap;
	va_start(ap, fmt);
	printf("%llu: ", (unsigned long long)clk);
	vprintf(fmt, ap);
	printf(" (the DEUNA's engine at %d, the mailbox's at %d)\n",
	       top->rootp->net_top__DOT__de__DOT__st, top->rootp->net_top__DOT__mb__DOT__st);
	va_end(ap);
	if (++errors > 20) { printf("too many errors\n"); exit(1); }
}

static uint32_t crc32(const Frame &f) {
	uint32_t c = ~0u;
	for (uint8_t b : f) {
		c ^= b;
		for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320 & -(c & 1));
	}
	return ~c;
}

// ---------------------------------------------------------------- the HPS
class Hps : public HpsDdr {
public:
	bool alive = true;               // the program runs
	bool stuck = false;              // it runs, but takes nothing
	uint64_t mac = 0xC00008002B0A0B0Cull;    // PMAC: 08-00-2B-0A-0B-0C, there
	std::deque<Frame> sent;          // from the DEUNA
	std::deque<Frame> post;          // for it (empty: a slot with no frame)
	unsigned gens = 0;

	Hps() { every = 64; }
	uint64_t word(unsigned i) { return mem[i]; }
	void setword(unsigned i, uint64_t v) { mem[i] = v; }
	bool empty() { return post.empty() && (uint32_t)mem[RXW] == (uint32_t)mem[RXR]; }
	bool taken() { return (uint32_t)mem[TXW] == (uint32_t)mem[TXR]; }
	uint64_t g = ~0ull;
private:
	void program(uint64_t) override {
		if (!alive || mem[MAGIC] != 0x5658455448303031ull) return;
		if (g != mem[GEN]) {
			g = mem[GEN];
			gens++;
			mem[PMAC] = mac;
		}
		if (mem[PMAC] != mac) mem[PMAC] = mac;
		if (stuck) return;
		if ((uint32_t)(mem[TXW] - mem[TXR]) > 8) bad("TXW %llX, TXR %llX",
		    (unsigned long long)mem[TXW], (unsigned long long)mem[TXR]);
		if ((uint32_t)mem[TXR] != (uint32_t)mem[TXW]) {
			unsigned s = 0x1000 + 0x800 * (mem[TXR] & 7), n = mem[s >> 3] & 0xFFFF;
			Frame f(n > 2000 ? 0 : n);
			for (unsigned i = 0; i < f.size(); i++) f[i] = rd8(s + 8 + i);
			sent.push_back(f);
			mem[TXR] = (uint32_t)(mem[TXR] + 1);
		}
		if (!post.empty() && (uint32_t)(mem[RXW] - mem[RXR]) < 16) {
			Frame f = post.front();
			post.pop_front();
			unsigned s = 0x5000 + 0x800 * (mem[RXW] & 15), n = 0;
			if (f.empty())
				n = ::rnd(2) ? ::rnd(18) : 1519 + ::rnd(500);
			else {
				uint32_t c = ::crc32(f);
				for (int k = 0; k < 4; k++) f.push_back(c >> (8 * k));
				for (unsigned i = 0; i < f.size(); i++) wr8(s + 8 + i, f[i]);
				n = f.size();
			}
			mem[s >> 3] = n;
			mem[RXW] = (uint32_t)(mem[RXW] + 1);
		}
	}
};
static Hps hps;

// ---------------------------------------------------------- the Unibus
static uint16_t mem16[1 << 17];
static unsigned d_wait = 0, g_wait = 0;
static bool d_busy = false;

static void tick() {
	top->clk = 0; top->eval();
	top->clk = 1; top->eval();
	clk++;
	// DMA: the bus given and taken back, a slave that takes its time
	if (top->dv_npr && !top->dv_npg) {
		if (!g_wait) g_wait = 1 + rnd(30);
		if (!--g_wait) top->dv_npg = 1;
	} else if (!top->dv_npr)
		top->dv_npg = 0;
	if (!top->dv_msyn) {
		top->dv_ssyn = 0;
		d_busy = false;
	} else if (!top->dv_ssyn) {
		if (!d_busy) { d_busy = true; d_wait = 1 + rnd(12); }
		if (!--d_wait) {
			unsigned a = top->dv_a;
			uint16_t &m = mem16[a >> 1];
			if (!top->dv_npg) bad("a DMA cycle without the bus");
			if (top->dv_c == 0) top->dv_rd = m;
			else if (top->dv_c == 2) m = top->dv_d;
			else if (top->dv_c == 3) m = a & 1 ? (m & 0xFF) | (top->dv_d & 0xFF00)
			                                   : (m & 0xFF00) | (top->dv_d & 0xFF);
			top->dv_ssyn = 1;
		}
	}
	hps.step(top, clk);
}
static void run(unsigned n) { while (n--) tick(); }

static void cycle(unsigned reg, int c, uint16_t d) {
	top->ub_a = 0774510 + reg; top->ub_c = c; top->ub_d = d;
	run(3);
	top->ub_msyn = 1;
	int t = 0;
	while (!top->ub_ssyn && ++t < 1000) tick();
	if (t >= 1000) bad("no answer at 774510+%u", reg);
}
static void endcycle() {
	top->ub_msyn = 0;
	while (top->ub_ssyn) tick();
}
static void wr(unsigned reg, uint16_t d) { cycle(reg, 2, d); endcycle(); }
static uint16_t rd(unsigned reg) { cycle(reg, 0, 0); uint16_t d = top->ub_rd; endcycle(); return d; }

static uint16_t await(uint16_t bits) {           // PCSR0 bits, then cleared
	int t = 0;
	uint16_t v;
	while (!((v = rd(0)) & bits)) {
		run(20);
		if (++t > 100000) { bad("PCSR0 %06o, waiting for %06o", v, bits); return v; }
	}
	wr(0, (v & bits & 0xFF00));
	return v;
}
static const uint16_t DNI = 0x0800, PCEI = 0x4000;
static void cmd(int c) {
	wr(0, c);
	uint16_t v = await(DNI | PCEI);
	if (v & PCEI) bad("port command %d refused", c);
}

static const unsigned PCB = 0x100, UDB = 0x200, TXR = 0x1000, RXR = 0x1200,
                      TXB = 0x4000, RXB = 0x14000, NT = 16, NR = 16;
static void setmem(unsigned a, uint16_t v) { mem16[a >> 1] = v; }
static uint16_t getmem(unsigned a) { return mem16[a >> 1]; }
static uint8_t get8(unsigned a) { return mem16[a >> 1] >> (8 * (a & 1)); }
static void set8(unsigned a, uint8_t v) {
	uint16_t &m = mem16[a >> 1];
	m = a & 1 ? (m & 0xFF) | (v << 8) : (m & 0xFF00) | v;
}
static void func(int f, uint16_t b, uint16_t c, uint16_t d) {
	setmem(PCB, f); setmem(PCB + 2, b); setmem(PCB + 4, c); setmem(PCB + 6, d);
	cmd(2);
}

static uint8_t phys[6];
static uint8_t mcast[3][6] = { { 0xAB, 0, 0, 4, 0, 0 }, { 9, 0, 0x2B, 0, 0, 0x0F },
                               { 1, 0x80, 0xC2, 0, 0, 0 } };
static unsigned txn = 0, txd = 0, rxn = 0;       // the ring's next entries
static unsigned rxsize[NR];
static bool hold = false;                        // the VAX keeps what it receives:
static unsigned held = 0;                        // so many entries

static void rxent(unsigned i) {
	unsigned a = RXR + 8 * i, b = RXB + 0x800 * i;
	setmem(a, rxsize[i]); setmem(a + 2, b); setmem(a + 6, 0);
	setmem(a + 4, 0x8000 | (b >> 16));
}
static void rings(bool whole = false) {
	setmem(UDB, TXR); setmem(UDB + 2, 4 << 8); setmem(UDB + 4, NT);
	setmem(UDB + 6, RXR); setmem(UDB + 8, 4 << 8); setmem(UDB + 10, NR);
	func(9, UDB, 0, 0);
	for (unsigned i = 0; i < NT; i++) setmem(TXR + 8 * i + 4, 0);
	for (unsigned i = 0; i < NR; i++) {
		rxsize[i] = 2 * (rnd(3) || whole ? 760 : 32 + rnd(100));
		rxent(i);
	}
	txn = txd = rxn = 0;
}
static uint16_t mode = 0;
static uint64_t changed = 0;                     // when the mode or the address did
static void setmode(uint16_t m) { mode = m; func(13, m, 0, 0); changed = clk; }

// ------------------------------------------------------------- frames
static Frame random_frame(const uint8_t *dst, const uint8_t *src, unsigned n) {
	Frame f(n);
	for (auto &b : f) b = rnd();
	memcpy(&f[0], dst, 6);
	memcpy(&f[6], src, 6);
	if (f[12] == 0x90 || f[12] == 0x60) f[12] = 0x08;
	return f;
}
static void station(uint8_t *a) {
	for (int i = 0; i < 6; i++) a[i] = rnd();
	a[0] = 0x52; a[1] = 0x54;
}
static unsigned length() {
	switch (rnd(4)) {
	case 0: return 60;
	case 1: return 1514 - rnd(4);
	case 2: return 60 + rnd(20);
	default: return 60 + rnd(1455);
	}
}
static std::string hex(const Frame &f) {
	std::string s; char t[4];
	for (size_t i = 0; i < f.size() && i < 48; i++) { sprintf(t, "%02X ", f[i]); s += t; }
	return s;
}
static void same(const char *what, const Frame &want, const Frame &got) {
	if (want == got) return;
	size_t i = 0;
	while (i < want.size() && i < got.size() && want[i] == got[i]) i++;
	bad("%s: %zu bytes, %zu expected, first difference at %zu\n  want %s\n  got  %s",
	    what, got.size(), want.size(), i, hex(want).c_str(), hex(got).c_str());
}

struct Rx { Frame f; bool err; };                     // with its CRC; CRC set
static std::deque<Frame> x_sent, x_maint;             // what must come out
static std::deque<Rx> x_recv, x_self;                 // from outside; from itself
static unsigned n_sent = 0, n_recv = 0, n_maint = 0, n_sysid = 0, n_drop = 0, n_loop = 0, n_wait = 0, n_lost = 0;

static void add_crc(Frame &f, uint32_t wrong = 0) {
	uint32_t c = crc32(f) ^ wrong;
	for (int k = 0; k < 4; k++) f.push_back(c >> (8 * k));
}
static void expect(Frame f) {
	add_crc(f);
	x_recv.push_back({ f, false });
}

// the VAX sends a frame, from one to three entries
static void vax_sends(bool self = false) {
	uint8_t d[6];
	bool loop = mode & 4, dtcr = mode & 8, mine = false;
	station(d);
	if (!rnd(4)) { memset(d, 0xFF, 6); mine = true; }
	else if ((loop || !(mode & 1)) && (self || rnd(4))) {   // to itself
		memcpy(d, rnd(2) ? phys : mcast[rnd(3)], 6);
		mine = true;
	}
	uint8_t junk[6] = { 1, 2, 3, 4, 5, 6 };
	Frame f = random_frame(d, dtcr ? phys : junk, length());
	bool wrong = dtcr && !rnd(3);
	if (dtcr) add_crc(f, wrong ? 1u << rnd(32) : 0);
	unsigned parts = 1 + rnd(3), at = 0, first = txn;
	for (unsigned p = 0; p < parts; p++) {
		unsigned i = txn, b = TXB + 0x800 * i;
		unsigned n = p + 1 == parts ? f.size() - at
		             : 1 + rnd((f.size() - at) / (parts - p));
		b += rnd(8);                                 // any address
		for (unsigned k = 0; k < n; k++) set8(b + k, f[at + k]);
		at += n;
		setmem(TXR + 8 * i, n); setmem(TXR + 8 * i + 2, b); setmem(TXR + 8 * i + 6, 0);
		uint16_t w = (b >> 16) | (p + 1 == parts ? 0x100 : 0) | (p ? 0x8000 : 0x200);
		setmem(TXR + 8 * i + 4, w);
		txn = (txn + 1) % NT;
	}
	setmem(TXR + 8 * first + 4, getmem(TXR + 8 * first + 4) | 0x8000);
	memcpy(&f[6], phys, 6);
	Frame w = f;                                     // as the wire has it
	if (dtcr) w.resize(w.size() - 4); else add_crc(f);
	if (!loop && !wrong) x_sent.push_back(w);
	if (wrong && !loop) n_drop++;
	if (mine && (loop || !(mode & 1))) {
		x_self.push_back({ f, wrong || !loop });
		n_loop++;
	}
	wr(0, 8);                                        // polling demand
	await(DNI | PCEI);
}

// a frame arrives; run: the DEUNA is running
static void arrives(bool run, bool sure = false) {
	uint8_t from[6], to[6];
	station(from);
	static const uint8_t all[6] = { 255, 255, 255, 255, 255, 255 };
	bool maint = !(mode & 0x020C);                   // (LOOP: not on the wire)
	Frame f;
	switch (sure ? 0 : rnd(12)) {
	case 0: case 1: case 2: case 3:                  // for the DEUNA
		f = random_frame(phys, from, length());
		if (run) expect(f);
		break;
	case 4:                                          // for everybody
		f = random_frame(all, from, length());
		if (run) expect(f);
		break;
	case 5:                                          // a multicast address of its list
		f = random_frame(mcast[rnd(3)], from, length());
		if (run) expect(f);
		break;
	case 6:                                          // not for it
		station(to);
		if (rnd(2)) to[0] |= 1;
		if (rnd(2)) { memcpy(to, phys, 6); to[rnd(6)] ^= 2; }
		f = random_frame(to, from, length());
		break;
	case 7:                                          // a slot with nothing
		break;
	case 8: case 9: {                                // a loop message
		f = random_frame(rnd(3) ? phys : all, from, length());
		unsigned skip = 8 * rnd((f.size() - 16) / 8);
		f[12] = 0x90; f[13] = 0; f[14] = skip; f[15] = skip >> 8;
		unsigned fn = rnd(4) ? 2 : rnd(2) ? 1 : rnd(65536);
		if (skip + 17 < f.size()) {
			f[skip + 16] = fn; f[skip + 17] = fn >> 8;
			if (skip + 24 <= f.size()) {
				station(&f[skip + 18]);
				if (!rnd(8)) f[skip + 18] |= 1;   // not a physical address
			}
		}
		if (maint && fn == 2 && skip + 24 <= f.size() && !(f[skip + 18] & 1)) {
			Frame r = f;
			memcpy(&r[0], &f[skip + 18], 6);
			memcpy(&r[6], phys, 6);
			r[14] = skip + 8; r[15] = (skip + 8) >> 8;
			x_maint.push_back(r);
		} else if (run)
			expect(f);
		break;
	}
	case 10: {                                       // a request ID, or a boot message
		f = random_frame(rnd(6) ? phys : all, from, 60);
		f[12] = 0x60; f[13] = 2; f[14] = 4; f[15] = 0;
		f[16] = rnd(4) ? 5 : 6; f[17] = 0;
		if (maint && f[16] == 5 && !memcmp(&f[0], phys, 6)) {
			static const uint8_t id[32] = { 0x60, 2, 28, 0, 7, 0, 0, 0, 1, 0, 3, 3, 0, 0,
			    2, 0, 2, 5, 0, 7, 0, 6, 0, 0, 0, 0, 0, 0, 0x64, 0, 1, 1 };
			Frame r(60, 0);
			memcpy(&r[0], from, 6);
			memcpy(&r[6], phys, 6);
			memcpy(&r[12], id, 32);
			memcpy(&r[34], phys, 6);                 // (its ROM's: the same here)
			r[18] = f[18]; r[19] = f[19];            // the receipt number
			x_maint.push_back(r);
		} else if (run)
			expect(f);
		break;
	}
	default:                                         // a type like those
		f = random_frame(phys, from, length());
		f[12] = rnd(2) ? 0x90 : 0x60; f[13] = 1;
		if (run) expect(f);
	}
	hps.post.push_back(f);
}

// what has come out at each end so far
static void look(bool run) {
	while (!hps.sent.empty()) {
		Frame f = hps.sent.front();
		hps.sent.pop_front();
		static const uint8_t rcs[6] = { 0xAB, 0, 0, 2, 0, 0 };
		if (f.size() >= 60 && !memcmp(&f[0], rcs, 6)) {   // the system ID
			n_sysid++;                               // (sent before a change, perhaps)
			if (f.size() != 60 || f[12] != 0x60 || f[13] != 2 || f[16] != 7 ||
			    f[18] || f[19] || (clk > changed + 50000 &&
			                       (memcmp(&f[6], phys, 6) || mode & 0x0208)))
				bad("a system ID: %s", hex(f).c_str());
		} else if (!x_maint.empty() && f == x_maint.front()) {
			x_maint.pop_front();
			n_maint++;
		} else if (!x_sent.empty() && f == x_sent.front()) {
			x_sent.pop_front();
			n_sent++;
		} else if (!x_sent.empty() || !x_maint.empty()) {
			same("sent", x_sent.empty() ? x_maint.front() : x_sent.front(), f);
			if (x_sent.empty()) x_maint.pop_front(); else x_sent.pop_front();
		} else
			bad("sent, not expected: %s", hex(f).c_str());
	}
	while (run) {                                    // the receive ring
		unsigned i = rxn, n = 0, at = 0;
		Frame f;
		bool whole = false, err = false;
		for (; n < NR - held; n++, i = (i + 1) % NR) {
			uint16_t w = getmem(RXR + 8 * i + 4);
			if (w & 0x8000) break;
			if (!!(w & 0x200) != (n == 0)) bad("entry %u: STP %04X", i, w);
			unsigned b = RXB + 0x800 * i, len = getmem(RXR + 8 * i + 6);
			unsigned k = w & 0x100 ? (len & 0xFFF) - at : rxsize[i];
			for (unsigned j = 0; j < k && j < 0x800; j++) f.push_back(get8(b + j));
			at += k;
			err = (w & 0x4900) == 0x4900;            // ERRS, CRC, with ENP
			if ((w & 0x4800 && !err) || w & 0x3400 || (w & 0x100 && len & 0xF000))
				bad("entry %u: %04X %04X", i, w, len);
			if (w & 0x100) { whole = true; n++; i = (i + 1) % NR; break; }
		}
		if (!whole) break;
		// (which of the two comes first is the DEUNA's business)
		std::deque<Rx> &x = !x_self.empty() && (x_recv.empty() || x_self.front().f == f) ?
		                    x_self : x_recv;
		if (x.empty())
			bad("received, not expected: %s", hex(f).c_str());
		else {
			same("received", x.front().f, f);
			if (err != x.front().err) bad("received %s a CRC error", err ? "with" : "without");
			x.pop_front();
			n_recv++;
		}
		while (n--) {                                // the buffers back
			if (hold) held++; else rxent(rxn);
			rxn = (rxn + 1) % NR;
		}
		if (hold) continue;
		wr(0, 8);
		await(DNI | PCEI);
	}
	while (run && txd != txn && !(getmem(TXR + 8 * txd + 4) & 0x8000)) {
		uint16_t w = getmem(TXR + 8 * txd + 4), s = getmem(TXR + 8 * txd + 6);
		if (w & 0x4000 || s & 0xFC00) bad("transmit entry %u: %04X %04X", txd, w, s);
		txd = (txd + 1) % NT;
	}
}
static bool done() {
	return x_sent.empty() && x_maint.empty() && x_recv.empty() && x_self.empty() &&
	       hps.empty() && hps.taken();
}
static bool space(unsigned room) {                   // for one more that comes in
	unsigned bytes = 0;
	for (auto &x : x_recv) bytes += x.f.size() + 1600;
	for (auto &x : x_self) bytes += x.f.size() + 1600;
	return bytes < room / 2 && x_recv.size() + x_self.size() < 4;
}

static unsigned txfree() { return (txd + NT - txn - 1) % NT; }

static void round(bool run) {
	unsigned a = rnd(6), b = run ? rnd(5) : 0;
	unsigned room = 0;                               // buffers for what may arrive
	for (unsigned i = 0; i < NR; i++) room += rxsize[i];
	for (int t = 0; (a || b) && t < 3000; t++) {
		if (b && (!a || rnd(2))) {
			if (txfree() >= 3 && ((mode & 5) == 1 || space(room))) {
				vax_sends(); b--;                    // (it may come back)
			}
		} else if (a) {
			if (space(room)) { arrives(run && !(mode & 4)); a--; }
		}
		if (rnd(3)) ::run(rnd(3000));
		look(run);
	}
	for (int t = 0; !done() && t < 3000; t++) { ::run(200); look(run); }
	if (!done()) {
		bad("%zu frames not sent, %zu answers missing, %zu not received, %zu not back, HPS %d %d",
		    x_sent.size(), x_maint.size(), x_recv.size(), x_self.size(), hps.empty(), hps.taken());
		x_sent.clear(); x_maint.clear(); x_recv.clear(); x_self.clear();
	}
	::run(2000);
	look(run);
	if (rd(0) & 0x0400) { bad("RCBI"); wr(0, 0x0400); }
}

static void start_deuna() {
	wr(4, PCB); wr(6, 0);
	cmd(1);                                          // GET PCBB
	func(2, 0, 0, 0);                                // the default physical address
	uint8_t want[6];
	for (int i = 0; i < 6; i++) { phys[i] = get8(PCB + 2 + i); want[i] = hps.mac >> (40 - 8 * i); }
	if (memcmp(phys, want, 6))
		bad("the default address is %02X-%02X-%02X-%02X-%02X-%02X", phys[0], phys[1],
		    phys[2], phys[3], phys[4], phys[5]);
	for (int k = 0; k < 3; k++)
		for (int i = 0; i < 6; i++) set8(UDB + 6 * k + i, mcast[k][i]);
	func(7, UDB, 3 << 8, 0);                         // the multicast list
	rings();
	setmode(0x1001);                                 // TPAD, HDPX
	cmd(4);                                          // START
}

int main(int argc, char **argv) {
	Verilated::commandArgs(argc, argv);
	seed = argc > 1 && argv[1][0] != '+' ? strtoul(argv[1], 0, 0) : 1;
	if (!seed) seed = 1;
	int rounds = argc > 2 ? atoi(argv[2]) : 200;
	top = new Vnet_top;
	hps.init();
	top->pwr = 1; top->en = 1; top->net = rnd(4);
	run(10);
	top->pwr = 0;
	await(DNI);                                      // the self-test
	run(5000);
	wr(0, 040);                                      // RSET: takes the HPS's address
	await(DNI);
	start_deuna();
	if ((hps.word(8) & 3) != top->net) bad("OPT %llX", (unsigned long long)hps.word(8));
	for (int r = 0; r < rounds; r++) {
		if (r % 20 == 19) switch (rnd(10)) {
		case 0:                                      // the modes that say no maintenance
			setmode(0x1001 | (rnd(2) ? 0x0200 : 0));
			break;
		case 8: case 9: {                            // no receive buffers for a while
			bool loop = rnd(2);
			cmd(15);
			rings(true);
			setmode(loop ? 0x1005 : 0x1001);
			cmd(4);
			func(11, UDB, 0, 32);                    // the counters cleared
			hold = true;
			unsigned k = 1 + rnd(NR + 20), lost = k > NR + 12 ? k - NR - 12 : 0;
			for (unsigned i = 0; i < k; i++) {
				while (loop && txfree() < 3) { run(100); look(true); }
				if (loop) vax_sends(true); else arrives(true, true);
				if (rnd(2)) run(rnd(4000));
				look(true);
			}
			for (int t = 0; (!hps.empty() || txd != txn) && t < 3000; t++) { run(200); look(true); }
			run(20000);
			look(true);
			std::deque<Rx> &x = loop ? x_self : x_recv;
			if (x.size() != (k > NR ? k - NR : 0)) bad("%zu wait, of %u", x.size(), k);
			bool rcbi = rd(0) & 0x0400;
			if (rcbi != (lost > 0)) bad("RCBI %d, %u lost", rcbi, lost);
			if (rcbi) wr(0, 0x0400);
			func(10, UDB, 0, 32);
			if (getmem(UDB + 26) != lost) bad("%u counted as lost, not %u", getmem(UDB + 26), lost);
			n_lost += lost;
			while (lost--) x.pop_back();
			n_wait += x.size();
			hold = false;
			if (rnd(4)) {                            // the buffers at last
				for (; held; held--) rxent((rxn + NR - held) % NR);
				wr(0, 8);
				await(DNI | PCEI);
				for (int t = 0; !done() && t < 3000; t++) { run(200); look(true); }
				if (!done()) bad("%zu did not come", x.size());
			} else                                   // or everything starts again
				held = 0;
			n_drop += x.size();
			x.clear();
			cmd(15);
			rings();
			setmode(0x1001);
			cmd(4);
			run(20000);
			break;
		}
		case 6: case 7: {                            // loopback, the driver's CRC
			static const unsigned m[4] = { 0x1004, 0x100C, 0x1009, 0x1000 };
			setmode(m[rnd(4)] | (rnd(2) ? 0x0008 : 0));
			for (int k = 0; k < 8; k++) round(true);
			setmode(0x1001);
			run(20000);
			break;
		}
		case 1: {                                    // the VAX changes its address
			phys[0] = 0xAA; phys[1] = 0; phys[2] = 4; phys[3] = 0; phys[4] = rnd(); phys[5] = rnd();
			func(5, phys[0] | phys[1] << 8, phys[2] | phys[3] << 8, phys[4] | phys[5] << 8);
			run(20000);
			uint64_t m = 0;
			for (int i = 0; i < 6; i++) m = m << 8 | phys[i];
			if (hps.word(6) != (m | 1ull << 63)) bad("MAC %llX", (unsigned long long)hps.word(6));
			// (the system ID says the ROM's address: a reset puts them in step)
			for (int i = 0; i < 6; i++) phys[i] = hps.mac >> (40 - 8 * i);
			func(5, phys[0] | phys[1] << 8, phys[2] | phys[3] << 8, phys[4] | phys[5] << 8);
			run(20000);
			changed = clk;
			break;
		}
		case 2: {                                    // ready, not running
			cmd(15);
			for (int k = 0; k < 6; k++) round(false);
			rings();
			cmd(4);
			break;
		}
		case 3: {                                    // the program stops taking frames
			hps.stuck = true;
			for (int k = 0; k < 12; k++) {
				while (txfree() < 3) { run(100); look(true); }
				vax_sends();
			}
			run(400000);
			look(true);
			if (txd != txn) bad("the DEUNA waits for a program that is not there");
			n_drop += x_sent.size();
			hps.stuck = false;                       // and goes on: what the ring had
			while (!hps.taken()) run(100);
			while (!hps.sent.empty()) {
				Frame f = hps.sent.front(); hps.sent.pop_front();
				while (!x_sent.empty() && x_sent.front() != f && f[0] != 0xAB) { x_sent.pop_front(); }
				if (!x_sent.empty() && x_sent.front() == f) { x_sent.pop_front(); n_drop--; }
			}
			x_sent.clear();
			run(20000);
			break;
		}
		case 4: {                                    // no program at all, then another
			hps.alive = false;
			hps.setword(7, 0);                       // it says so when it ends
			run(20000);
			for (int k = 0; k < 10; k++) {
				while (txfree() < 3) { run(100); look(true); }
				vax_sends();
			}
			run(100000);
			look(true);
			if (txd != txn || !hps.sent.empty()) bad("frames for nobody");
			n_drop += x_sent.size();
			x_sent.clear();
			hps.alive = true;
			run(20000);
			break;
		}
		default: {                                   // the DEUNA off and on (OSD)
			unsigned g = hps.gens;
			while (!hps.taken() || !hps.empty()) run(100);
			top->en = 0; run(5000);
			if (hps.word(0)) bad("the mailbox is up with no DEUNA");
			hps.mac = 0xC00008002B000000ull | (rnd() & 0xFFFFFF);
			top->en = 1; run(20000);
			if (hps.gens != g + 1) bad("%u generations", hps.gens - g);
			wr(0, 040);
			await(DNI);
			start_deuna();
			break;
		}
		}
		round(true);
	}
	printf("%d rounds, %llu clocks: %u frames sent, %u received, %u maintenance answers, "
	       "%u system IDs, %u to itself, %u waited, %u lost, %u for nobody; %d errors\n", rounds,
	       (unsigned long long)clk, n_sent, n_recv, n_maint, n_sysid, n_loop, n_wait, n_lost,
	       n_drop, errors);
	return errors != 0;
}
