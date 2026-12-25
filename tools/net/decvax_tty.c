/*
 * decvax_tty.c - the terminals of the DZ11, for MiSTer's Linux.
 *
 * What the core's DZ11 (rtl/mister/vax_dz11.v) sends on its lines 1-7 is in a
 * mailbox in the DDR3 that the FPGA and the HPS share (vax_dzmb.v, which
 * describes it), and so is what its lines receive. This program has the
 * terminals at the other end: a telnet session (PuTTY, or any other) is a
 * terminal on one of the lines.
 *
 *   port 8600           the first line that is free and that the VAX listens to;
 *                       when it listens to none, since no system is up, the
 *                       session waits until it does
 *   ports 8601 to 8607  that line: TTA1 to TTA7 in VMS, tty01 to tty07 in
 *                       4.3BSD, tty09 to tty15 in NetBSD
 *
 * The line does what a terminal's does. It has the speed and the format the
 * VAX gives it. Its carrier is there while the session lasts, for a system
 * that looks at it (modem control): that one knows when the session is over,
 * and when it drops the line's DTR it has hung up, and the session ends. XOFF
 * from the VAX stops what is typed (the core sees to it, vax_dzmb.v), and a
 * session that does not take what the VAX writes sends it an XOFF. Telnet's
 * break is a break.
 *
 *   decvax_tty [options]
 *     -p port    another port than 8600, and the seven after it
 *     -a addr    only at that address of the MiSTer (127.0.0.1: for nobody
 *                from outside)
 *     -b         in the background; what it says goes to /tmp/decvax_tty.log
 *     -k         stops the one that is running
 *     -v         says each option of telnet
 *     -m file    the mailbox is in this file, not in the memory: the
 *                simulation (DDRSHM, sim/hpsddr.h)
 *     -r ms      the rest between two sessions on a line with modem control
 *                (5000): the simulation's seconds are longer
 *
 * It waits until the core is there, and again when it is gone: one can start
 * it when the MiSTer starts and forget it.
 *
 * Whoever reaches these ports has what a terminal in the computer room had:
 * the login prompt. Telnet sends passwords as they are; it is for a network
 * at home.
 *
 * Built with  arm-linux-gnueabihf-gcc -O2 -static -s -o decvax_tty decvax_tty.c
 *
 * SPDX-License-Identifier: BSD-2-Clause
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* ------------------------------------------------------------ the mailbox */

#define MB_BASE   0x1FF10000u
#define MB_FILE   0x10000		/* in the simulation's file */
#define MB_SIZE   0x10000u
#define MAGIC_LO  0x59303031u		/* VXTTY001 */
#define MAGIC_HI  0x56585454u

/* the words, by their address; TXW to RXR have a byte for each line */
enum { M_MAGIC = 0x00, M_GEN = 0x08, M_TXW = 0x10, M_TXR = 0x18, M_RXW = 0x20,
       M_RXR = 0x28, M_LINE = 0x30, M_MODEM = 0x38 };
enum { L_DTR = M_LINE, L_BRK, L_ENA, L_RCV };	/* LINE's bytes, a bit for a line */

#define TX_CHAR(k, n) (0x1000u + 0x200u * (k) + 2u * (uint8_t)(n))
#define RX_CHAR(k, n) (0x2000u + 0x200u * (k) + 2u * (uint8_t)(n))
#define BREAK     0x100			/* with a character to receive */

/* not cached: each byte or word is written where it is, by its one writer */
static volatile uint8_t *mb;

static uint8_t get8(unsigned a) { return mb[a]; }
static void put8(unsigned a, uint8_t v) { __sync_synchronize(); mb[a] = v; }
static uint16_t get16(unsigned a) { return *(volatile uint16_t *)(mb + a); }
static void put16(unsigned a, uint16_t v) { *(volatile uint16_t *)(mb + a) = v; }
static uint32_t get32(unsigned a) { return *(volatile uint32_t *)(mb + a); }
static void put32(unsigned a, uint32_t v) { *(volatile uint32_t *)(mb + a) = v; }

