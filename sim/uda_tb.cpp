/*
 * uda_tb.cpp - the UDA50 (rtl/mister/vax_uda.v and its firmware) by itself:
 * a Unibus with memory, a host that initializes the port in every way the
 * port's document has and then sends it MSCP commands at random, with errors
 * among them, and four disk images behind the block device interface. A
 * model of the server written here says what each end message, the host's
 * memory and the images must be.
 *
 *   make -C sim uda && sim/obj_uda/Vvax_uda [first seed] [rounds] [-v]
 *
 * -m: the drives' mechanics take their time (mech), and what they take is
 * measured on each type of drive, before the rounds.
 *
 * SPDX-License-Identifier: BSD-2-Clause
 */
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <set>
#include <string>
#include <vector>
#include "Vvax_uda.h"
#include "Vvax_uda___024root.h"
#include "verilated.h"

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;

static Vvax_uda *t;
static u64 now;
static u32 seed;
static int errors, verbose;
static u32 rnd() {
	seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
	return seed;
}
static u32 rnd(u32 n) { return n ? (rnd() >> 3) % n : 0; }
static bool one(u32 n) { return rnd(n) == 0; }

#define FAIL(...) do { printf("%llu: ", (unsigned long long)now); \
	printf(__VA_ARGS__); printf("\n"); \
	if (++errors > 20) { printf("too many errors\n"); exit(1); } } while (0)

/* ------------------------------------------------------------ the images */
struct Type { const char *name; u32 size, med; int model, trk, grp, rct, cop, rbn; };
static const Type types[] = {
	{ "RA80", 237212, 0x25641050, 1, 31, 14, 806, 4, 7652 },
	{ "RA60", 400176, 0x22A4103C, 4, 42, 4, 504, 4, 9528 },
	{ "RA70", 547041, 0x25641046, 18, 33, 11, 198, 7, 16577 },
	{ "RA81", 891072, 0x25641051, 5, 51, 14, 1428, 4, 17472 },
	{ "RA82", 1216665, 0x25641052, 11, 57, 15, 855, 4, 21345 },
	{ "RA90", 2376153, 0x2564105A, 19, 69, 13, 897, 2, 34437 },
	{ "RA92", 2940951, 0x2564105C, 29, 73, 13, 949, 2, 40287 },
};
typedef std::vector<u8> Block;
struct Image {
	u32 blocks = 0;                 /* of the file */
	bool ro = false;
	std::map<u32, Block> data;      /* what was written; the rest is made up */
	int gen = 0;
};
static Image img[4];                    /* the files */

static Block fresh(int u, u32 lbn, int gen) {
	Block b(512);
	u32 x = lbn * 2654435761u + u * 77 + gen * 1234567 + 99;
	for (int i = 0; i < 512; i++) {
		if (!(i & 3)) x = x * 1664525 + 1013904223;
		b[i] = x >> (8 * (i & 3));
	}
	return b;
}
static Block &blk(std::map<u32, Block> &m, int u, u32 lbn, int gen) {
	auto i = m.find(lbn);
	if (i == m.end())
		i = m.emplace(lbn, fresh(u, lbn, gen)).first;
	return i->second;
}

/* ---------------------------------------------------- the host's memory */
static u8 mem[1 << 18];
static bool nxm(u32 a) { return a >= 0x3E000 || (a >= 0x20000 && a < 0x20400); }

/* --------------------------- the bus, the HPS: everything around the UDA */
static int bus;                         /* 0 free, 1 the host, 2 the UDA */
static int npg_t, ss_t = -1, bg_t;
static int intrs, lastvec;
static u64 lastintr;
static bool ipl;                        /* the host takes no interrupts now */
static int dma_bad;                     /* cycles at addresses not expected */
static u32 dma_lo = 0, dma_hi = 0x3FFFF;
static int words;
/* the HPS */
static int hp = 0, hp_u, hp_n, hp_i, hp_t;
static bool hp_wr;
static u32 hp_lba;
static int hp_slow = 400;
static u64 sd_ops;
static u8 hp_buf[16 * 512];
static u64 sd_blocks;

static void hps() {
	t->sd_buff_wr = 0;
	switch (hp) {
	case 0:
		for (int u = 0; u < 4; u++)
			if ((t->sd_rd | t->sd_wr) >> u & 1) {
				hp = 1; hp_u = u; hp_wr = t->sd_wr >> u & 1;
				hp_t = 5 + rnd(hp_slow);
				hp_lba = t->sd_lba; hp_n = (t->sd_blk_cnt + 1) * 512;
				if ((t->sd_rd | t->sd_wr) & ~(1 << u)) FAIL("two images at once");
				if (t->sd_blk_cnt > 15) FAIL("%d blocks", t->sd_blk_cnt + 1);
				sd_ops++;
				sd_blocks += t->sd_blk_cnt + 1;
			}
		break;
	case 1:
		if (--hp_t) break;
		t->sd_ack = 1 << hp_u;
		t->sd_buff_addr = 0;
		hp_i = 0; hp_t = 6; hp = 2;
		if (!hp_wr)
			for (int k = 0; k * 512 < hp_n; k++) {
				Image &m = img[hp_u];
				if (hp_lba + k >= m.blocks)
					FAIL("unit %d: read of block %u, the image has %u", hp_u, hp_lba + k, m.blocks);
				memcpy(hp_buf + k * 512, blk(m.data, hp_u, hp_lba + k, m.gen).data(), 512);
			}
		break;
	case 2:
		if (--hp_t) break;
		hp_t = 3 + rnd(6);
		if (hp_i == hp_n) {
			if (hp_wr)
				for (int k = 0; k * 512 < hp_n; k++) {
					Image &m = img[hp_u];
					if (hp_lba + k >= m.blocks || m.ro)
						FAIL("unit %d: write of block %u, the image has %u", hp_u, hp_lba + k, m.blocks);
					memcpy(blk(m.data, hp_u, hp_lba + k, m.gen).data(), hp_buf + k * 512, 512);
				}
			t->sd_ack = 0;
			hp = 3; hp_t = 4;
			break;
		}
		if (hp_wr) {
			hp_buf[hp_i++] = t->sd_buff_din;
			t->sd_buff_addr = hp_i & 8191;
			hp_t = 6 + rnd(5);
		} else {
			t->sd_buff_addr = hp_i;
			t->sd_buff_dout = hp_buf[hp_i++];
			t->sd_buff_wr = 1;
		}
		break;
	case 3:
		if (!--hp_t) hp = 0;
		break;
	}
}

