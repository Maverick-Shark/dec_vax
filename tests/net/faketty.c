/*
 * faketty.c - the core's side of the terminals' mailbox (rtl/mister/
 * vax_dzmb.v), for tests/net/tty.py: a "VAX" with something simple on each
 * line of its DZ11.
 *
 *     faketty FILE        FILE has the DDR3's 128 KB, the mailbox at 10000
 *
 * Lines 1-3 have a program that is there from the beginning; line 4's waits
 * for the carrier, as VMS does on a line with modem control: it looks at it
 * every second, says CONNECT when it comes, and when it goes drops DTR for
 * two seconds; 6 is closed; 7 is there, with its DTR off, as VMS has it on a
 * line without modem control.
 * Each program gives back what it gets, but for:
 *
 *     ^D    "logged out", and hangs up: DTR off for 100 ms, on line 4 for 2 s
 *     ^B    200000 bytes, 'a' to 'z' and a return and line feed in each line
 *     ^E    XOFF, and 400 ms later XON
 *     ^A    the next byte, whatever it is, comes back seven times
 *     a break   "<BREAK>"
 *
 * and stops at an XOFF until there is an XON. SIGUSR1 closes all the lines
 * and opens them again.
 *
 * SPDX-License-Identifier: BSD-2-Clause
 */
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static volatile uint8_t *mb;
static volatile sig_atomic_t toggle;
static void on_usr1(int s) { (void)s; toggle = 1; }

static uint64_t ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000ull + t.tv_nsec / 1000000;
}

struct line {
	uint8_t q[8192];		/* to be sent */
	int n, stopped, seven, big, bye;
	int off;			/* it has sent an XOFF: the core receives nothing */
	uint64_t dtr_back, xon_at;
} line[8];

static void put(int k, uint8_t c)
{
	if (line[k].n < (int)sizeof line[k].q)
		line[k].q[line[k].n++] = c;
}
static void puts_(int k, const char *s) { while (*s) put(k, *s++); }

int main(int argc, char **argv)
{
	static const uint8_t magic[8] = "100YTTXV";
	uint8_t dtr = 0x1E, rcv = 0x9E, co = 0;
	uint64_t looked = 0;
	int fd = argc == 2 ? open(argv[1], O_RDWR | O_CREAT, 0644) : -1, i, j, k;

	if (fd < 0 || ftruncate(fd, 0x20000) < 0) {
		perror("faketty");
		return 2;
	}
	mb = mmap(NULL, 0x20000, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (mb == MAP_FAILED)
		return 2;
	mb += 0x10000;
	signal(SIGUSR1, on_usr1);
	/* up: GEN, the rings empty, nobody there */
	*(volatile uint32_t *)(mb + 8) += 1;
	for (i = 0; i < 8; i++) {
		mb[0x10 + i] = mb[0x18 + i];
		mb[0x28 + i] = mb[0x20 + i];
		mb[0x38 + i] = 0;
	}

	for (;; usleep(1000)) {
		uint64_t now = ms();
		uint8_t c1 = mb[0x38];

		for (i = 0; i < 8; i++)
			mb[i] = magic[i];
		if (toggle) {
			toggle = 0;
			rcv = rcv ? 0 : 0x9E;
			dtr = rcv ? 0x1E : 0;
		}
		mb[0x30] = dtr;
		mb[0x31] = 0;
		mb[0x32] = 0xFE;
		mb[0x33] = rcv;
		for (i = 0; i < 4; i++)
			mb[0x34 + i] = 0xEE;		/* 9600 baud */

		for (k = 1; k < 8; k++) {
			struct line *l = &line[k];

			if (l->dtr_back && now >= l->dtr_back) {
				l->dtr_back = 0;
				dtr |= 1 << k;
			}
			if (l->xon_at && now >= l->xon_at) {
				l->xon_at = 0;
				put(k, 0x11);
			}
			if (k == 4 && now - looked >= 1000) {
				looked = now;
				if (c1 >> 4 & 1 && !(co >> 4 & 1) && dtr >> 4 & 1)
					puts_(4, "CONNECT\r\n");
				if (!(c1 >> 4 & 1) && co >> 4 & 1) {
					dtr &= ~0x10;		/* they have gone */
					l->dtr_back = now + 2000;
				}
				co = c1;
			}
			/* received, two bytes a millisecond */
			if (!(c1 >> k & 1))
				l->off = 0;
			for (i = 0; i < 2 && !l->off && mb[0x28 + k] != mb[0x20 + k]; i++) {
				unsigned a = 0x2000 + 0x200 * k + 2 * mb[0x28 + k];
				uint16_t c = mb[a] | mb[a + 1] << 8;

				mb[0x28 + k]++;
				if (!(rcv >> k & 1))
					continue;
				if (l->seven) {
					l->seven = 0;
					for (j = 0; j < 7; j++)
						put(k, c);
				} else if (c & 0x100)
					puts_(k, "<BREAK>");
				else if (c == 1)
					l->seven = 1;
				else if (c == 2)
					l->big = 200000;
				else if (c == 4) {
					puts_(k, "logged out");
					l->bye = 1;
				} else if (c == 5) {
					put(k, 0x13);
					l->xon_at = now + 400;
				} else if (c == 0x13)
					l->stopped = 1;
				else if (c == 0x11)
					l->stopped = 0;
				else
					put(k, c);
			}
			while (l->big && l->n < 4000) {
				i = (200000 - l->big) % 80;
				put(k, i == 78 ? '\r' : i == 79 ? '\n' : 'a' + i % 26);
				l->big--;
			}
			/* sent, forty a millisecond while there is room */
			for (i = 0; i < 40 && i < l->n && !l->stopped &&
			     (uint8_t)(mb[0x10 + k] - mb[0x18 + k]) < 255; i++) {
				unsigned a = 0x1000 + 0x200 * k + 2 * mb[0x10 + k];

				mb[a] = l->q[i];
				mb[a + 1] = 0;
				if (l->q[i] == 0x13 || l->q[i] == 0x11)
					l->off = l->q[i] == 0x13;
				mb[0x10 + k]++;
			}
			memmove(l->q, l->q + i, l->n - i);
			l->n -= i;
			if (l->bye && !l->n) {
				l->bye = 0;
				dtr &= ~(1 << k);
				l->dtr_back = now + (k == 4 ? 2000 : 100);
			}
		}
	}
}