static int magic(void)
{
	return get32(M_MAGIC) == MAGIC_LO && get32(M_MAGIC + 4) == MAGIC_HI;
}

/* ------------------------------------------------------------------ talk */

static int verbose;

static void say(const char *fmt, ...)
{
	char t[16];
	time_t now = time(NULL);
	va_list ap;

	strftime(t, sizeof t, "%H:%M:%S", localtime(&now));
	printf("%s ", t);
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
	fflush(stdout);
}

static uint64_t ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000ull + t.tv_nsec / 1000000;
}

/* ---------------------------------------------------------- the terminals */

#define LINES     8			/* line 0 is the MiSTer's UART */
#define TERMS     (2 * LINES)		/* and those that wait for a line */
#define XON       0x11
#define XOFF      0x13

enum { IAC = 255, DONT = 254, DO = 253, WONT = 252, WILL = 251, SB = 250,
       AYT = 246, AO = 245, IP = 244, BRK = 243, EC = 247, EL = 248, SE = 240 };
enum { O_BINARY = 0, O_ECHO = 1, O_SGA = 3 };

static struct term {
	int fd;				/* the session, -1 none */
	char who[48];
	/* telnet */
	enum { T_DATA, T_IAC, T_OPT, T_SB, T_SBIAC } st;
	uint8_t cmd;
	uint8_t us[4], them[4];		/* the options 0-3 each side has on */
	int cr_in, cr_out;		/* the last character was a return */
	/* what goes to it, and what was typed */
	uint8_t out[16384];
	int nout;
	uint8_t in[512];
	int nin;
	int brk;			/* breaks to send */
	/* the line */
	int full;			/* it has sent an XOFF to the VAX */
	uint64_t since;			/* when the session began */
	uint64_t rest;			/* no carrier before that */
	int dtr;			/* the VAX has had DTR on with it */
	uint64_t hung;			/* and has dropped it then */
} term[TERMS];

/*
 * The modem signals. A line on which the VAX raises DTR may be one with modem
 * control, and is treated like one. As a modem does, it answers, with its
 * carrier, while DTR is on; and between two sessions the carrier is off for as
 * long as the slowest system needs to have done with the first one: VMS looks
 * at it every second, waits two more, and then drops DTR for two. On a line
 * that has no DTR nobody looks at the carrier: it comes at once.
 */
static unsigned rest = 5000;
static uint8_t carrier;
static uint8_t modem_lines;		/* DTR has been on since the VAX opened it */

static void modem(void)
{
	if (get8(M_MODEM) != carrier)
		put8(M_MODEM, carrier);
}

static void hang_up(int k, const char *why)
{
	struct term *t = &term[k];

	if (t->fd < 0)
		return;
	close(t->fd);
	t->fd = -1;
	if (k >= LINES) {
		say("%s: waited, %s", t->who, why);
		return;
	}
	t->rest = modem_lines >> k & 1 ? ms() + rest : 0;
	carrier &= ~(1 << k);
	modem();
	say("line %d: %s: %s", k, t->who, why);
}

static void out(struct term *t, uint8_t c)
{
	if (t->nout < (int)sizeof t->out)
		t->out[t->nout++] = c;
}

static void outs(struct term *t, const char *s)
{
	while (*s)
		out(t, *s++);
}

/* a character of the VAX, as telnet wants it */
static void show(struct term *t, uint8_t c)
{
	if (t->cr_out && c != '\n' && !t->us[O_BINARY])
		out(t, 0);			/* a return alone */
	t->cr_out = c == '\r';
	out(t, c);
	if (c == IAC)
		out(t, IAC);
}