static void tick() {
	/* the grants */
	if (bus == 0 && t->dv_npr && --npg_t < 0) {
		bus = 2; t->dv_npg = 1; npg_t = rnd(12);
	}
	if (bus == 2 && !t->dv_npr) { bus = 0; t->dv_npg = 0; }
	if (t->ub_intr) {
		intrs++; lastvec = t->ub_vec; lastintr = now;
		t->ub_bg = 0;
	} else if ((t->ub_br & 2) && !ipl && !t->ub_bg) {
		if (--bg_t < 0) { t->ub_bg = 2; bg_t = rnd(60); }
	}
	/* memory, for the UDA's cycles */
	if (t->dv_msyn) {
		if (ss_t < 0) ss_t = 2 + rnd(10);
		else if (ss_t > 0) ss_t--;
		if (ss_t == 0 && !t->dv_ssyn) {
			u32 a = t->dv_a;
			if (bus != 2) FAIL("MSYN without the bus");
			if (!nxm(a)) {
				if (a & 1) FAIL("odd address %o", a);
				if (t->dv_c & 2) {
					if (a < dma_lo || a >= dma_hi) dma_bad++;
					mem[a] = t->dv_d; mem[a + 1] = t->dv_d >> 8;
				} else
					t->dv_rd = mem[a] | mem[a + 1] << 8;
				t->dv_ssyn = 1;
				words++;
			}
		}
	} else {
		ss_t = -1;
		t->dv_ssyn = 0;
	}
	hps();
	t->clk = 1; t->eval(); t->clk = 0; t->eval();
	t->img_mounted = 0;
	now++;
}
static void run(int n) { while (n--) tick(); }

/* the host's cycles to the registers */
static u16 reg(u32 a, bool wr, u16 d = 0) {
	while (bus) tick();
	bus = 1;
	t->ub_a = a; t->ub_c = wr ? 2 : 0; t->ub_d = d;
	run(5);
	t->ub_msyn = 1;
	int n = 0;
	while (!t->ub_ssyn && ++n < 1000) tick();
	if (n >= 1000) FAIL("no slave sync at %o", a);
	u16 q = t->ub_rd;
	tick();
	t->ub_msyn = 0;
	while (t->ub_ssyn) tick();
	bus = 0;
	tick();
	return q;
}
static const u32 IP = 0772150, SA = 0772152;
static u16 rsa() { return reg(SA, false); }
static void wsa(u16 d) { reg(SA, true, d); }

static void mount(int u, u32 blocks, bool ro) {
	while (hp) tick();
	img[u].blocks = blocks; img[u].ro = ro; img[u].data.clear(); img[u].gen++;
	t->img_size = (u64)blocks * 512; t->img_readonly = ro;
	t->img_mounted = 1 << u;
	tick();
	/* the next one can come at once, as when the core starts */
	if (one(3)) run(20000);
}

/* ------------------------------------------------- the host's port driver */
static u32 rbase;                       /* the response ring, then the commands' */
static int nrsp, ncmd, vec, chan0;
static bool ie, pi;
static u32 rbuf[128], cbuf[128];
static int rix, cix, cfree;             /* next response, next command slot */
static int credits;
static int purges, bad_purge, want_chan;
static int xintr;                       /* interrupts seen when last looked */

static u16 w16(u32 a) { return mem[a] | mem[a + 1] << 8; }
static u32 w32(u32 a) { return w16(a) | (u32)w16(a + 2) << 16; }
static void s16(u32 a, u16 v) { mem[a] = v; mem[a + 1] = v >> 8; }
static void s32(u32 a, u32 v) { s16(a, v); s16(a + 2, v >> 16); }

static bool waitsa(u16 mask, u16 val, const char *what, int us = 5000) {
	for (int i = 0; i < us; i++) {
		if ((rsa() & mask) == val) return true;
		run(50);
	}
	FAIL("%s: SA %06o, wanted %06o", what, rsa(), val);
	return false;
}

static u32 cring(int i) { return rbase + 4 * nrsp + 4 * i; }

