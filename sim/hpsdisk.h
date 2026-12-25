// hpsdisk.h - the HPS's side of hps_io's block device interface, for the
// Verilator benches (tb.cpp, cpu_tb/tb_cpu.cpp): the RP07 units' disk
// images, the console pack (the console's RL02, block device 2), the TU78s'
// tapes (3 and 4) and the UDA50's disks (5 to 8), served a 512-byte block at
// a time, or the few that the UDA50 asks for together, the way MiSTer's Main
// does.
//
// Images (environment DISK0, DISK1 the RP07s', DISK2 the console pack's,
// TAPE0, TAPE1 the TU78s', DUA0 to DUA3 the UDA50's):
//
//   file.img[:ro]           an image file, written back on writes (unless
//                           :ro, which also tells the core it is read only)
//   pattern[:sectors][:ro]  a generated disk (default: a full RP07; the
//                           console pack: a full RL02, 20480; the UDA50's:
//                           an RA81, 891072): byte
//                           2k of the sector at LBA L is k, byte 2k+1 is
//                           L ^ L>>8 ^ L>>16 (low bytes); writes are kept in
//                           memory
//
// Either with @clock behind it: chosen in the OSD at that clock, not when
// the core starts.
//
// SDLAT (clocks, default 2000) is the HPS's latency before it answers a
// request; SDTRACE=1 prints every block request.

#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

struct HpsPorts {
	uint32_t *lba[9];
	uint16_t *rd, *wr, *ack;
	uint16_t *buff_addr;
	uint8_t  *buff_dout, *buff_wr, *din[9];
	uint16_t *mounted;
	uint8_t  *readonly;
	uint64_t *size;
	uint8_t  *blk_cnt;              // of devices 5 to 8, less one
};

class HpsDisk {
public:
	struct Disk {
		bool mounted = false, ro = false, pattern = false;
		uint64_t size = 0, at = 0;
		FILE *f = nullptr;
		std::map<uint32_t, std::vector<uint8_t>> written;
	};
	static const int NU = 9;
	Disk disk[NU];
	static const char *envname(int u) {
		static const char *n[NU] = { "DISK0", "DISK1", "DISK2", "TAPE0", "TAPE1",
		                             "DUA0", "DUA1", "DUA2", "DUA3" };
		return n[u];
	}

	void init(const HpsPorts &p) {
		P = p;
		if (getenv("SDLAT")) lat = strtoull(getenv("SDLAT"), 0, 0);
		trace = getenv("SDTRACE") != 0;
		*P.ack = 0; *P.buff_wr = 0; *P.mounted = 0;
		for (int u = 0; u < NU; u++)
			if (const char *spec = getenv(envname(u)))
				open(u, spec);
	}

	bool any() const {
		for (int u = 0; u < NU; u++)
			if (disk[u].mounted) return true;
		return false;
	}

	// no block request in flight (for a checkpoint)
	bool quiet() const { return st == 0 && !((*P.rd | *P.wr) & 511) && !*P.ack; }

	// the img_mounted pulse for unit u: call with step = 0, 1, 2 on
	// three consecutive clocks
	void mount_step(int u, int step) {
		if (!disk[u].mounted || disk[u].at) return;
		if (step == 0) {
			*P.size = disk[u].size;
			*P.readonly = disk[u].ro;
			*P.mounted = 1 << u;
		} else
			*P.mounted = 0;
	}

	// another image for unit u, chosen in the OSD at clock now (an empty
	// spec: none, as when the file is taken away)
	void change(int u, const char *spec, uint64_t now) {
		if (disk[u].f) fclose(disk[u].f);
		disk[u] = Disk();
		if (*spec) open(u, spec);
		disk[u].mounted = true;
		disk[u].at = now + 1;
		late = true;
	}

	static uint8_t pat_byte(uint32_t lba, int i) {
		return (i & 1) ? (uint8_t)(lba ^ (lba >> 8) ^ (lba >> 16)) : (uint8_t)(i >> 1);
	}

