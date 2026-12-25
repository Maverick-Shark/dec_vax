// dz_tb.cpp - random characters through the DZ11's lines 1-7 and their
// mailbox (dz_top.v: vax_dz11.v, vax_dzmb.v, vax_ddrarb.v). The bench is the
// VAX's side - a driver that polls the DZ11's registers over the Unibus -
// and the HPS's side of the DDR3 (hpsddr.h), and knows what must come out at
// each end:
//
//   - what the driver sends on a line, at any speed and format, is in the
//     line's transmit ring, in order, with the bits its length has;
//   - what the HPS types on a line, breaks among it, is in the silo, in order,
//     no sooner than the line's speed lets it; what comes while the line's
//     receiver is off is not. A driver that does not read the silo loses
//     characters, and the one after them says so (OVRN);
//   - nothing after an XOFF until an XON, or until the carrier has gone;
//   - the carriers and the rings in the MSR, DTR and the rest in the mailbox;
//   - with no program at the other end 255 characters wait and the others are
//     gone; MAGIC comes back when it is cleared; the mailbox up again after a
//     reset, with nothing in it;
//   - the DEUNA's mailbox, which uses the same DDR3 at random, reads what it
//     has written.
//
//   make -C sim dz && sim/obj_dz/Vdz_top [seed] [rounds]
//
// SPDX-License-Identifier: BSD-2-Clause
#include <cstdarg>
#include <deque>
#include "Vdz_top.h"
#include "Vdz_top___024root.h"
#include "verilated.h"
#include "hpsddr.h"

static Vdz_top *top;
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
	printf(" (the mailbox at %d)\n", top->rootp->dz_top__DOT__mb__DOT__st);
	va_end(ap);
	if (++errors > 20) { printf("too many errors\n"); exit(1); }
}

// ---------------------------------------------------------------- the HPS
class Hps : public HpsDdr {
public:
	bool alive = true;                       // the program runs
	unsigned lazy = 0;                       // of 16 looks, how many it sleeps
	uint8_t co = 0, ri = 0;
	std::deque<uint16_t> post[8];            // to be typed (<8>: a break)
	std::vector<uint8_t> seen[8];            // what the lines have sent
	std::vector<uint64_t> when[8];           // when what was typed went in
	uint64_t gens = 0, spoilt = 0;

	Hps() { every = 64; }
	uint64_t word(unsigned i) { return mem[0x2000 + i]; }
	bool typed(int k) { return post[k].empty() && ctr(4, k) == ctr(5, k); }
	bool taken(int k) { return ctr(2, k) == ctr(3, k); }
	uint8_t ctr(int w, int k) { return rd8(0x10000 + 8 * w + k); }
	void spoil() { mem[0x2000] = 0; spoilt = clk; }
private:
	uint64_t g = ~0ull;
	void setctr(int w, int k, uint8_t v) { wr8(0x10000 + 8 * w + k, v); }
	void program(uint64_t) override {
		if (spoilt && clk > spoilt + 4000) {
			if (mem[0x2000] != 0x5658545459303031ull) bad("MAGIC does not come back");
			spoilt = 0;
		}
		if (!alive || mem[0x2000] != 0x5658545459303031ull) return;     // VXTTY001
		if (g != mem[0x2001]) { g = mem[0x2001]; gens++; }
		if (::rnd(16) < lazy) return;
		wr8(0x10038, co); wr8(0x10039, ri);
		int k = ::rnd(8);
		for (int n = 0; n < 8; n++, k = (k + 1) & 7) {
			if (!k) {
				if (ctr(2, 0) != ctr(3, 0)) bad("line 0's counter: %d, %d", ctr(2, 0), ctr(3, 0));
				continue;
			}
			for (int m = ::rnd(6); m && ctr(2, k) != ctr(3, k); m--) {
				unsigned a = 0x11000 + 0x200 * k + 2 * ctr(3, k);
				if (rd8(a + 1)) bad("line %d: %02X%02X in the ring", k, rd8(a + 1), rd8(a));
				seen[k].push_back(rd8(a));
				setctr(3, k, ctr(3, k) + 1);
			}
			for (int m = ::rnd(6); m && !post[k].empty() &&
			     (uint8_t)(ctr(4, k) - ctr(5, k)) < 255; m--) {
				unsigned a = 0x12000 + 0x200 * k + 2 * ctr(4, k);
				wr8(a, post[k].front()); wr8(a + 1, post[k].front() >> 8);
				post[k].pop_front();
				when[k].push_back(clk);
				setctr(4, k, ctr(4, k) + 1);
			}
		}
	}
};
static Hps hps;