static void option(struct term *t, uint8_t cmd, uint8_t opt)
{
	static const char *const name[] = { "WILL", "WONT", "DO", "DONT" };

	out(t, IAC);
	out(t, cmd);
	out(t, opt);
	if (verbose)
		say("line %d: we say %s %d", (int)(t - term), name[cmd - WILL], opt);
}

/* what the session wants, or has: binary, our echo and no go-aheads are
 * fine, nothing else is */
static void asked(struct term *t, uint8_t cmd, uint8_t opt)
{
	int ours = opt == O_BINARY || opt == O_ECHO || opt == O_SGA;
	int its = opt == O_BINARY || opt == O_SGA;

	if (verbose)
		say("line %d: it says %s %d", (int)(t - term), cmd == WILL ? "WILL" :
		    cmd == WONT ? "WONT" : cmd == DO ? "DO" : "DONT", opt);
	switch (cmd) {
	case DO:
		if (!ours)
			option(t, WONT, opt);
		else if (!t->us[opt]) {
			t->us[opt] = 1;
			option(t, WILL, opt);
		}
		break;
	case DONT:
		if (ours && t->us[opt]) {
			t->us[opt] = 0;
			option(t, WONT, opt);
		}
		break;
	case WILL:
		if (!its)
			option(t, DONT, opt);
		else if (!t->them[opt]) {
			t->them[opt] = 1;
			option(t, DO, opt);
		}
		break;
	case WONT:
		if (its && t->them[opt]) {
			t->them[opt] = 0;
			option(t, DONT, opt);
		}
		break;
	}
}

static void typed(struct term *t, uint8_t c)
{
	if (t->nin < (int)sizeof t->in)
		t->in[t->nin++] = c;
}

/* a byte of the session */
static void heard(struct term *t, uint8_t c)
{
	switch (t->st) {
	case T_DATA:
		if (c == IAC)
			t->st = T_IAC;
		else if (t->cr_in && (c == 0 || c == '\n') && !t->them[O_BINARY])
			t->cr_in = 0;		/* the return key's second half */
		else {
			typed(t, c);
			t->cr_in = c == '\r';
		}
		break;
	case T_IAC:
		t->st = T_DATA;
		switch (c) {
		case IAC: typed(t, c); t->cr_in = 0; break;
		case WILL: case WONT: case DO: case DONT:
			t->cmd = c; t->st = T_OPT; break;
		case SB: t->st = T_SB; break;
		case BRK: t->brk++; break;
		case IP: typed(t, 'C' & 0x1F); break;
		case AO: typed(t, 'O' & 0x1F); break;
		case EC: typed(t, 0x7F); break;
		case EL: typed(t, 'U' & 0x1F); break;
		case AYT: outs(t, "\r\n[the line is there]\r\n"); break;
		}
		break;
	case T_OPT:
		asked(t, t->cmd, c);
		t->st = T_DATA;
		break;
	case T_SB:
		if (c == IAC)
			t->st = T_SBIAC;
		break;
	case T_SBIAC:
		t->st = c == SE ? T_DATA : T_SB;
		break;
	}
}

/*
 * Those there is no line for. What it says to them stays there for a while:
 * PuTTY closes its window when the session ends.
 */
static struct { int fd; uint64_t until; } sorry[LINES];

static void refuse(int fd, const char *msg, uint64_t now)
{
	int i;

	(void)!write(fd, msg, strlen(msg));
	for (i = 0; i < LINES; i++)
		if (sorry[i].fd < 0) {
			sorry[i].fd = fd;
			sorry[i].until = now + 10000;
			return;
		}
	close(fd);
}

static void see_off(uint64_t now)
{
	char b[256];
	int i, k, n;

	for (i = 0; i < LINES; i++) {
		if (sorry[i].fd < 0)
			continue;
		/* (what is left unread would cut the session, not end it) */
		for (k = 0; k < 16 && (n = read(sorry[i].fd, b, sizeof b)) > 0; k++)
			;
		if (n == 0 || now >= sorry[i].until) {
			close(sorry[i].fd);
			sorry[i].fd = -1;
		}
	}
}