/* the initialization, as the port's document has it */
static bool init(bool pp, int wrap, int lf = 0) {
	int l2r = rnd(5), l2c = rnd(5);
	nrsp = 1 << l2r; ncmd = 1 << l2c;
	ie = rnd(2); pi = rnd(4) != 0;
	vec = one(5) ? 0 : 0154 + 4 * rnd(20);
	rbase = 0x1000 + 4 * rnd(200) + 8;
	if (one(4)) rbase += 0x10000 - 0x1200;  /* across a 64 KB boundary */
	int spare = 16, n0 = 4 * (nrsp + ncmd);
	for (int i = -8 - spare; i < n0 + spare; i++) mem[rbase + i] = 0xA5;

	intrs = 0;
	reg(IP, true, rnd());
	if (rsa() & 0x7800) FAIL("a step in SA right after IP was written");
	if (!waitsa(0xFFFF, 0x0900, "step 1")) return false;
	if (intrs) FAIL("an interrupt before step 2");
	if (wrap) {
		wsa(0xC000);
		waitsa(0xFFFF, 0xC000, "wrap mode");
		for (int i = 0; i < wrap; i++) {
			u16 v = i < 16 ? 1 << i : rnd();
			wsa(v);
			waitsa(0xFFFF, v, "wrap mode");
		}
		return init(pp, 0, lf);
	}
	u16 s1 = 0x8000 | l2c << 11 | l2r << 8 | (ie ? 0x80 : 0) | vec >> 2;
	wsa(s1);
	if (!waitsa(0xFFFF, 0x1000 | s1 >> 8, "step 2")) return false;
	run(300);
	if (intrs != (ie && vec)) FAIL("step 2: %d interrupts", intrs);
	wsa((rbase & 0xFFFE) | pi);
	if (!waitsa(0xFFFF, 0x2000 | (s1 & 0xFF), "step 3")) return false;
	wsa(rbase >> 16 | (pp ? 0x8000 : 0));
	if (pp) {
		if (!waitsa(0xFFFF, 0, "purge/poll test")) return false;
		wsa(0);
		run(rnd(3000));
		if (rsa()) FAIL("step 4 before IP was read");
		reg(IP, false);
	}
	if (!waitsa(0xFFFF, 0x4000 | 6 << 4 | 5, "step 4", 20000)) return false;
	run(300);
	if (intrs != (ie && vec ? 3 : 0)) FAIL("steps 2 to 4: %d interrupts", intrs);
	if (intrs && lastvec != vec) FAIL("vector %o, not %o", lastvec, vec);
	int from = pi ? -8 : -4;
	for (int i = -8 - spare; i < n0 + spare; i++)
		if (mem[rbase + i] != (i >= from && i < n0 ? 0 : 0xA5)) {
			FAIL("communications area, byte %d: %02x", i, mem[rbase + i]);
			break;
		}
	if (one(3)) { wsa(rnd(64) << 2); run(2000); if (!(rsa() & 0x4000)) FAIL("left step 4 without GO"); }
	wsa(rnd(4) * 5 << 2 | lf << 1 | 1);
	if (one(2)) wsa(1);
	/* the rings, after GO, as 4.3BSD does it */
	u32 b = 0x4000;
	for (int i = 0; i < nrsp; i++, b += 80) {
		rbuf[i] = b;
		s16(b - 4, 60); s16(b - 2, 0);
		s32(rbase + 4 * i, 0xC0000000 | b);
	}
	for (int i = 0; i < ncmd; i++, b += 80) {
		cbuf[i] = b;
		s32(cring(i), 0x40000000 | b);
	}
	rix = cix = 0; cfree = ncmd; credits = 1; intrs = xintr = 0;
	purges = 0;
	return true;
}

/* --------------------------------------------------- the model's server */
struct MUnit {
	bool vol = false, known = false, online = false, ro = false;
	const Type *ty = nullptr;
	u16 flags = 0;
	std::map<u32, Block> data;      /* the host's view of the disk */
	std::set<u32> forced;
	Block rct0;
	u32 size = 0;
	int gen = 0;
};
static MUnit un[4];

static void mountm(int u, u32 blocks, bool ro) {
	mount(u, blocks, ro);
	MUnit &m = un[u];
	m.vol = blocks > 17; m.online = false; m.ro = ro; m.flags = 0; m.size = 0;
	m.data.clear(); m.forced.clear(); m.gen = img[u].gen;
	if (m.vol) {
		m.known = true;
		m.ty = &types[6];
		for (int i = 6; i >= 0; i--)
			if (types[i].size + 16 >= blocks) m.ty = &types[i];
		m.size = blocks < m.ty->size ? blocks : m.ty->size;
		m.rct0 = Block(512, 0);
		m.rct0[0] = (21900 + u) & 255; m.rct0[1] = (21900 + u) >> 8;
	}
}

static Block rdblock(int u, u32 lbn) {
	MUnit &m = un[u];
	if (lbn >= m.size) {
		u32 r = (lbn - m.size) % m.ty->rct;
		if (r == 0) return m.rct0;
		Block b(512, 0);
		if (r >= 2)
			for (int i = 0; i < 128; i++)
				if ((int)(r - 2) * 128 + i >= m.ty->rbn) b[4 * i + 3] = 0x80;
		return b;
	}
	return blk(m.data, u, lbn, m.gen);
}
static void wrblock(int u, u32 lbn, const Block &b) {
	MUnit &m = un[u];
	if (lbn >= m.size) {
		m.rct0 = Block(512, 0);
		memcpy(m.rct0.data(), b.data(), 32);
	} else
		blk(m.data, u, lbn, m.gen) = b;
}

struct Cmd {
	u32 ref; int unit, op; u16 mod; u32 bc, ba, lbn; int chan; u16 uflags;
	u16 ctc;                        /* the envelope's connection and type */
	/* what must come back */
	u16 status; u32 done; bool log; bool xfer; bool any;
	std::vector<u8> expect;         /* the host's buffer afterwards */
	std::vector<u8> msg;            /* the parameters from byte 12 on */
	int npurge;
};
static std::deque<Cmd> out;             /* the commands under way, in order */
static u32 nextref = 0x10000;
static int ncmds, nstat[32];
static u16 cflags;
static int logs_seen;