// --------------------------------- the DEUNA's mailbox: the DDR3's port 0
static uint64_t shadow[0x2000];
static bool known[0x2000];
static void other_step(bool busy0, bool ready0) {
	static int idle = 0;
	static bool reading = false;
	static unsigned w = 0;
	if (reading) {
		if (ready0) {
			if (known[w] && top->ddr_dout != shadow[w])
				bad("port 0 read %llX, not %llX", (unsigned long long)top->ddr_dout,
				    (unsigned long long)shadow[w]);
			reading = false;
			idle = rnd(4) ? rnd(6) : rnd(400);
		}
		return;
	}
	if (ready0) bad("port 0: data nobody asked for");
	if (top->rd0 || top->we0) {
		if (busy0) return;
		if (top->we0) { shadow[w] = top->d0; known[w] = true; }
		reading = top->rd0;
		top->rd0 = top->we0 = 0;
		if (!reading) idle = rnd(4) ? rnd(6) : rnd(400);
		return;
	}
	if (idle) { idle--; return; }
	w = rnd(0x2000);
	top->a0 = 0x3FE0000 + w;
	top->d0 = ((uint64_t)rnd() << 32) ^ rnd();
	if (rnd(2)) top->rd0 = 1; else top->we0 = 1;
}

// ---------------------------------------------------------- the Unibus
static uint8_t xoff = 0;                         // the lines that have sent one
static unsigned long nheld = 0;
static void tick() {
	auto *r = top->rootp;
	top->clk = 0; top->eval();
	bool busy0 = top->busy0, ready0 = top->ready0;   // as the clock finds them
	uint8_t line = r->dz_top__DOT__lr_line, sent = r->dz_top__DOT__lt_ch,
	        from = r->dz_top__DOT__lt_line, cos = r->dz_top__DOT__co << 1;
	bool ack = r->dz_top__DOT__lr_ack, stb = r->dz_top__DOT__lt_stb;
	if (ack && xoff >> line & 1) bad("line %d received after its XOFF", line);
	xoff &= cos;
	if (stb && sent == 0x13 && cos >> from & 1) { xoff |= 1 << from; nheld++; }
	if (stb && sent == 0x11) xoff &= ~(1 << from);
	top->clk = 1; top->eval();
	clk++;
	other_step(busy0, ready0);
	hps.step(top, clk);
	top->eval();
}
static void run(unsigned n) { while (n--) tick(); }
static void cycle(unsigned reg, int c, uint16_t d) {
	top->ub_a = 0760100 + reg; top->ub_c = c; top->ub_d = d;
	run(2);
	top->ub_msyn = 1;
	int t = 0;
	while (!top->ub_ssyn && ++t < 1000) tick();
	if (t >= 1000) bad("no answer at 760100+%u", reg);
}
static void endcycle() {
	top->ub_msyn = 0;
	while (top->ub_ssyn) tick();
}
static void wr(unsigned reg, uint16_t d) { cycle(reg, 2, d); endcycle(); }
static void wrb(unsigned reg, uint8_t d) {
	cycle(reg, 3, reg & 1 ? d << 8 : d); endcycle();
}
static uint16_t rd(unsigned reg) { cycle(reg, 0, 0); uint16_t d = top->ub_rd; endcycle(); return d; }
enum { CSR = 0, RBUF = 2, LPR = 2, TCR = 4, MSR = 6, TDR = 6 };

// ----------------------------------------------------------- the driver
static std::deque<uint8_t> out[8];
static std::vector<uint8_t> gone[8];             // what must be seen
static std::vector<uint16_t> in[8];              // the silo's words
static std::vector<uint64_t> inwhen[8];
static uint8_t lenab = 0, dtr = 0, lmask[8];
static uint16_t lpr[8];
static unsigned frame[8];                        // clocks a character