/* a free line that the VAX listens to: one that is not at rest, or if there
 * is none any other; 0 if there is none at all */
static int free_line(uint64_t now)
{
	uint8_t rcv = get8(L_RCV);
	int k, any = 0;

	for (k = 1; k < LINES; k++) {
		if (term[k].fd >= 0 || !(rcv >> k & 1))
			continue;
		if (now >= term[k].rest)
			return k;
		if (!any)
			any = k;
	}
	return any;
}

/* the session has its line */
static void plug_in(int k, uint64_t now)
{
	struct term *t = &term[k];
	char msg[160];

	t->since = now;
	put8(M_TXR + k, get8(M_TXW + k));	/* what was for nobody */
	snprintf(msg, sizeof msg, "\r\nVAX 8600, line %d of the DZ11: TTA%d in VMS, "
		 "tty%02d in 4.3BSD, tty%02d in NetBSD%s\r\n\r\n", k, k, k, 8 + k,
		 get8(L_RCV) >> k & 1 ? "" : ". The VAX does not listen to it now");
	outs(t, msg);
	say("line %d: %s", k, t->who);
}

/*
 * No line is open: the VAX's system is not up, or has nobody on them. The
 * session waits for it, as a terminal does that was switched on before the
 * computer.
 */
static const char NOBODY[] =
	"\r\nThe VAX 8600 is there, but no system has opened its terminals yet.\r\n"
	"VMS does it when it boots. 4.3BSD and NetBSD need a getty on tty01, tty09\r\n"
	"and so on: README_MiSTer.md, \"More terminals\".\r\n"
	"Waiting for one...\r\n";

static void in_line(uint64_t now)		/* is there one now? */
{
	int i, k;

	for (i = LINES; i < TERMS; i++)
		if (term[i].fd >= 0 && (k = free_line(now)) != 0) {
			uint64_t then = term[k].rest;

			term[k] = term[i];
			term[k].rest = then;
			term[i].fd = -1;
			plug_in(k, now);
		}
}

/* a session begins */
static void answer(int s, int want)
{
	struct sockaddr_in a;
	socklen_t n = sizeof a;
	int fd = accept4(s, (struct sockaddr *)&a, &n, SOCK_CLOEXEC | SOCK_NONBLOCK);
	int one = 1, idle = 60, every = 10, small = 4096, k;
	uint64_t now = ms(), then;
	char msg[40];
	struct term *t;

	if (fd < 0)
		return;
	if (want)
		k = term[want].fd < 0 ? want : 0;
	else
		k = free_line(now);
	if (!k && !want && !(get8(L_RCV) & 0xFE))	/* it waits, if there is room */
		for (k = LINES; k && term[k].fd >= 0; )
			k = k + 1 < TERMS ? k + 1 : 0;
	if (!k) {
		if (want)
			snprintf(msg, sizeof msg, "Line %d is in use.\r\n", want);
		else
			snprintf(msg, sizeof msg, "All the lines are in use.\r\n");
		refuse(fd, msg, now);
		say("%s: %.*s", inet_ntoa(a.sin_addr), (int)strcspn(msg, "\r"), msg);
		return;
	}
	setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
	/* what waits, waits here and in the VAX, not in the kernel */
	setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &small, sizeof small);
	setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &one, sizeof one);
	setsockopt(fd, IPPROTO_TCP, TCP_KEEPIDLE, &idle, sizeof idle);
	setsockopt(fd, IPPROTO_TCP, TCP_KEEPINTVL, &every, sizeof every);
	t = &term[k];
	then = t->rest;
	memset(t, 0, sizeof *t);
	t->rest = then;
	t->fd = fd;
	snprintf(t->who, sizeof t->who, "%s", inet_ntoa(a.sin_addr));
	/* the VAX echoes, a character at a time */
	t->us[O_ECHO] = t->us[O_SGA] = t->them[O_SGA] = 1;
	option(t, WILL, O_ECHO);
	option(t, WILL, O_SGA);
	option(t, DO, O_SGA);
	if (k < LINES)
		plug_in(k, now);
	else {
		outs(t, NOBODY);
		say("%s: waits, no line is open", t->who);
	}
}