static void execmodel(Cmd &c) {
	c.xfer = c.op == 16 || c.op == 18 || (c.op >= 32 && c.op <= 34);
	c.status = 0; c.done = 0; c.log = false; c.npurge = 0;
	int st = -1;
	MUnit *m = c.unit < 4 ? &un[c.unit] : nullptr;
	if (!m || !m->known) st = 3;
	else if (!m->vol) st = 0x23;
	if (!c.xfer) {
		switch (c.op) {
		case 8:                         /* AVAILABLE */
			if (st < 0) { m->online = false; m->flags = 0; st = 0; }
			break;
		case 9:                         /* ONLINE */
		case 10: {                      /* SET UNIT CHARACTERISTICS */
			u16 s = st < 0 ? 0 : st;
			if (st < 0) {
				if (c.op == 9 && m->online) s = 0x100;
				else if (c.op == 10 && !m->online) s = 4;
				else {
					m->online = true;
					u16 f = c.uflags & 3;
					if (c.mod & 4) f |= c.uflags & 0x1000; else f |= m->flags & 0x1000;
					m->flags = f;
				}
			}
			st = s;
			if (s != 3) {
				c.msg.assign(32, 0);
				auto p = [&](int o, u32 v) { for (int i = 0; i < 4; i++) c.msg[o - 12 + i] = v >> (8 * i); };
				u16 f = m->flags | (m->ro ? 0x2000 : 0) | (m->ty->model == 4 ? 0x80 : 0);
				p(12, c.unit | (u32)f << 16);
				p(20, 21900 + c.unit); p(24, (u32)(0x200 | m->ty->model) << 16);
				p(28, m->ty->med); p(32, c.unit);
				p(36, m->size); p(40, m->rct0[0] | m->rct0[1] << 8);
			}
			break;
		}
		case 20:                        /* REPLACE */
			if (st < 0) st = m->online ? 0 : 4;
			break;
		case 11: case 17: case 19: st = 0; break;
		default: st = 0x801;
		}
		c.status = st;
		return;
	}
	bool buf = c.op >= 32;
	bool wr = c.op == 18 || c.op == 34;
	c.expect.clear();
	if (c.op == 33) c.expect.assign(mem + c.ba, mem + c.ba + (c.bc & 0xFFFF));
	if (st < 0 && !m->online) st = 4;
	if (st < 0 && buf && (c.ba & 1)) st = 0x29;
	if (st < 0 && (c.bc & 1)) st = 0x49;
	if (st < 0 && c.bc >> 28) st = 0x0C01;
	u32 n = (c.bc + 511) >> 9;
	if (st < 0) {
		if (c.lbn >= m->size) {
			if (c.lbn - m->size >= (u32)m->ty->rct * m->ty->cop) st = 0x1C01;
			else if (c.bc != 512) st = 0x0C01;
			else if (wr && (c.lbn - m->size) % m->ty->rct) st = 0x1C01;
		} else if (n > m->size - c.lbn) st = 0x0C01;
	}
	if (st < 0 && wr && m->ro) st = 0x2006;
	if (st < 0 && wr && (m->flags & 0x1000)) st = 0x1006;
	if (st >= 0) { c.status = st; return; }
	st = 0;
	/* the data */
	u32 good = 0;                   /* bytes of the buffer that exist */
	while (good < c.bc && !nxm((c.ba + good) & 0x3FFFF)) good += 2;
	bool cmp = c.op == 33 ? (c.mod & 0x4000) || (m->flags & 1) :
	           c.op == 34 ? (c.mod & 0x4000) || (m->flags & 2) : false;
	bool pur = pi && c.chan && c.bc;
	if (wr) {
		for (u32 i = 0; i < n; i++) m->forced.erase(c.lbn + i);
		u32 k = n;
		if (buf && good < c.bc) { k = good / 512; st = 0x69; }
		for (u32 i = 0; i < k; i++) {
			Block b(512, 0);
			if (buf)
				for (u32 j = 0; j < 512 && i * 512 + j < c.bc; j++) b[j] = mem[c.ba + i * 512 + j];
			wrblock(c.unit, c.lbn + i, b);
		}
		c.done = st ? k * 512 : c.bc;
		if (!st && (c.mod & 0x1000) && c.bc)
			for (u32 i = 0; i < n; i++) m->forced.insert(c.lbn + i);
		if (pur) c.npurge = 1 + (cmp && !st);
	} else {
		u32 lim = c.bc; bool fe = false;
		for (u32 i = 0; i < n; i++)
			if (m->forced.count(c.lbn + i)) {
				fe = true; lim = (i + 1) * 512 < c.bc ? (i + 1) * 512 : c.bc;
				c.done = i * 512;
				break;
			}
		if (!fe) c.done = c.bc;
		u32 upto = buf && good < lim ? good : lim;
		bool bad = upto < lim;
		bool pastcmp = false;
		for (u32 i = 0; i * 512 < upto; i++) {
			Block b = rdblock(c.unit, c.lbn + i);
			for (u32 j = 0; j < 512 && i * 512 + j < upto; j++) {
				u32 o = i * 512 + j;
				if (c.op == 33) c.expect[o] = b[j];
				if (c.op == 32 && !pastcmp && mem[c.ba + o] != b[j]) {
					pastcmp = true; st = 7; c.done = o; fe = false; bad = false;
				}
			}
			/* (the server compares eight kilobytes at a time: memory that is
			   not there counts before a difference in the same ones) */
			if (pastcmp && good < c.bc && upto < lim && good / 8192 == c.done / 8192) {
				st = 0; bad = true;
			}
			if (pastcmp && !bad) break;
		}
		if (bad) { st = 0x69; c.done = upto; }
		else if (fe) st = 8;
		if (pur) c.npurge = 1 + (cmp && st != 0x69);
	}
	if (st == 0x69 && (cflags & 0x10)) c.log = true;
	c.status = st;
}

