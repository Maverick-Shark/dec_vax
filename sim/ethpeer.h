// ethpeer.h - the network at the other end of the DEUNA's frame port in the
// full-system simulation (tb.cpp): one host, 10.0.2.2 at 52-54-00-12-35-02,
// that answers ARP requests for its address and ICMP echo requests (ping)
// to it. Everything else the VAX sends is dropped.
//
// The frame port (rtl/mister/vax_deuna.v): the DEUNA's buffer through
// fb_ad/fb_wd/fb_we/fb_rd (the read takes a clock); tx_req with a frame at
// byte 0, tx_len bytes, until tx_ack; a frame for the VAX written at byte
// 2048, then rx_req with rx_len until rx_ack.
//
// step() runs after each clock: it reads the outputs of that clock and
// sets the inputs for the next. ETHLOG=1 prints every frame.

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <vector>

class EthPeer {
public:
	uint64_t ntx = 0, nrx = 0;

	template <class T> void step(T *tb, uint64_t cycle) {
		tb->eth_fb_we = 0;
		tb->eth_tx_ack = 0;
		tb->eth_tx_fail = 0;
		bool port = false;       // the buffer's port is taken this clock
		// the VAX's frames: read a byte a clock (fb_rd is the byte at
		// the address given the clock before)
		switch (ts) {
		case T_IDLE:
			if (tb->eth_tx_req && rs != R_WRITE) {
				tlen = tb->eth_tx_len;
				frame.assign(tlen, 0);
				ti = 0;
				tb->eth_fb_ad = 0;
				port = true;
				ts = T_READ;
			}
			break;
		case T_READ:
			frame[ti++] = tb->eth_fb_rd;
			if (ti == tlen) {
				tb->eth_tx_ack = 1;
				ntx++;
				answer(cycle);
				ts = T_WAIT;
			} else {
				tb->eth_fb_ad = ti;
				port = true;
			}
			break;
		case T_WAIT:
			if (!tb->eth_tx_req) ts = T_IDLE;
			break;
		}
		// the frames for the VAX: written a byte a clock while no frame
		// is being read, then rx_req until rx_ack (reading the VAX's
		// frames goes on meanwhile: the DEUNA may be waiting to send)
		switch (rs) {
		case R_IDLE:
			if (!q.empty() && ts != T_READ && !port) {
				rframe = q.front(); q.pop_front();
				ri = 0;
				rs = R_WRITE;
			}
			break;
		case R_WRITE:
			if (ts == T_READ || port) break;
			if (ri < rframe.size()) {
				tb->eth_fb_ad = 2048 + ri;
				tb->eth_fb_wd = rframe[ri];
				tb->eth_fb_we = 1;
				ri++;
			} else {
				tb->eth_rx_len = rframe.size();
				tb->eth_rx_req = 1;
				rs = R_REQ;
			}
			break;
		case R_REQ:
			if (tb->eth_rx_ack) {
				tb->eth_rx_req = 0;
				nrx++;
				rs = R_IDLE;
			}
			break;
		}
	}

	void init() { log = getenv("ETHLOG") != nullptr; }

private:
	enum { T_IDLE, T_READ, T_WAIT } ts = T_IDLE;
	enum { R_IDLE, R_WRITE, R_REQ } rs = R_IDLE;
	unsigned tlen = 0, ti = 0;
	size_t ri = 0;
	std::vector<uint8_t> frame, rframe;
	std::deque<std::vector<uint8_t>> q;
	bool log = false;

	const uint8_t mac[6] = { 0x52, 0x54, 0x00, 0x12, 0x35, 0x02 };
	const uint8_t ip[4] = { 10, 0, 2, 2 };

	static unsigned be16(const uint8_t *p) { return (p[0] << 8) | p[1]; }
	static uint16_t csum(const uint8_t *p, size_t n) {
		uint32_t s = 0;
		for (size_t i = 0; i + 1 < n; i += 2) s += (p[i] << 8) | p[i + 1];
		if (n & 1) s += p[n - 1] << 8;
		while (s >> 16) s = (s & 0xFFFF) + (s >> 16);
		return ~s & 0xFFFF;
	}
	void show(const char *dir, const std::vector<uint8_t> &f, uint64_t cycle) {
		if (!log || f.size() < 14) return;
		printf("\n[%llu] eth %s %zu bytes %02X-%02X-%02X-%02X-%02X-%02X <- "
		       "%02X-%02X-%02X-%02X-%02X-%02X type %04X\n",
		       (unsigned long long)cycle, dir, f.size(), f[0], f[1], f[2], f[3],
		       f[4], f[5], f[6], f[7], f[8], f[9], f[10], f[11], be16(&f[12]));
	}
	void answer(uint64_t cycle) {
		const std::vector<uint8_t> &f = frame;
		show("from the VAX", f, cycle);
		if (f.size() < 42) return;
		unsigned type = be16(&f[12]);
		std::vector<uint8_t> r;
		if (type == 0x0806 && be16(&f[20]) == 1 && !memcmp(&f[38], ip, 4)) {
			// an ARP request for us: the reply
			r.assign(60, 0);
			memcpy(&r[0], &f[6], 6);
			memcpy(&r[6], mac, 6);
			r[12] = 0x08; r[13] = 0x06;
			memcpy(&r[14], &f[14], 6);           // hardware and protocol types, sizes
			r[20] = 0; r[21] = 2;                // a reply
			memcpy(&r[22], mac, 6);
			memcpy(&r[28], ip, 4);
			memcpy(&r[32], &f[22], 10);          // the asker's addresses
		} else if (type == 0x0800 && f[23] == 1 && !memcmp(&f[30], ip, 4)) {
			// IPv4, ICMP, to us
			unsigned ihl = (f[14] & 15) * 4, tot = be16(&f[16]);
			if (14 + tot > f.size() || f[14 + ihl] != 8) return;   // an echo request
			r.assign(f.begin(), f.begin() + 14 + tot);
			memcpy(&r[0], &f[6], 6);
			memcpy(&r[6], mac, 6);
			memcpy(&r[26], &f[30], 4);           // source and destination swapped
			memcpy(&r[30], &f[26], 4);
			r[22] = 64;                          // TTL
			r[24] = r[25] = 0;
			uint16_t c = csum(&r[14], ihl);
			r[24] = c >> 8; r[25] = c;
			uint8_t *icmp = &r[14 + ihl];
			icmp[0] = 0;                         // an echo reply
			icmp[2] = icmp[3] = 0;
			c = csum(icmp, tot - ihl);
			icmp[2] = c >> 8; icmp[3] = c;
			if (r.size() < 60) r.resize(60, 0);
		} else
			return;
		show("to the VAX", r, cycle);
		q.push_back(r);
	}
};