static void serve(bool read) {
	uint16_t c = rd(CSR);
	if (c & 0x8000) {
		int k = c >> 8 & 7;
		if (!(lenab >> k & 1)) bad("TRDY for line %d, not enabled", k);
		if (out[k].empty()) { lenab &= ~(1 << k); wrb(TCR, lenab); }
		else {
			wrb(TDR, out[k].front());
			gone[k].push_back(out[k].front() & lmask[k]);
			out[k].pop_front();
		}
	}
	if (read && c & 0x80) {
		uint16_t r = rd(RBUF);
		if (!(r & 0x8000)) bad("RDONE, and RBUF %04X", r);
		in[r >> 8 & 7].push_back(r);
		inwhen[r >> 8 & 7].push_back(clk);
	}
}
static void formats(bool some_off) {
	static const unsigned bit[16] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 832, 560, 416, 272, 208, 112 };
	for (int k = 0; k < 8; k++) {
		int sp = 10 + rnd(6), len = rnd(4), pen = rnd(2), odd = rnd(2), st = rnd(2);
		lpr[k] = (some_off && !rnd(4) ? 0 : 0x1000) | sp << 8 | odd << 7 | pen << 6 | st << 5 | len << 3 | k;
		wr(LPR, lpr[k]);
		lmask[k] = 0x1F << len | ((1 << len) - 1);
		frame[k] = bit[sp] * (7 + len + pen + st);
	}
}