/* what the host does when a response is there */
static bool response() {
	u32 d = w32(rbase + 4 * rix);
	if (d >> 31) return false;
	if (!(d >> 30 & 1)) FAIL("a response's descriptor without F");
	u32 b = d & 0x3FFFE;
	if (b != rbuf[rix]) FAIL("a descriptor's address has changed");
	int len = w16(b - 4), ctc = w16(b - 2);
	int op = mem[b + 8];
	u32 ref = w32(b);
	credits += ctc & 15;
	if (credits > 21) FAIL("%d credits", credits);
	if ((ctc >> 4 & 15) == 1) {             /* an error log message */
		logs_seen++;
		if (ctc & 15) FAIL("a datagram with credits");
		if (mem[b + 8] == 1) {
			if (len != 28 || w16(b + 10) != 0x69) FAIL("memory error log: %d bytes, event %x", len, w16(b + 10));
			if (!nxm(w32(b + 24))) FAIL("memory error log: address %x", w32(b + 24));
			bool f = false;
			for (auto &c : out) f |= c.ref == ref;
			if (!f) FAIL("memory error log for a command that there is not");
		}
	} else if (op & 0x80) {
		/* one of the commands under way: the oldest that is not immediate */
		if (out.empty()) FAIL("an end message, %02x, for nothing", op);
		else {
			Cmd c;
			size_t i = 0;
			for (; i < out.size(); i++) if (out[i].ref == ref) break;
			if (i == out.size()) { FAIL("an end message for %x", ref); return true; }
			if (i && !out[i].any && !out[0].any && out[i].op >= 8 && out[0].op >= 8) FAIL("%x ends before %x", ref, out[0].ref);
			c = out[i];
			out.erase(out.begin() + i);
			ncmds++;
			u16 st = w16(b + 10);
			nstat[st & 31]++;
			int wop = (st & 31) == 1 && c.status == 0x801 ? 0x80 : c.op | 0x80;
			if (op != wop) FAIL("end code %02x for %02x", op, c.op);
			if (w16(b + 4) != c.unit && !c.any) FAIL("unit %d, not %d", w16(b + 4), c.unit);
			if (!c.any) {
				if (st != c.status) FAIL("ref %x op %d unit %d mod %x bc %u ba %x lbn %u: status %x, not %x", c.ref, c.op, c.unit, c.mod, c.bc, c.ba, c.lbn, st, c.status);
				if (c.xfer) {
					if (len != 32) FAIL("transfer end message of %d bytes", len);
					if (w32(b + 12) != c.done) FAIL("ref %x op %d mod %x bc %u ba %x lbn %u st %x: %u bytes done, not %u", c.ref, c.op, c.mod, c.bc, c.ba, c.lbn, st, w32(b + 12), c.done);
					if (((mem[b + 9] & 0x20) != 0) != c.log) FAIL("flags %02x", mem[b + 9]);
					if (c.op == 33 && st == c.status)
						for (u32 k = 0; k < c.expect.size(); k++)
							if (mem[c.ba + k] != c.expect[k]) {
								FAIL("ref %x bc %u ba %x lbn %u: byte %u is %02x, not %02x", c.ref, c.bc, c.ba, c.lbn, k, mem[c.ba + k], c.expect[k]);
								break;
							}
				} else if (!c.msg.empty()) {
					if (len != 12 + (int)c.msg.size()) FAIL("op %d: %d bytes", c.op, len);
					for (size_t k = 0; k < c.msg.size(); k++)
						if (mem[b + 12 + k] != c.msg[k]) { FAIL("op %d unit %d: byte %d is %02x, not %02x", c.op, c.unit, (int)k + 12, mem[b + 12 + k], c.msg[k]); break; }
				}
			}
		}
	} else if (op != 0x40)
		FAIL("a message of type %x, %x", ctc, op);
	if (verbose > 1) printf("%llu: response %x op %02x status %x\n", (unsigned long long)now, ref, op, w16(b + 10));
	s16(b - 4, 60);
	s16(rbase + 4 * rix + 2, w16(rbase + 4 * rix + 2) | 0xC000);
	rix = (rix + 1) % nrsp;
	return true;
}

/* the interrupt service: purges, then the responses */
static void service() {
	if (pi && w16(rbase - 6)) {
		int ch = w16(rbase - 6) >> 8;
		purges++;
		bool f = false;
		for (auto &c : out) f |= c.chan == ch;
		if (!f) FAIL("purge of channel %d", ch);
		s16(rbase - 6, 0);
		run(rnd(200));
		wsa(0);
	}
	s16(rbase - 2, 0);
	s16(rbase - 4, 0);
	while (response()) ;
}

static int polled;
static void idle(int n) {
	/* with a vector the host waits for interrupts, but for a look now and
	   then that must find nothing; without one it looks */
	for (int i = 0; i < n; i += 20) {
		run(20);
		if (vec) {
			if (intrs != xintr) {
				xintr = intrs;
				if (lastvec != vec) FAIL("vector %o, not %o", lastvec, vec);
				service();
			}
		} else if (one(5))
			service();
		if (rsa() & 0x8000) { FAIL("SA %06o", rsa()); exit(1); }
	}
}

static u32 sent;
static bool send(Cmd c, bool imm = false) {
	/* a slot of the ring, and a credit */
	for (int i = 0; ; i++) {
		if (!(w16(cring(cix) + 2) & 0x8000) && credits > (imm ? 0 : 1)) break;
		idle(100);
		if (i > 200000) { FAIL("no room for a command"); exit(1); }
	}
	c.ref = nextref += 1 + rnd(5);
	u32 b = cbuf[cix];
	for (int i = -4; i < 60; i++) mem[b + i] = 0;
	int len = one(3) ? 48 : 36;
	s16(b - 4, len); s16(b - 2, c.ctc);
	s32(b, c.ref); s16(b + 4, c.unit); mem[b + 8] = c.op; s16(b + 10, c.mod);
	if (c.op == 9 || c.op == 10) s16(b + 14, c.uflags);
	else if (c.op == 4) { s16(b + 14, c.uflags); s16(b + 16, c.bc); }
	else if (c.op == 1 || c.op == 2) s32(b + 12, c.bc);
	else if (c.ctc) { s32(b + 12, c.bc); s32(b + 16, c.ba | c.chan << 24); s32(b + 28, 1); s32(b + 32, c.lbn); }
	else { s32(b + 12, c.bc); s32(b + 16, c.ba | c.chan << 24); s32(b + 28, c.lbn); }
	if (!c.any) execmodel(c);
	out.push_back(c);
	credits--;
	s16(cring(cix) + 2, w16(cring(cix) + 2) | 0xC000);
	cix = (cix + 1) % ncmd;
	reg(IP, false);
	sent = c.ref;
	return true;
}
static void finish() {
	for (int i = 0; !out.empty(); i++) {
		idle(100);
		if (i > 400000) { FAIL("%d commands without an answer, the first %x op %d", (int)out.size(), out[0].ref, out[0].op); exit(1); }
	}
}