	// before every clock edge
	void step(uint64_t cycles) {
		if (late) {                             // images chosen meanwhile
			*P.mounted = 0;
			for (int u = 0; u < NU; u++)
				if (disk[u].at && cycles >= disk[u].at) {
					*P.size = disk[u].size;
					*P.readonly = disk[u].ro;
					*P.mounted = 1 << u;
					disk[u].at = 0;
					return;
				}
			late = false;
			for (int u = 0; u < NU; u++)
				late |= disk[u].at != 0;
		}
		switch (st) {
		case 0:                                 // idle: a request?
			for (int u = 0; u < NU; u++)
				if ((*P.rd | *P.wr) & (1 << u)) {
					unit = u;
					blk = *P.lba[u];
					len = u >= 5 && P.blk_cnt ? 512 * (*P.blk_cnt + 1) : 512;
					st = (*P.rd & (1 << u)) ? 1 : 3;
					t = cycles + lat;
					if (trace)
						printf("SD %llu unit %d %s %u (%d)\n", (unsigned long long)cycles,
						       u, st == 1 ? "read" : "write", blk, len / 512);
					break;
				}
			break;
		case 1:                                 // read: after the latency
			if (cycles >= t) {
				for (int k = 0; k < len / 512; k++)
					rdblk(unit, blk + k, buf + 512 * k);
				*P.ack = 1 << unit;
				i = 0;
				st = 2;
			}
			break;
		case 2:                                 // a byte every 2 clocks
			if (*P.buff_wr) {
				*P.buff_wr = 0;
				if (++i == len) { *P.ack = 0; st = 0; }
			} else {
				*P.buff_addr = i;
				*P.buff_dout = buf[i];
				*P.buff_wr = 1;
			}
			break;
		case 3:                                 // write: after the latency
			if (cycles >= t) {
				*P.ack = 1 << unit;
				i = 0;
				*P.buff_addr = 0;
				t = cycles + 4;
				st = 4;
			}
			break;
		case 4:                                 // read the core's buffer
			if (cycles >= t) {
				buf[i] = *P.din[unit];
				if (++i == len) {
					*P.ack = 0;
					for (int k = 0; k < len / 512; k++)
						wrblk(unit, blk + k, buf + 512 * k);
					st = 0;
				} else {
					*P.buff_addr = i;
					t = cycles + 4;
				}
			}
			break;
		}
	}

private:
	HpsPorts P;
	int st = 0, unit = 0, i = 0, len = 512;
	uint64_t t = 0, lat = 2000;
	uint32_t blk = 0;
	uint8_t buf[64 * 512];
	bool trace = false, late = false;

	void open(int u, const char *spec) {
		Disk &d = disk[u];
		std::string s(spec);
		size_t k = s.rfind('@');
		if (k != std::string::npos && s.find_first_not_of("0123456789", k + 1) == std::string::npos) {
			d.at = strtoull(s.c_str() + k + 1, 0, 10);
			late = true;
			s.resize(k);
		}
		if (s.size() > 3 && s.compare(s.size() - 3, 3, ":ro") == 0) {
			d.ro = true;
			s.resize(s.size() - 3);
		}
		if (s.compare(0, 7, "pattern") == 0) {
			d.pattern = true;
			d.size = (u == 2 ? 20480ULL : u >= 5 ? 891072ULL : 1008000ULL) * 512;
			if (s.size() > 8 && s[7] == ':')
				d.size = strtoull(s.c_str() + 8, 0, 0) * 512;
		} else {
			d.f = fopen(s.c_str(), d.ro ? "rb" : "r+b");
			if (!d.f) { perror(s.c_str()); exit(1); }
			fseek(d.f, 0, SEEK_END);
			d.size = ftell(d.f);
		}
		d.mounted = true;
	}

	void rdblk(int u, uint32_t lba, uint8_t *b) {
		Disk &d = disk[u];
		if (d.written.count(lba)) { memcpy(b, d.written[lba].data(), 512); return; }
		if (d.pattern) { for (int k = 0; k < 512; k++) b[k] = pat_byte(lba, k); return; }
		memset(b, 0, 512);
		if (d.f && (uint64_t)lba * 512 < d.size) {
			fseek(d.f, (long)lba * 512, SEEK_SET);
			if (fread(b, 1, 512, d.f) != 512) {}
		}
	}

	void wrblk(int u, uint32_t lba, const uint8_t *b) {
		Disk &d = disk[u];
		if (d.pattern || !d.f || d.ro) {
			d.written[lba] = std::vector<uint8_t>(b, b + 512);
			return;
		}
		fseek(d.f, (long)lba * 512, SEEK_SET);
		fwrite(b, 1, 512, d.f);
		fflush(d.f);
	}
};