/* what has come from the session */
static void hear(int k)
{
	struct term *t = &term[k];
	uint8_t b[256];
	int n = sizeof t->in - t->nin, i;

	if (n > (int)sizeof b)
		n = sizeof b;
	n = read(t->fd, b, n);
	if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
		hang_up(k, n ? strerror(errno) : "gone");
		return;
	}
	for (i = 0; i < n; i++)
		heard(t, b[i]);
	if (k >= LINES)			/* nobody to type it to */
		t->nin = t->brk = 0;
}

static int room(int k) { return (uint8_t)(get8(M_RXW + k) - get8(M_RXR + k)) < 250; }

static void type(int k, uint16_t c)
{
	uint8_t w = get8(M_RXW + k);

	put16(RX_CHAR(k, w), c);
	put8(M_RXW + k, w + 1);
}

/* what there is for the session, as much as it takes; whether it is there */
static int send_out(int k)
{
	struct term *t = &term[k];
	int n;

	if (!t->nout)
		return 1;
	n = write(t->fd, t->out, t->nout);
	if (n > 0) {
		memmove(t->out, t->out + n, t->nout - n);
		t->nout -= n;
	} else if (n < 0 && errno != EAGAIN && errno != EINTR) {
		hang_up(k, strerror(errno));
		return 0;
	}
	return 1;
}

/* the characters, both ways; whether there were any */
static int move(int k, uint64_t now)
{
	struct term *t = &term[k];
	uint8_t r = get8(M_TXR + k), w = get8(M_TXW + k);
	int some = 0, n;

	/* the VAX's */
	while (r != w && t->nout < (int)sizeof t->out - 64) {
		uint8_t c = get16(TX_CHAR(k, r));

		put8(M_TXR + k, ++r);
		if (c != XOFF && c != XON)	/* the terminal's, not the screen's */
			show(t, c);
		some = 1;
	}
	if (!send_out(k))
		return 1;
	/* the session does not keep up: XOFF, as a terminal would */
	if (!t->full && t->nout > (int)sizeof t->out / 2 && room(k)) {
		type(k, XOFF);
		t->full = 1;
	} else if (t->full && t->nout < (int)sizeof t->out / 8 && room(k)) {
		type(k, XON);
		t->full = 0;
	}
	/* what was typed */
	while (t->brk && room(k)) {
		type(k, BREAK);
		t->brk--;
		some = 1;
	}
	for (n = 0; n < t->nin && carrier >> k & 1 && room(k); n++)
		type(k, t->in[n]);
	if (n) {
		memmove(t->in, t->in + n, t->nin - n);
		t->nin -= n;
		some = 1;
	}
	/* the modem signals (but for ever nobody waits for DTR) */
	if (!(carrier >> k & 1) && now >= t->rest && (!(modem_lines >> k & 1) ||
	    get8(L_DTR) >> k & 1 || now - t->since > 3 * rest)) {
		carrier |= 1 << k;
		modem();
	}
	if (get8(L_DTR) >> k & 1)
		t->dtr |= carrier >> k & 1;
	else if (t->dtr && !t->hung)
		t->hung = now;
	if (t->hung && (!t->nout || now - t->hung > rest))	/* its last words */
		hang_up(k, "the VAX has hung up");
	return some;
}

/* ---------------------------------------------------------------- main */

static volatile sig_atomic_t stop;
static void on_signal(int s) { (void)s; stop = 1; }

static int lock_fd = -1;
static const char LOCK[] = "/tmp/decvax_tty.pid";