static Cmd any(int op, int unit, u32 bc = 0, u16 mod = 0) {
	Cmd c = {};
	c.op = op; c.unit = unit; c.bc = bc; c.mod = mod; c.any = true;
	return c;
}

/* the last end message of a command sent with any(): its bytes */
static std::vector<u8> last;
static std::vector<u8> ask(Cmd c) {
	finish();
	send(c, c.op < 8);
	u32 r = sent;
	int rx = rix;
	finish();
	/* (its buffer is still as it came, but for the length) */
	for (int i = 0; i < nrsp; i++) {
		u32 b = rbuf[(rx + i) % nrsp];
		if (w32(b) == r && (mem[b + 8] & 0x80)) return std::vector<u8>(mem + b, mem + b + 56);
	}
	FAIL("no end message for op %d", c.op);
	return std::vector<u8>(56, 0);
}
static u32 g32(const std::vector<u8> &v, int o) { return v[o] | v[o + 1] << 8 | v[o + 2] << 16 | (u32)v[o + 3] << 24; }
static u16 g16(const std::vector<u8> &v, int o) { return v[o] | v[o + 1] << 8; }

static void scc(u16 fl, int tmo) {
	Cmd c = any(4, 0, tmo);
	c.uflags = fl;
	auto m = ask(c);
	if (g16(m, 10) || g16(m, 14) != (fl & 0xF0) || g16(m, 16) != 60 || g16(m, 26) != 0x0106)
		FAIL("SCC: status %x flags %x timeout %d id %x", g16(m, 10), g16(m, 14), g16(m, 16), g16(m, 26));
	cflags = fl & 0xF0;
}

static void statuses() {
	/* what there is, the way hosts look for it */
	int u = 0, guard = 0;
	std::vector<int> found;
	while (guard++ < 10) {
		auto m = ask(any(3, u, 0, 1));
		int g = g16(m, 4), st = g16(m, 10) & 31;
		if (g < u || (st == 3 && !(g16(m, 10) & 0x20))) break;
		found.push_back(g);
		MUnit &x = un[g];
		if (st != (x.vol ? x.online ? 0 : 4 : 3)) FAIL("GUS %d: status %x", g, g16(m, 10));
		if (g32(m, 28) != x.ty->med || g16(m, 36) != x.ty->trk || g16(m, 38) != x.ty->grp ||
		    g16(m, 44) != x.ty->rct || g16(m, 46) != (x.ty->cop << 8 | 1))
			FAIL("GUS %d: %x %d %d %d %x", g, g32(m, 28), g16(m, 36), g16(m, 38), g16(m, 44), g16(m, 46));
		u = g + 1;
	}
	std::vector<int> want;
	for (int i = 0; i < 4; i++) if (un[i].known) want.push_back(i);
	if (found != want) FAIL("GET UNIT STATUS finds %d units, not %d", (int)found.size(), (int)want.size());
}