int main(int argc, char **argv) {
	setvbuf(stdout, 0, _IOLBF, 0);
	if (argc > 1) seed = atoi(argv[1]) * 2654435761u | 1;
	int rounds = argc > 2 ? atoi(argv[2]) : 60;
	unsigned long nt = 0, nr = 0, nb = 0, nl = 0, no = 0, nd = 0;
	unsetenv("DDRSHM");
	top = new Vdz_top;
	Verilated::randReset(2);
	Verilated::randSeed(seed);
	hps.init();
	top->rst = 1; top->ub_c = 0; top->ub_msyn = 0; top->ub_init = 0; top->ub_bg = 0;
	top->rd0 = top->we0 = 0; top->ddr_dout_ready = 0; top->ddr_busy = 1;
	run(20);
	top->rst = 0;
	run(3000);

	for (int r = 0; r < rounds && errors < 20; r++) {
		int kind = r == 0 ? 0 : rnd(8);          // 0-3 plain, 4 receivers off,
		                                         // 5 a slow driver, 6 no program,
		                                         // 7 a reset first
		if (kind == 7) {
			uint64_t g = hps.word(1);
			if (rnd(2)) { top->rst = 1; run(1 + rnd(20)); top->rst = 0; }
			else { top->ub_init = 1; run(1 + rnd(200)); top->ub_init = 0; g--; }
			hps.co = hps.ri = 0;
			run(4000);
			if (hps.word(1) != g + 1) bad("GEN %llX", (unsigned long long)hps.word(1));
			lenab = dtr = 0;
		}
		hps.lazy = rnd(2) ? 0 : rnd(15);
		wr(CSR, 0x0020);                         // MSE
		formats(kind == 4);
		for (int k = 0; k < 8; k++) {
			out[k].clear(); gone[k].clear(); in[k].clear(); inwhen[k].clear();
			hps.seen[k].clear(); hps.when[k].clear();
		}
		// the modem signals, both ways
		dtr = rnd(); wrb(TCR + 1, dtr);
		hps.co = rnd(); hps.ri = rnd();
		run(1200);
		for (int t = 0; t < 40 && (hps.word(7) & 0xFFFF) != (hps.co | hps.ri << 8); t++) run(500);
		run(1200);
		uint16_t m = rd(MSR);
		if (m != ((hps.co & 0xFE) << 8 | (dtr & 1) << 8 | (hps.ri & 0xFE)))
			bad("MSR %04X: carriers %02X, rings %02X", m, hps.co, hps.ri);
		uint64_t l = hps.word(6), w = 0;
		uint8_t on = 0;
		for (int k = 0; k < 8; k++) {
			w |= (uint64_t)(lpr[k] >> 8 & 15) << (32 + 4 * k);
			on |= (lpr[k] >> 12 & 1) << k;
		}
		w |= (uint32_t)on << 24 | lenab << 16 | dtr;
		if (l != w) bad("LINE %016llX, not %016llX", (unsigned long long)l, (unsigned long long)w);
		if (!rnd(3)) hps.spoil();

		// characters both ways
		std::vector<uint16_t> typed[8];
		if (kind == 6) hps.alive = false;
		for (int k = 1; k < 8; k++) {
			int n = rnd(4) ? rnd(60) : 256 + rnd(60);
			while (n--) out[k].push_back(rnd(80) ? rnd() : rnd(4) ? 0x13 : 0x11);
			n = kind == 6 ? 0 : rnd(4) ? rnd(60) : 256 + rnd(60);
			while (n--) typed[k].push_back(rnd(40) ? rnd() & 0xFF : 0x100);
			hps.post[k].assign(typed[k].begin(), typed[k].end());
			if (!out[k].empty()) lenab |= 1 << k;
		}
		wrb(TCR, lenab);
		uint64_t t0 = clk;
		for (int quiet = 0; quiet < 60; ) {
			bool read = kind != 5 || rnd(200) == 0 || quiet > 30;
			// (an XOFF among what was sent: some time later an XON)
			if (xoff && rnd(300) == 0)
				for (int k = 1; k < 8; k++)
					if (xoff >> k & 1 && out[k].empty()) {
						out[k].push_back(0x11);
						lenab |= 1 << k;
						wrb(TCR, lenab);
					}
			serve(read);
			run(rnd(60));
			// (an XOFF may hold the last character, out of the ring already)
			bool idle = lenab == 0 && !xoff;
			for (int k = 1; k < 8; k++)
				idle = idle && (kind == 6 || hps.taken(k)) && hps.typed(k);
			quiet = idle ? quiet + 1 : 0;
			if (idle) run(400);
			if (clk > t0 + 30000000) { bad("round %d does not end", r); break; }
		}
		for (int t = 0; t < 200; t++) serve(true);     // (what is in the silo)
		if (kind == 6) {                         // the program again
			hps.alive = true;
			for (int t = 0; t < 2000; t++) {
				run(100);
				bool all = true;
				for (int k = 1; k < 8; k++) all = all && hps.taken(k);
				if (all) break;
			}
		}

		// what is at each end
		for (int k = 1; k < 8; k++) {
			std::vector<uint8_t> x = gone[k];
			if (kind == 6 && x.size() > 255) { nd += x.size() - 255; x.resize(255); }
			if (hps.seen[k] != x) {
				size_t i = 0;
				while (i < x.size() && i < hps.seen[k].size() && x[i] == hps.seen[k][i]) i++;
				bad("round %d (%d), line %d: sent %zu, seen %zu; %zu alike", r, kind, k,
				    x.size(), hps.seen[k].size(), i);
			}
			nt += x.size();
			// received: each word is the next one typed, or with OVRN a later
			// one (several may do: at[] has the places it can be at), and the
			// last one is there
			bool off = !(lpr[k] & 0x1000);
			if (off && !in[k].empty()) bad("line %d received with its receiver off", k);
			if (off) { nl += typed[k].size(); continue; }
			auto word = [&](uint16_t t) {
				uint16_t e = 0x8000 | k << 8;
				if (t & 0x100) return (uint16_t)(e | 0x2000 | ((lpr[k] & 0xC0) == 0xC0 ? 0x1000 : 0));
				return (uint16_t)(e | (t & lmask[k]));
			};
			size_t n = typed[k].size();
			std::vector<char> at(n + 1, 0);
			at[0] = 1;
			for (size_t j = 0; j < in[k].size(); j++) {
				uint16_t v = in[k][j];
				bool lost = v & 0x4000, any = false, before = false;
				std::vector<char> to(n + 1, 0);
				for (size_t m = 0; m < n; m++) {   // it is the one at m
					if ((lost ? before : at[m]) && word(typed[k][m]) == (v & ~0x4000))
						to[m + 1] = any = true;
					before = before || at[m];
				}
				if (!any) {
					bad("round %d (%d), line %d: %04X, the %zuth of %zu", r, kind, k, v, j, n);
					break;
				}
				// not sooner than a frame's time after it was typed
				if (kind != 5 && inwhen[k][j] < hps.when[k][j] + frame[k] - 64)
					bad("line %d: a character in %llu clocks", k,
					    (unsigned long long)(inwhen[k][j] - hps.when[k][j]));
				if (v & 0x2000) nb++;
				if (lost) no++;
				at = to;
			}
			if (!at[n])
				bad("round %d (%d), line %d: %zu typed, %zu received, not to the last", r, kind, k,
				    n, in[k].size());
			if (kind != 5 && in[k].size() != n)
				bad("round %d (%d), line %d: %zu typed, %zu words", r, kind, k, n, in[k].size());
			nr += in[k].size();
		}
	}
	printf("%d rounds, %llu clocks: %lu characters sent, %lu received, %lu breaks, "
	       "%lu overruns, %lu XOFFs, %lu for a receiver that was off, %lu for nobody; %d errors\n", rounds,
	       (unsigned long long)clk, nt, nr, nb, no, nheld, nl, nd, errors);
	return errors != 0;
}
