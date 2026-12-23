/*
 * fakecore.c - what tests/net/run.py puts in the place of the core: the
 * FPGA's side of the DEUNA's mailbox (rtl/mister/vax_ethmb.v) in a file, and
 * a tap (de0) in the place of the VAX, so that the Linux of this network
 * namespace, with its own TCP/IP, is the machine with the DEUNA.
 *
 *   fakecore FILE NET          NET: what the OSD says, 0-3
 *
 * SIGUSR1 switches the DEUNA off and on (the OSD); SIGUSR2 stops it dead, as
 * when another core is loaded. It takes the address the program gives it for
 * the DEUNA's ROM and gives it to de0; what de0 gets as its address later
 * (ip link set de0 address ...) is the DEUNA's from then on, as when DECnet
 * starts.
 *
 * SPDX-License-Identifier: BSD-2-Clause
 */
#include <fcntl.h>
#include <linux/if_ether.h>
#include <linux/if_tun.h>
#include <net/if.h>
#include <net/if_arp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <unistd.h>

enum { W_MAGIC, W_GEN, W_TXW, W_TXR, W_RXW, W_RXR, W_MAC, W_PMAC, W_OPT };
static volatile uint64_t *m;
static volatile sig_atomic_t on = 1, dead = 0;
static void usr1(int s) { (void)s; on = !on; }
static void usr2(int s) { (void)s; dead = 1; }

static uint32_t crc(const uint8_t *p, int n)
{
	uint32_t c = ~0u;

	while (n--) {
		int k;

		c ^= *p++;
		for (k = 0; k < 8; k++)
			c = c >> 1 ^ (0xEDB88320 & -(c & 1));
	}
	return ~c;
}

int main(int argc, char **argv)
{
	struct ifreq r;
	int fd, tap, s, up = 0, had = 0, t = 0;
	uint8_t mac[6] = { 8, 0, 0x2B, 0, 0x4E, 1 };
	static uint8_t f[4096];

	if (argc != 3)
		return 2;
	fd = open(argv[1], O_RDWR | O_CREAT, 0666);
	if (fd < 0 || ftruncate(fd, 0x10000) < 0)
		return 1;
	m = mmap(0, 0x10000, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	tap = open("/dev/net/tun", O_RDWR | O_NONBLOCK);
	memset(&r, 0, sizeof r);
	strcpy(r.ifr_name, "de0");
	r.ifr_flags = IFF_TAP | IFF_NO_PI;
	if (tap < 0 || ioctl(tap, TUNSETIFF, &r) < 0) {
		perror("de0");
		return 1;
	}
	s = socket(AF_INET, SOCK_DGRAM, 0);
	signal(SIGUSR1, usr1);
	signal(SIGUSR2, usr2);
	for (;; usleep(100), t++) {
		uint64_t w = 1ull << 63;
		int i, n;

		if (dead) {
			pause();
			continue;
		}
		if (on != up) {			/* the mailbox up, or down */
			m[W_MAGIC] = 0;
			if (on) {
				m[W_GEN] = (uint32_t)(m[W_GEN] + 1);
				m[W_TXW] = m[W_TXR];
				m[W_RXR] = m[W_RXW];
				m[W_PMAC] = 0;
				had = 0;
			}
			__sync_synchronize();
			if (on)
				m[W_MAGIC] = 0x5658455448303031ull;
			up = on;
		}
		if (!up)
			continue;
		if (t % 7 == 0) {
			if (ioctl(s, SIOCGIFHWADDR, &r) == 0 && had)
				memcpy(mac, r.ifr_hwaddr.sa_data, 6);
			for (i = 0; i < 6; i++)
				w |= (uint64_t)mac[i] << (40 - 8 * i);
			m[W_MAC] = w;
			m[W_OPT] = atoi(argv[2]) & 3;
		}
		if (m[W_PMAC] >> 63 && !had) {	/* the address for the ROM */
			for (i = 0; i < 6; i++)
				mac[i] = m[W_PMAC] >> (40 - 8 * i);
			r.ifr_hwaddr.sa_family = ARPHRD_ETHER;
			memcpy(r.ifr_hwaddr.sa_data, mac, 6);
			if (ioctl(s, SIOCSIFHWADDR, &r) == 0)
				had = 1;
		}
		while ((uint32_t)(m[W_TXW] - m[W_TXR]) < 8 && (n = read(tap, f, sizeof f)) > 0) {
			unsigned k = 0x200 + 0x100 * (m[W_TXW] & 7);

			if (!(m[W_PMAC] >> 62 & 1))
				continue;	/* no network: gone */
			if (n < 60) {
				memset(f + n, 0, 60 - n);
				n = 60;
			}
			memcpy((void *)(m + k + 1), f, (n + 7) & ~7);
			m[k] = n;
			__sync_synchronize();
			m[W_TXW] = (uint32_t)(m[W_TXW] + 1);
		}
		while ((uint32_t)m[W_RXW] != (uint32_t)m[W_RXR]) {
			unsigned k = 0xA00 + 0x100 * (m[W_RXR] & 15);
			uint32_t c;

			n = m[k];
			if (n < 64 || n > 1518) {
				printf("fakecore: a frame of %d bytes\n", n);
				return 1;
			}
			memcpy(f, (void *)(m + k + 1), n);
			memcpy(&c, f + n - 4, 4);
			if (c != crc(f, n - 4)) {
				printf("fakecore: a bad FCS\n");
				return 1;
			}
			if (f[0] & 1 || !memcmp(f, mac, 6))	/* the DEUNA's filter */
				(void)!write(tap, f, n - 4);
			m[W_RXR] = (uint32_t)(m[W_RXR] + 1);
		}
	}
}