/* the commands at random */
static void traffic(int n) {
	/* buffers: anywhere from the packets to the hole, but where the rings
	   may be, at the 64 KB boundary, and where a command under way has its
	   own */
	for (int i = 0; i < n; i++) {
		Cmd c = {};
		c.unit = one(12) ? rnd(6) : rnd(4);
		MUnit *m = c.unit < 4 ? &un[c.unit] : nullptr;
		u32 size = m && m->ty ? m->size : 1000;
		int k = rnd(100);
		c.op = k < 34 ? 33 : k < 64 ? 34 : k < 74 ? 32 : k < 79 ? 16 : k < 84 ? 18 :
		       k < 90 ? 9 : k < 92 ? 8 : k < 95 ? 10 : k < 97 ? 20 : k < 98 ? 17 : k < 99 ? 19 : 63;
		c.uflags = one(4) ? rnd(4) | (one(3) ? 0x1000 : 0) : 0;
		c.mod = c.op == 9 || c.op == 10 ? (one(3) ? 4 : 0) : 0;
		c.bc = one(12) ? 0 : one(3) ? rnd(3000) * 2 : one(5) ? rnd(18000) * 2 : (1 + rnd(11)) * 512;
		if (one(40)) c.bc |= 1;
		if (one(60)) c.bc |= 0x10000000;
		c.lbn = one(3) ? rnd(40) : one(4) ? size - rnd(12) : one(10) ? size + rnd(6000) : rnd(size);
		if (c.lbn >= size && !one(4)) c.bc = 512;
		if (one(10)) c.lbn = size + (m && m->ty ? m->ty->rct * rnd(4) : 0), c.bc = 512;
		c.chan = one(3) ? 0 : 1 + rnd(15);
		if (c.op == 33 || c.op == 34) { if (one(4)) c.mod |= 0x4000; if (c.op == 34 && one(8)) c.mod |= 0x1000; }
		if (c.op == 18 && one(8)) c.mod |= 0x1000;
		/* its buffer; and blocks with forced errors, whose table is short, are
		   used again only when their command has ended */
		u32 len = c.bc & 0xFFFF;
		bool nx = one(25) && len;
		for (int k = 0; ; k++) {
			if (k == 20) finish();
			if (nx) c.ba = 0x20000 - rnd(std::min(len, 0x8000u) / 2) * 2;
			else {
				u32 lo = one(2) || len > 0xA000 ? 0x10800 : 0x5800, hi = lo == 0x5800 ? 0xFC00 : 0x1FE00;
				c.ba = lo + rnd((hi - lo - len) / 2) * 2;
			}
			bool free = true;
			for (auto &o : out)
				if (o.xfer && o.ba < c.ba + len + 512 && c.ba < o.ba + (o.bc & 0xFFFF) + 512) free = false;
			if (free) break;
		}
		if (one(50)) c.ba |= 1;
		if (m && m->forced.size() > 4) {
			finish();
			while (m->forced.size() > 0) {
				Cmd e = {};
				e.op = 18; e.unit = c.unit; e.lbn = *m->forced.begin(); e.bc = 512;
				if (!m->online || m->ro || (m->flags & 0x1000) || !m->vol) break;
				send(e);
			}
			finish();
		}
		size_t nf = 0;
		for (auto &x : un) nf += x.forced.size();
		if (nf > 12) c.mod &= ~0x1000;
		if ((c.mod & 0x1000) && c.bc > 2048) c.bc = 1024;
		if (c.op == 34 || c.op == 32 || c.op == 33) {
			u32 a = c.ba & ~1u, e = c.bc & 0xFFFF;
			for (u32 j = 0; j < e; j++) if (a + j < sizeof mem && !nxm(a + j)) mem[a + j] = rnd() >> 8;
			/* something to compare that is equal */
			if (c.op == 32 && m && m->vol && c.lbn < size && c.lbn + e / 512 + 1 < size) {
				for (u32 j = 0; j < e; j++) {
					Block b = rdblock(c.unit, c.lbn + j / 512);
					u32 h = j & ~511u;
					for (; j < e && j < h + 512; j++) if (!nxm(a + j)) mem[a + j] = b[j - h];
					j--;
				}
				if (one(2) && e) mem[a + rnd(e)] ^= 1 << rnd(8);
			}
			/* the RCT's first sector has 32 bytes that count */
			if (c.op == 34 && c.lbn >= size)
				for (u32 j = 32; j < e; j++) if (!nxm(a + j)) mem[a + j] = 0;
		}
		send(c);
		if (one(6)) idle(rnd(4000));
		if (one(30)) finish();
	}
	finish();
}

/* immediate commands with others under way */
static void meanwhile() {
	int u = -1;
	for (int i = 0; i < 4; i++) if (un[i].online && un[i].size > 5000) u = i;
	if (u < 0) return;
	finish();
	Cmd c = {};
	c.op = 16; c.unit = u; c.lbn = 100; c.bc = 512 * 200; c.any = true; c.xfer = true;
	send(c);
	u32 r1 = sent;
	c.lbn = 1000;
	send(c);
	u32 r2 = sent;
	u32 prev = ~0u;
	int more = 0;
	for (int i = 0; i < 6; i++) {
		/* the first command's bytes left, never more than before */
		Cmd g = any(2, u, r1);
		send(g, true);
		u32 r = sent;
		int rx = rix;
		bool here = false;
		for (int k = 0; !here && k < 5000; k++) {
			idle(20);
			here = true;
			for (auto &o : out) if (o.ref == r) here = false;
		}
		bool f1 = false;
		for (auto &o : out) if (o.ref == r1) f1 = true;
		for (int k = 0; k < nrsp; k++) {
			u32 b = rbuf[(rx + k) % nrsp];
			if (w32(b) == r) {
				u32 left = w32(b + 16);
				if (left > prev) FAIL("GET COMMAND STATUS went from %u to %u", prev, left);
				if (left && f1) more++;
				prev = left;
			}
		}
	}
	/* take the second one back: 0 bytes, status 2, or it was too late */
	Cmd a = any(1, u, r2);
	send(a, true);
	finish();
	if (verbose) printf("  meanwhile: %d looks before the end\n", more);
	(void)r2;
}

/* the controller's memory, as DEC's EVRLJ tests it: maintenance writes and
   reads of region 1, and what is beyond its end; and what DUP says */
static void maintenance() {
	std::vector<u8> ram(16384);
	finish();
	for (int i = 0; i < 24; i++) {
		bool wr = i == 0 || one(2);
		u32 off = i == 0 ? 0 : rnd(8192) * 2, n = i == 0 ? 16384 : 1 + rnd(one(3) ? 16384 : 1200);
		u32 a = 0x5800 + rnd(64) * 2, m = std::min(n, 16384 - off);
		for (u32 k = 0; k < 17000; k++) mem[a + k] = rnd() >> 8;
		/* (an odd count writes the byte after it too) */
		if (wr) std::copy(mem + a, mem + a + ((m + 1) & ~1), ram.begin() + off);
		std::vector<u8> was(mem + a, mem + a + 17000);
		Cmd c = any(wr ? 031 : 030, 0, n);
		c.ctc = 0xFFF0; c.ba = a; c.lbn = off; c.chan = one(2) ? 1 + rnd(15) : 0;
		auto e = ask(c);
		if (g16(e, 10) || g32(e, 12) != m)
			FAIL("maintenance %s of %u at %u: status %x, %u bytes", wr ? "write" : "read", n, off, g16(e, 10), g32(e, 12));
		if (!wr) std::copy(ram.begin() + off, ram.begin() + off + m, was.begin());
		for (u32 k = 0; k < 17000; k++)
			if (was[k] != mem[a + k]) {
				FAIL("maintenance %s of %u at %u: byte %u of the host's memory is %02x, not %02x", wr ? "write" : "read", n, off, k, mem[a + k], was[k]);
				break;
			}
	}
	Cmd c = any(1, 0);
	c.ctc = 0x0200;
	auto e = ask(c);
	if (g16(e, 10) || memcmp(&e[12], "U52", 3)) FAIL("GET DUST STATUS: %x %.3s", g16(e, 10), (char *)&e[12]);
	c = any(2, 0);
	c.ctc = 0x0200;
	e = ask(c);
	if (g16(e, 10) != 3) FAIL("EXECUTE SUPPLIED PROGRAM: %x", g16(e, 10));
}

