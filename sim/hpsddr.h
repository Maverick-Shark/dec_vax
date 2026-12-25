// hpsddr.h - the HPS's side of the DEUNA's network and of the DZ11's
// terminals in the full-system simulation (tb.cpp): the DDR3 the FPGA
// reaches through MiSTer's DDRAM_* port, of which there are the 128 KB at
// 1FF00000 where the two mailboxes are (rtl/mister/vax_ethmb.v, and
// vax_dzmb.v at 1FF10000), and in place of the program on MiSTer's Linux
// (tools/net/decvax_net.c) a few lines that move the frames between the
// first mailbox and the host of ethpeer.h. Nobody is at the terminals.
//
//   DDRSHM=file  the memory is that file (128 KB, made if it is not there)
//                and nobody here looks at the mailboxes: the real programs do,
//                started with -m file (decvax_net, decvax_tty)
//   NETLATE=n    the program starts at clock n (0: from the beginning);
//                NETLATE=never: there is no program
//
// The port answers as the HPS's SDRAM controller does: it makes a reference
// wait for some clocks (busy), and a read's data come later still. A
// checkpoint (tb.cpp) has all of this in it; one gone on from with DDRSHM
// leaves its mailbox in the file.

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#include <vector>
#include "ethpeer.h"

class HpsDdr {
public:
	uint64_t ntx = 0, nrx = 0, nbad = 0;
	EthPeer peer;

	void init() {
		if (const char *f = getenv("DDRSHM")) {
			int fd = open(f, O_RDWR | O_CREAT, 0666);
			if (fd < 0 || ftruncate(fd, SIZE) < 0) { perror(f); exit(1); }
			mem = (volatile uint64_t *)mmap(0, SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
			if (mem == MAP_FAILED) { perror(f); exit(1); }
			outside = true;
		} else {
			mem = new uint64_t[SIZE / 8];
			for (unsigned i = 0; i < SIZE / 8; i++)   // what was there before
				mem[i] = 0x9E3779B97F4A7C15ull * (i + 1);
		}
		if (const char *s = getenv("NETLATE"))
			start = strcmp(s, "never") ? strtoull(s, 0, 0) : ~0ull;
		peer.init();
	}

	// after each clock: the outputs of that clock, the inputs for the next
	template <class T> void step(T *tb, uint64_t cycle) {
		rnd = rnd * 1103515245 + 12345;
		tb->ddr_dout_ready = 0;
		if (rwait && !--rwait) {
			tb->ddr_dout = rdata;
			tb->ddr_dout_ready = 1;
		}
		bool ref = tb->ddr_rd || tb->ddr_we;
		tb->ddr_busy = 1;                       // (only looked at with one)
		if (!ref)
			busy = (rnd >> 16) % 12;
		else if (busy || rwait)
			busy -= busy != 0;
		else {                                  // taken at the next clock
			uint32_t a = tb->ddr_addr;
			tb->ddr_busy = 0;
			busy = (rnd >> 20) % 12;
			bool in = (a >> 14) == (BASE >> 17);
			if (!in) {
				if (nbad++ < 10)
					printf("\n[%llu] hpsddr: a reference to %08X\n",
					       (unsigned long long)cycle, a << 3);
			} else if (tb->ddr_we && tb->ddr_be == 0xFF)
				mem[a & 0x3FFF] = tb->ddr_din;
			else if (tb->ddr_we)            // some bytes, and no others
				for (int k = 0; k < 8; k++)
					if (tb->ddr_be >> k & 1)
						((volatile uint8_t *)&mem[a & 0x3FFF])[k] = tb->ddr_din >> (8 * k);
			if (tb->ddr_rd) {
				rdata = in ? mem[a & 0x3FFF] : 0;
				rwait = 4 + (rnd >> 24) % 24;
			}
		}
		if (!outside && cycle >= start && cycle % every == 0)
			program(cycle);
	}

	// into a checkpoint (VerilatedSave), and out of one (VerilatedRestore)
	template <class S> void save(S &s) {
		uint32_t n = peer.q.size();
		s << ntx << nrx << rdata << gen << rwait << busy << rnd << n;
		for (auto &f : peer.q) {
			n = f.size();
			s << n;
			s.write(f.data(), n);
		}
		s.write((const void *)mem, SIZE);
	}
	template <class S> void restore(S &s) {
		uint32_t n, l;
		s >> ntx >> nrx >> rdata >> gen >> rwait >> busy >> rnd >> n;
		while (n--) {
			s >> l;
			std::vector<uint8_t> f(l);
			s.read(f.data(), l);
			peer.q.push_back(f);
		}
		s.read((void *)mem, SIZE);
	}

	virtual ~HpsDdr() {}

protected:
	static const uint32_t BASE = 0x1FF00000, SIZE = 0x20000;
	enum { MAGIC = 0, GEN, TXW, TXR, RXW, RXR, MAC, PMAC, OPT };
	volatile uint64_t *mem = nullptr;
	bool outside = false;
	unsigned every = 4096;                  // clocks between the program's looks
	uint64_t start = 0, rdata = 0, gen = ~0ull;
	uint32_t rwait = 0, busy = 0;
	uint32_t rnd = 1;

	static uint32_t crc32(const uint8_t *p, size_t n) {
		uint32_t c = ~0u;
		while (n--) {
			c ^= *p++;
			for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320 & -(c & 1));
		}
		return ~c;
	}
	uint8_t rd8(unsigned a) { return mem[a >> 3] >> (8 * (a & 7)); }
	void wr8(unsigned a, uint8_t v) {
		unsigned s = 8 * (a & 7);
		mem[a >> 3] = (mem[a >> 3] & ~(0xFFull << s)) | ((uint64_t)v << s);
	}

	// what the program does, written again from the mailbox's description
	virtual void program(uint64_t cycle) {
		if (mem[MAGIC] != 0x5658455448303031ull) return;     // VXETH001
		if (gen != mem[GEN]) {
			gen = mem[GEN];
			mem[PMAC] = 0xC00008002B123456ull;               // 08-00-2B-12-34-56
			printf("\n[%llu] net: the mailbox is up, generation %llu\n",
			       (unsigned long long)cycle, (unsigned long long)gen);
		}
		while ((uint32_t)mem[TXR] != (uint32_t)mem[TXW]) {
			unsigned s = 0x1000 + 0x800 * (mem[TXR] & 7), n = mem[s >> 3] & 0x7FF;
			std::vector<uint8_t> f(n);
			for (unsigned i = 0; i < n; i++) f[i] = rd8(s + 8 + i);
			mem[TXR] = (uint32_t)(mem[TXR] + 1);
			ntx++;
			peer.answer(f, cycle);
		}
		while (!peer.q.empty() && (uint32_t)(mem[RXW] - mem[RXR]) < 16) {
			std::vector<uint8_t> f = peer.q.front();
			peer.q.pop_front();
			if (f.size() < 60) f.resize(60, 0);
			uint32_t c = crc32(f.data(), f.size());
			for (int k = 0; k < 4; k++) f.push_back(c >> (8 * k));
			unsigned s = 0x5000 + 0x800 * (mem[RXW] & 15);
			for (unsigned i = 0; i < f.size(); i++) wr8(s + 8 + i, f[i]);
			mem[s >> 3] = f.size();
			mem[RXW] = (uint32_t)(mem[RXW] + 1);
			nrx++;
		}
	}
};