/* one at a time: 0 when this is the one, or the other's process number */
static int only_one(void)
{
	char s[16] = "";

	lock_fd = open(LOCK, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
	if (lock_fd < 0)
		return 0;
	if (flock(lock_fd, LOCK_EX | LOCK_NB) < 0) {
		(void)!read(lock_fd, s, sizeof s - 1);
		return atoi(s) > 0 ? atoi(s) : -1;
	}
	return 0;
}

static int door[LINES];			/* the listening sockets */

static void close_doors(void)
{
	int k;

	for (k = 0; k < LINES; k++) {
		if (door[k] >= 0)
			close(door[k]);
		door[k] = -1;
	}
}

static int open_doors(int port, struct in_addr at)
{
	int k, one = 1;

	for (k = 0; k < LINES; k++) {
		struct sockaddr_in a = { .sin_family = AF_INET, .sin_addr = at,
					 .sin_port = htons(port + k) };

		door[k] = socket(AF_INET, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
		setsockopt(door[k], SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
		if (door[k] < 0 || bind(door[k], (struct sockaddr *)&a, sizeof a) < 0 ||
		    listen(door[k], 4) < 0) {
			static int told;

			if (!told++)		/* once, not every time */
				say("port %d: %s", port + k, strerror(errno));
			close_doors();
			return -1;
		}
	}
	return 0;
}

static void usage(void)
{
	fprintf(stderr, "decvax_tty [-p port] [-a address] [-b] [-k] [-v] [-m file] [-r ms]\n");
	exit(2);
}

int main(int argc, char **argv)
{
	const char *file = NULL;
	struct in_addr at = { htonl(INADDR_ANY) };
	int port = 8600, back = 0, kill_it = 0, c, i, k, fd, up = 0, open_ = 0, pid;
	uint32_t gen = 0;
	uint64_t looked = 0, seen = 0, tried = 0;
	struct sigaction sa = { .sa_handler = on_signal };

	while ((c = getopt(argc, argv, "p:a:m:r:bkv")) != -1)
		switch (c) {
		case 'p': port = atoi(optarg); break;
		case 'a':
			if (!inet_aton(optarg, &at))
				usage();
			break;
		case 'm': file = optarg; break;
		case 'r': rest = strtoul(optarg, NULL, 0); break;
		case 'b': back = 1; break;
		case 'k': kill_it = 1; break;
		case 'v': verbose = 1; break;
		default: usage();
		}
	if (optind != argc || port < 1 || port > 65535 - LINES)
		usage();
	pid = only_one();
	if (kill_it) {
		if (pid > 0 && kill(pid, SIGTERM) == 0) {
			for (i = 0; i < 30 && kill(pid, 0) == 0; i++)
				usleep(100000);
			printf("decvax_tty: stopped\n");
		} else
			printf("decvax_tty: not running\n");
		return 0;
	}
	if (pid) {
		printf("decvax_tty: already running\n");
		return 0;
	}

	if (file)
		fd = open(file, O_RDWR | O_CLOEXEC);
	else
		fd = open("/dev/mem", O_RDWR | O_SYNC | O_CLOEXEC);
	if (fd < 0) {
		perror(file ? file : "/dev/mem");
		return 1;
	}
	mb = mmap(NULL, MB_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, file ? MB_FILE : MB_BASE);
	if (mb == MAP_FAILED) {
		perror("the mailbox");
		return 1;
	}
	close(fd);

	if (back) {
		fd = open("/tmp/decvax_tty.log", O_WRONLY | O_CREAT | O_TRUNC, 0644);
		if (fd < 0) {
			perror("/tmp/decvax_tty.log");
			return 1;
		}
		if (fork())
			return 0;
		setsid();
		dup2(fd, 1);
		dup2(fd, 2);
		close(fd);
		fd = open("/dev/null", O_RDONLY);
		if (fd >= 0) {
			dup2(fd, 0);
			close(fd);
		}
		(void)!chdir("/");
	}
	if (lock_fd >= 0) {
		char s[16];

		i = sprintf(s, "%d\n", (int)getpid());
		(void)!ftruncate(lock_fd, 0);
		(void)!pwrite(lock_fd, s, i, 0);
	}
	sigaction(SIGTERM, &sa, NULL);
	sigaction(SIGINT, &sa, NULL);
	sigaction(SIGHUP, &sa, NULL);
	signal(SIGPIPE, SIG_IGN);
	for (k = 0; k < LINES; k++)
		door[k] = sorry[k].fd = -1;
	for (k = 0; k < TERMS; k++)
		term[k].fd = -1;
	say("waiting for the VAX");

	while (!stop) {
		uint64_t now = ms();
		struct pollfd p[LINES + TERMS];
		struct timespec t = { 0, 0 };
		int some = 0, sessions = 0;

		/*
		 * Is the core there? It writes MAGIC again some thousand times a
		 * second; it is cleared here once a second to see whether it does.
		 */
		if (now - looked >= (up ? 1000 : 300)) {
			int there = magic();

			if (there && !up) {
				put32(M_MAGIC, 0);
				for (i = 0; i < 20 && !(there = magic()); i++)
					usleep(10000);
			}
			if (there && !up) {
				up = 1;
				gen = ~get32(M_GEN);
				say("the VAX is there");
			} else if (!there && up) {
				up = 0;
				for (k = 1; k < TERMS; k++)
					hang_up(k, "the core is gone");
				close_doors();
				open_ = 0;
				say("the VAX is gone");
			}
			if (up)
				put32(M_MAGIC, 0);
			looked = now;
		}
		if (!up) {
			usleep(100000);
			continue;
		}
		if (get32(M_GEN) != gen) {		/* begun again */
			gen = get32(M_GEN);
			for (k = 1; k < LINES; k++) {
				hang_up(k, "the VAX has begun again");
				term[k].rest = 0;
			}
			modem();
			put8(M_MODEM + 1, 0);		/* (no telephone) */
		}
		if (!open_ && (!tried || now - tried >= 5000)) {
			tried = now;
			if (open_doors(port, at) == 0) {
				open_ = 1;
				say("telnet to port %d: the first free line; %d to %d: that line",
				    port, port + 1, port + LINES - 1);
			}
		}

		modem_lines = (modem_lines | get8(L_DTR)) & get8(L_RCV);
		in_line(now);

		for (k = 0; k < LINES; k++)
			p[k] = (struct pollfd){ .fd = door[k], .events = POLLIN };
		for (k = 0; k < TERMS; k++) {
			p[LINES + k] = (struct pollfd){ .fd = term[k].fd };
			if (term[k].fd < 0)
				continue;
			sessions += k < LINES;
			if (term[k].nin < (int)sizeof term[k].in / 2)
				p[LINES + k].events |= POLLIN;
			if (term[k].nout)
				p[LINES + k].events |= POLLOUT;
		}
		/* the VAX has no way to wake this up: often while it is busy */
		if (now - seen < 300)
			t.tv_nsec = 1000000;
		else
			t.tv_nsec = sessions ? 5000000 : 100000000;
		if (ppoll(p, LINES + TERMS, &t, NULL) > 0) {
			for (k = 1; k < TERMS; k++)
				if (p[LINES + k].revents & (POLLIN | POLLHUP | POLLERR)) {
					hear(k);
					some = 1;
				}
			for (k = 0; k < LINES; k++)	/* (a line may be free now) */
				if (p[k].revents & POLLIN)
					answer(door[k], k);
		}
		for (k = 1; k < LINES; k++)
			if (term[k].fd >= 0)
				some |= move(k, now);
		for (k = LINES; k < TERMS; k++)
			if (term[k].fd >= 0)
				send_out(k);
		see_off(now);
		if (some)
			seen = now;
	}

	for (k = 1; k < TERMS; k++)
		hang_up(k, "the program stops");
	say("the end");
	unlink(LOCK);
	return 0;
}