/* the time of single blocks here and there, against what each type of drive
   takes: a seek of one cylinder, of a third of the disk, of all of it, and
   half a rotation (ms) */
static void mechanics() {
	static const int ms[7][4] = {
		{ 6, 25, 50, 8 }, { 7, 42, 75, 8 }, { 6, 21, 38, 7 }, { 7, 28, 50, 8 },
		{ 6, 24, 45, 8 }, { 5, 18, 32, 8 }, { 3, 16, 29, 9 } };
	for (int k = 0; k < 7; k++) {
		const Type &ty = types[k];
		mountm(1, ty.size, false);
		if (!init(false, 0)) return;
		scc(0, 0);
		Cmd c = {};
		c.op = 9; c.unit = 1;
		send(c);
		finish();
		int cyb = ty.trk * ty.grp, cyls = ty.size / cyb, at = 0;
		double worst = 0;
		for (int i = 0; i < 12; i++) {
			int to = i == 0 ? 0 : i == 1 ? 1 : i == 2 ? cyls - 1 : i == 3 ? 0 : one(4) ? at : rnd(cyls);
			int d = abs(to - at);
			double third = cyls / 3.0;
			double want = ms[k][3] + (d == 0 ? 0 : d < third ?
			    ms[k][0] + d * (ms[k][1] - ms[k][0]) / third :
			    ms[k][1] + (d - third) * (ms[k][2] - ms[k][1]) / (cyls - third));
			at = to;
			c = Cmd();
			c.op = 33; c.unit = 1; c.lbn = to * cyb + rnd(cyb); c.bc = 512; c.ba = 0x8000;
			u64 t0 = now;
			send(c);
			finish();
			double got = (now - t0) / 50000.0;
			if (got < want - 2 || got > want + 3)
				FAIL("%s: %d cylinders in %.1f ms, not %.1f", ty.name, d, got, want);
			worst = std::max(worst, fabs(got - want));
			if (verbose > 1) printf("%s: %d cylinders in %.1f ms, wanted %.1f\n", ty.name, d, got, want);
		}
		printf("%s: seeks and rotation within %.1f ms\n", ty.name, worst);
	}
}

int main(int argc, char **argv) {
	Verilated::commandArgs(argc, argv);
	u32 first = 1; int rounds = 6, np = 0;
	bool mech = false;
	for (int i = 1; i < argc; i++)
		if (!strcmp(argv[i], "-v")) verbose++;
		else if (!strcmp(argv[i], "-m")) mech = true;
		else if (np++ == 0) first = strtoul(argv[i], 0, 0);
		else rounds = atoi(argv[i]);
	t = new Vvax_uda;
	t->pwr = 1; t->rst = 1; t->en = 1;
	run(20);
	t->pwr = 0;
	run(100);
	t->rst = 0;
	run(3000);
	seed = 4711;
	if (mech) {
		t->mech = 1;
		mechanics();
	}

	for (u32 s = first; s < first + rounds; s++) {
		seed = s * 7919 + 12345;
		for (int i = 0; i < 5; i++) rnd();
		int e0 = errors;
		hp_slow = one(2) ? 400 : 8000;
		/* the drives */
		for (int u = 0; u < 4; u++)
			if (s == first || one(3)) {
				const Type &ty = types[rnd(7)];
				u32 n = one(6) ? 0 : one(3) ? ty.size - rnd(3000) : ty.size + (one(4) ? 1 : 0);
				mountm(u, n, one(5));
			}
		if (one(4)) {                   /* the bus's own initialization */
			t->ub_init = 1; run(2000); t->ub_init = 0;
		}
		for (int k = 0; k < 4; k++) { un[k].online = false; un[k].flags = 0; }
		if (!init(one(2), one(3) ? 20 : 0)) return 1;
		scc(one(3) ? 0xC0 : 0xD0, one(2) ? 0 : 255);
		statuses();
		for (int u = 0; u < 4; u++) if (!one(6)) {
			Cmd c = {};
			c.op = 9; c.unit = u; c.uflags = one(4) ? rnd(4) : 0;
			send(c);
		}
		traffic(120);
		meanwhile();
		if (one(3)) maintenance();
		statuses();
		/* an image that goes while the host is there */
		if (one(2)) {
			int u = rnd(4);
			mountm(u, one(3) ? 0 : types[rnd(7)].size, false);
			idle(5000);
			traffic(30);
		}
		/* everything that was written is on the images */
		for (int u = 0; u < 4; u++)
			for (auto &b : un[u].data)
				if (blk(img[u].data, u, b.first, img[u].gen) != b.second) {
					FAIL("unit %d block %u: the image is not as it should", u, b.first);
					break;
				}
		if (verbose) {
			printf("seed %u: %s; rings %d/%d vec %o ie %d pi %d;", s, errors == e0 ? "ok" : "ERRORS", nrsp, ncmd, vec, ie, pi);
			for (int u = 0; u < 4; u++) printf(" %s%s", un[u].vol ? un[u].ty->name : "-", un[u].ro ? "(ro)" : "");
			printf("; %d purges, %d logs\n", purges, logs_seen);
		}
	}
	printf("%d commands, %llu transfers of %llu blocks, %d words, %llu clocks; status:", ncmds, (unsigned long long)sd_ops, (unsigned long long)sd_blocks, words, (unsigned long long)now);
	for (int i = 0; i < 32; i++) if (nstat[i]) printf(" %x:%d", i, nstat[i]);
	printf("\n%d errors\n", errors);
	return errors != 0;
}
