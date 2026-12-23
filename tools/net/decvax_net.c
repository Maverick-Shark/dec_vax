/*
 * decvax_net.c - the DEUNA's network cable, for MiSTer's Linux.
 *
 * The core's DEUNA (rtl/mister/vax_deuna.v) leaves the frames it sends in a
 * mailbox in the DDR3 that the FPGA and the HPS share (vax_ethmb.v, which
 * describes it), and takes from there those that arrive. This program moves
 * them between the mailbox and a network of the Linux on the HPS, which the
 * OSD chooses (DEUNA Network):
 *
 *   eth0, eth1   the wire. The VAX is one more station on it, with its own
 *                Ethernet address, for any protocol: TCP/IP, DECnet, LAT. A
 *                station's frames do not come back to it from a switch, so
 *                the MiSTer itself is reached through a second way, a tap
 *                (vax0), if its Linux has them (the kernels since the summer
 *                of 2026).
 *   wlan0        an access point takes no frames with a second address, so
 *                here the MiSTer is a router: the VAX is behind vax0, and the
 *                MiSTer answers for it on the air, and for the rest to it
 *                (proxy ARP). IPv4 only.
 *   tap0         a tap and nothing else, for who wants to set up something
 *                different.
 *
 *   decvax_net [options]
 *     -i name    that network, whatever the OSD says
 *     -a addr    the address in the DEUNA's ROM (08-00-2B-01-02-03); without
 *                it, 08-00-2B and the last three bytes of the network's own
 *     -b         in the background; what it says goes to /tmp/decvax_net.log
 *     -k         stops the one that is running
 *     -v         says each frame
 *     -m file    the mailbox is in this file, not in the memory: the
 *                simulation (DDRSHM, sim/hpsddr.h)
 *
 * It waits until the core is there with its DEUNA on, and again when it is
 * gone: one can start it when the MiSTer starts and forget it. It needs no
 * other program, and changes nothing of the network that it does not put
 * back when it ends.
 *
 * Built with  arm-linux-gnueabihf-gcc -O2 -static -s -o decvax_net decvax_net.c
 *
 * SPDX-License-Identifier: BSD-2-Clause
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/ethtool.h>
#include <linux/filter.h>
#include <linux/if_ether.h>
#include <linux/if_packet.h>
#include <linux/if_tun.h>
#include <linux/sockios.h>
#include <net/if.h>
#include <net/if_arp.h>
#include <net/route.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* ------------------------------------------------------------ the mailbox */

#define MB_BASE   0x1FF00000u
#define MB_SIZE   0x10000u
#define MAGIC     0x5658455448303031ull	/* VXETH001 */

enum { W_MAGIC, W_GEN, W_TXW, W_TXR, W_RXW, W_RXR, W_MAC, W_PMAC, W_OPT };

#define TX_SLOT(n) (0x1000u + 0x800u * ((n) & 7))
#define RX_SLOT(n) (0x5000u + 0x800u * ((n) & 15))
#define RX_SLOTS  16u
#define MAXFRAME  1514			/* without the FCS */

/*
 * The mapping is not cached: words of 32 bits, each at its place. A word of
 * the mailbox has 64; the core writes them whole, and only the low half of a
 * counter, or the high half of MAC and PMAC, says something on its own.
 */
static volatile uint32_t *mb;

static uint32_t get32(unsigned w) { return mb[2 * w]; }
static void put32(unsigned w, uint32_t v) { mb[2 * w] = v; }
static uint64_t get64(unsigned w)
{
	uint32_t h, l;

	do {				/* both halves of the same writing */
		h = mb[2 * w + 1];
		l = mb[2 * w];
	} while (h != mb[2 * w + 1]);
	return (uint64_t)h << 32 | l;
}
static void put64(unsigned w, uint64_t v)
{
	mb[2 * w + 1] = 0;		/* PMAC's <63> last */
	mb[2 * w] = (uint32_t)v;
	__sync_synchronize();
	mb[2 * w + 1] = v >> 32;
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

static const char *addr(const uint8_t *a)
{
	static char s[4][18];
	static int k;

	k = (k + 1) & 3;
	sprintf(s[k], "%02X-%02X-%02X-%02X-%02X-%02X", a[0], a[1], a[2], a[3], a[4], a[5]);
	return s[k];
}

static uint64_t ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000ull + t.tv_nsec / 1000000;
}

/* ------------------------------------------------- the Linux's interfaces */

static int ctl = -1;			/* a socket, for their ioctls */

static void ifname(struct ifreq *r, const char *name)
{
	memset(r, 0, sizeof *r);
	strncpy(r->ifr_name, name, IFNAMSIZ - 1);
}

static int if_up(const char *name)
{
	struct ifreq r;

	ifname(&r, name);
	if (ioctl(ctl, SIOCGIFFLAGS, &r) < 0)
		return -1;
	r.ifr_flags |= IFF_UP | IFF_RUNNING;
	return ioctl(ctl, SIOCSIFFLAGS, &r);
}

static int if_addr(const char *name, uint8_t *a)
{
	struct ifreq r;

	ifname(&r, name);
	if (ioctl(ctl, SIOCGIFHWADDR, &r) < 0)
		return -1;
	memcpy(a, r.ifr_hwaddr.sa_data, 6);
	return 0;
}

/* something is plugged into it */
static int if_linked(const char *name)
{
	struct ifreq r;

	ifname(&r, name);
	return ioctl(ctl, SIOCGIFFLAGS, &r) == 0 && (r.ifr_flags & IFF_RUNNING);
}

/* the MiSTer's wires that do have a cable, but one: for who chose that one */
static const char *others(const char *but)
{
	static char s[64];
	struct if_nameindex *all = if_nameindex(), *i;

	s[0] = 0;
	for (i = all; i && i->if_index; i++)
		if (!strncmp(i->if_name, "eth", 3) && strcmp(i->if_name, but) &&
		    if_linked(i->if_name) && strlen(s) + strlen(i->if_name) + 3 < sizeof s) {
			strcat(s, s[0] ? ", " : "");
			strcat(s, i->if_name);
		}
	if (all)
		if_freenameindex(all);
	return s;
}

/* a setting under /proc/sys, and what it was before */
static struct { char path[96], was[16]; } kept[8];
static int nkept;

static void set(const char *value, const char *fmt, ...)
{
	char path[96], was[16] = "";
	va_list ap;
	int fd, n;

	va_start(ap, fmt);
	vsnprintf(path, sizeof path, fmt, ap);
	va_end(ap);
	if ((fd = open(path, O_RDWR | O_CLOEXEC)) < 0)
		return;
	n = read(fd, was, sizeof was - 1);
	if (n > 0 && was[0] != value[0] && nkept < 8) {
		if (pwrite(fd, value, strlen(value), 0) > 0) {
			strcpy(kept[nkept].path, path);
			strcpy(kept[nkept++].was, was);
		}
	}
	close(fd);
}

static void put_back(void)
{
	while (nkept > 0) {
		int fd = open(kept[--nkept].path, O_WRONLY | O_CLOEXEC);

		if (fd >= 0) {
			(void)!write(fd, kept[nkept].was, strlen(kept[nkept].was));
			close(fd);
		}
	}
}

/*
 * Generic receive offload hands several segments of a TCP stream over as one
 * long frame, which no Ethernet frame is: off while the wire is in use.
 */
static char gro_if[IFNAMSIZ];

static void gro(const char *name, int on)
{
	struct ethtool_value v = { .cmd = ETHTOOL_GGRO };
	struct ifreq r;

	ifname(&r, name);
	r.ifr_data = (void *)&v;
	if (ioctl(ctl, SIOCETHTOOL, &r) < 0 || !!v.data == on)
		return;
	v.cmd = ETHTOOL_SGRO;
	v.data = on;
	if (ioctl(ctl, SIOCETHTOOL, &r) == 0)
		strcpy(gro_if, on ? "" : r.ifr_name);
}

/* ----------------------------------------------------- the two ways out */

static int wire = -1;			/* a packet socket */
static int tap = -1;
static int routed;			/* the tap is the VAX's only way */
static char net[IFNAMSIZ];		/* the network in use, "" when none */
static unsigned net_ix;			/* its number, another if it comes back */
static uint8_t host[6];			/* the MiSTer's address on it, or the tap's */
static uint8_t vax[6];			/* the DEUNA's address now */
static int prom;			/* it listens to everything */
static uint32_t vaxip;			/* the VAX's IPv4 address, once seen */

static int open_tap(const char *name, const uint8_t *mac)
{
	struct ifreq r;
	int fd = open("/dev/net/tun", O_RDWR | O_CLOEXEC | O_NONBLOCK);

	if (fd < 0)
		return -1;
	ifname(&r, name);
	r.ifr_flags = IFF_TAP | IFF_NO_PI;
	if (ioctl(fd, TUNSETIFF, &r) < 0) {
		close(fd);
		return -1;
	}
	if (mac) {
		ifname(&r, name);
		r.ifr_hwaddr.sa_family = ARPHRD_ETHER;
		memcpy(r.ifr_hwaddr.sa_data, mac, 6);
		ioctl(ctl, SIOCSIFHWADDR, &r);
	}
	return fd;
}

/*
 * What the kernel copies out of the wire: what is for the DEUNA's address,
 * and everything to more than one station (the DEUNA knows which multicast
 * addresses it wants); not what this Linux sends.
 */
static void wire_filter(void)
{
	struct sock_filter f[] = {
		BPF_STMT(BPF_LD | BPF_B | BPF_ABS, SKF_AD_OFF + SKF_AD_PKTTYPE),
		BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, PACKET_OUTGOING, 7, prom ? 6 : 0),
		BPF_STMT(BPF_LD | BPF_B | BPF_ABS, 0),
		BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K, 1, 4, 0),
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, 0),
		BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K,
			 (uint32_t)vax[0] << 24 | vax[1] << 16 | vax[2] << 8 | vax[3], 0, 3),
		BPF_STMT(BPF_LD | BPF_H | BPF_ABS, 4),
		BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, vax[4] << 8 | vax[5], 0, 1),
		BPF_STMT(BPF_RET | BPF_K, 0xFFFF),
		BPF_STMT(BPF_RET | BPF_K, 0),
	};
	struct sock_fprog p = { sizeof f / sizeof f[0], f };

	if (wire >= 0 && setsockopt(wire, SOL_SOCKET, SO_ATTACH_FILTER, &p, sizeof p) < 0)
		say("%s: no filter: %s", net, strerror(errno));
}

static int open_wire(const char *name)
{
	struct sockaddr_ll a = { .sll_family = AF_PACKET };
	struct packet_mreq m = { .mr_type = PACKET_MR_PROMISC };
	int fd, n = 1 << 20;

	if (!(a.sll_ifindex = if_nametoindex(name)))
		return -1;
	if ((fd = socket(AF_PACKET, SOCK_RAW | SOCK_CLOEXEC | SOCK_NONBLOCK, 0)) < 0)
		return -1;
	m.mr_ifindex = a.sll_ifindex;
	if_up(name);
	wire = fd;
	wire_filter();
	a.sll_protocol = htons(ETH_P_ALL);
	if (setsockopt(fd, SOL_SOCKET, SO_RCVBUFFORCE, &n, sizeof n) < 0)
		setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &n, sizeof n);
	if (setsockopt(fd, SOL_PACKET, PACKET_ADD_MEMBERSHIP, &m, sizeof m) < 0)
		say("%s: it takes only what is for the MiSTer: %s", name, strerror(errno));
	if (bind(fd, (struct sockaddr *)&a, sizeof a) < 0) {
		close(fd);
		wire = -1;
		return -1;
	}
	gro(name, 0);
	return 0;
}

/* the way from this Linux to the VAX, once its IPv4 address is known */
static void route(uint32_t ip, int add)
{
	struct rtentry r;
	struct sockaddr_in *s;

	memset(&r, 0, sizeof r);
	s = (struct sockaddr_in *)&r.rt_dst;
	s->sin_family = AF_INET;
	s->sin_addr.s_addr = ip;
	s = (struct sockaddr_in *)&r.rt_genmask;
	s->sin_family = AF_INET;
	s->sin_addr.s_addr = 0xFFFFFFFF;
	r.rt_dev = (char *)"vax0";
	r.rt_flags = RTF_UP | RTF_HOST;
	if (ioctl(ctl, add ? SIOCADDRT : SIOCDELRT, &r) < 0 && add && errno != EEXIST)
		say("no route to the VAX: %s", strerror(errno));
}

static void close_net(void)
{
	if (vaxip)
		route(vaxip, 0);
	vaxip = 0;
	if (wire >= 0)
		close(wire);
	if (tap >= 0)
		close(tap);
	wire = tap = -1;
	if (gro_if[0])
		gro(gro_if, 1);
	put_back();
	if (net[0])
		say("%s: closed", net);
	net[0] = 0;
	routed = 0;
}

/* vax0: IPv4 only, and for an address that is on another interface too */
static void tap_ready(void)
{
	set("1", "/proc/sys/net/ipv6/conf/vax0/disable_ipv6");
	set("0", "/proc/sys/net/ipv4/conf/vax0/rp_filter");
	nkept = 0;			/* (gone with vax0) */
	if_up("vax0");
}

static int open_net(const char *name)
{
	static char told[IFNAMSIZ];
	const char *why = NULL, *o = "";

	close_net();
	strcpy(net, name);
	if (!strncmp(name, "tap", 3)) {
		tap = open_tap(name, NULL);
		if (tap < 0 || if_up(name) < 0 || if_addr(name, host) < 0)
			why = "no tap in this Linux";
		routed = 1;
	} else if (if_addr(name, host) < 0) {
		why = "there is no such network";
		o = others(name);
	} else if (!strncmp(name, "wlan", 4)) {
		/* the tap has an address of its own, the VAX's neighbour's */
		uint8_t t[6] = { 0x02, 0x86, 0x00, host[3], host[4], host[5] };

		if ((tap = open_tap("vax0", t)) < 0)
			why = "no tap in this Linux (one of August 2026 or later has it)";
		else {
			memcpy(host, t, 6);
			routed = 1;
			tap_ready();
			set("1", "/proc/sys/net/ipv4/conf/vax0/proxy_arp");
			nkept = 0;	/* (gone with vax0) */
			set("1", "/proc/sys/net/ipv4/ip_forward");
			set("1", "/proc/sys/net/ipv4/conf/%s/proxy_arp", name);
		}
	} else if (open_wire(name) < 0)
		why = strerror(errno);
	else if ((tap = open_tap("vax0", host)) >= 0)
		tap_ready();
	if (why) {
		if (strcmp(told, name))	/* once, not every second */
			say("%s: %s%s%s", name, why, *o ? "; the one with a cable is " : "", o);
		strcpy(told, name);
		net[0] = 0;
		close_net();
		return -1;
	}
	told[0] = 0;
	net_ix = if_nametoindex(name);
	say("%s: open%s", name, routed ? tap >= 0 && name[0] == 'w' ?
	    ", the MiSTer is the VAX's router" : "" : tap < 0 ?
	    " (no tap in this Linux: the VAX and the MiSTer do not see each other)" : "");
	return 0;
}

/* ------------------------------------------------------------- frames */

static uint32_t crc_tab[256];
static unsigned long n_tx, n_rx;

static void show(const char *what, const uint8_t *f, int n)
{
	if (verbose)
		say("%s %4d bytes, %s to %s, type %02X-%02X", what, n, addr(f + 6),
		    addr(f), f[12], f[13]);
}

static void send_to(int fd, const uint8_t *f, int n)
{
	if (fd >= 0 && write(fd, f, n) < 0 && errno != EAGAIN && errno != ENOBUFS &&
	    verbose)
		say("not sent: %s", strerror(errno));
}

/* a frame from the VAX */
static void from_vax(const uint8_t *f, int n)
{
	static const uint8_t arp[8] = { 0x08, 0x06, 0, 1, 0x08, 0x00, 6, 4 };

	show("sent", f, n);
	if (tap >= 0 && strncmp(net, "tap", 3) && n >= 42 && !memcmp(f + 12, arp, 8)) {
		uint32_t ip;		/* where it says it is */

		memcpy(&ip, f + 28, 4);
		if (ip && ip != vaxip) {
			if (vaxip)
				route(vaxip, 0);
			vaxip = ip;
			route(ip, 1);
			say("the VAX is %d.%d.%d.%d", f[28], f[29], f[30], f[31]);
		}
	}
	if (routed) {
		send_to(tap, f, n);
		return;
	}
	if (!memcmp(f, host, 6)) {	/* for this Linux: not on the wire */
		send_to(tap, f, n);
		return;
	}
	send_to(wire, f, n);
	if (f[0] == 0xFF)		/* for everybody, and this Linux */
		send_to(tap, f, n);
}

/* room in the receive ring: what does not fit yet waits in the socket */
static int room(void)
{
	return get32(W_RXW) - get32(W_RXR) < RX_SLOTS;
}

/* a frame for it: into the receive ring */
static void to_vax(uint8_t *f, int n)
{
	uint32_t w = get32(W_RXW), c = ~0u, x;
	unsigned slot = RX_SLOT(w) / 4;
	int i;

	if (n < 14 || n > MAXFRAME)
		return;
	show("received", f, n);
	if (n < 60) {			/* as the wire would have it */
		memset(f + n, 0, 60 - n);
		n = 60;
	}
	for (i = 0; i < n; i++)
		c = crc_tab[(c ^ f[i]) & 0xFF] ^ (c >> 8);
	c = ~c;
	for (i = 0; i < 4; i++)
		f[n++] = c >> (8 * i);
	memset(f + n, 0, 4);
	for (i = 0; i < n; i += 4) {
		memcpy(&x, f + i, 4);
		mb[slot + 2 + i / 4] = x;
	}
	__sync_synchronize();
	mb[slot] = n;
	mb[slot + 1] = 0;
	__sync_synchronize();
	put32(W_RXW, w + 1);
	n_rx++;
}

static int take_from_vax(void)
{
	uint32_t w = get32(W_TXW), r = get32(W_TXR), f[(MAXFRAME + 7) / 4];
	int some = 0;

	if (w - r > 8)			/* not a ring's */
		r = w;
	while (r != w) {
		unsigned slot = TX_SLOT(r) / 4;
		int n = mb[slot] & 0x7FF, i;

		if (n >= 14 && n <= MAXFRAME) {
			for (i = 0; i < n; i += 4)
				f[i / 4] = mb[slot + 2 + i / 4];
			from_vax((uint8_t *)f, n);
			n_tx++;
		}
		__sync_synchronize();
		put32(W_TXR, ++r);
		some = 1;
	}
	return some;
}

static int take_from(int fd)
{
	static uint8_t f[2048];
	int some = 0, n;

	while (fd >= 0 && some < 32 && room() && (n = read(fd, f, sizeof f)) > 0) {
		to_vax(f, n);
		some++;
	}
	return some;
}

/* ---------------------------------------------------------------- main */

static volatile sig_atomic_t stop;
static void on_signal(int s) { (void)s; stop = 1; }

static int lock_fd = -1;
static const char LOCK[] = "/tmp/decvax_net.pid";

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

static void usage(void)
{
	fprintf(stderr, "decvax_net [-i eth0|eth1|wlan0|tap0] [-a 08-00-2B-xx-xx-xx] "
		"[-b] [-k] [-v] [-m file]\n");
	exit(2);
}

int main(int argc, char **argv)
{
	static const char *const nets[4] = { "eth0", "eth1", "wlan0", "tap0" };
	const char *want = NULL, *file = NULL, *given = NULL, *name = "";
	int back = 0, kill_it = 0, c, i, fd, up = 0, pid;
	uint32_t gen = 0;
	uint8_t rom[6];
	uint64_t seen = 0, looked = 0, told = 0, last_try = 0;
	int linked = 1;			/* the wire has a cable, as far as was said */
	struct sigaction sa = { .sa_handler = on_signal };

	while ((c = getopt(argc, argv, "i:a:m:bkv")) != -1)
		switch (c) {
		case 'i': want = optarg; break;
		case 'a': given = optarg; break;
		case 'm': file = optarg; break;
		case 'b': back = 1; break;
		case 'k': kill_it = 1; break;
		case 'v': verbose = 1; break;
		default: usage();
		}
	if (optind != argc || (want && strlen(want) >= IFNAMSIZ))
		usage();
	if (given) {
		unsigned a[6];

		if (sscanf(given, "%x%*[-:]%x%*[-:]%x%*[-:]%x%*[-:]%x%*[-:]%x", &a[0],
			   &a[1], &a[2], &a[3], &a[4], &a[5]) != 6 || a[0] & 1)
			usage();
		for (i = 0; i < 6; i++)
			rom[i] = a[i];
	}
	pid = only_one();
	if (kill_it) {
		if (pid > 0 && kill(pid, SIGTERM) == 0) {
			for (i = 0; i < 30 && kill(pid, 0) == 0; i++)
				usleep(100000);
			printf("decvax_net: stopped\n");
		} else
			printf("decvax_net: not running\n");
		return 0;
	}
	if (pid) {
		printf("decvax_net: already running\n");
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
	mb = mmap(NULL, MB_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, file ? 0 : MB_BASE);
	if (mb == MAP_FAILED) {
		perror("the mailbox");
		return 1;
	}
	close(fd);
	if ((ctl = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0)) < 0) {
		perror("socket");
		return 1;
	}
	for (i = 0; i < 256; i++) {
		uint32_t x = i;
		int k;

		for (k = 0; k < 8; k++)
			x = x >> 1 ^ (0xEDB88320 & -(x & 1));
		crc_tab[i] = x;
	}
	if (back) {
		if (fork())
			_exit(0);
		setsid();
		fd = open("/tmp/decvax_net.log", O_WRONLY | O_CREAT | O_TRUNC, 0644);
		if (fd >= 0) {
			dup2(fd, 1);
			dup2(fd, 2);
			close(fd);
		}
		if ((fd = open("/dev/null", O_RDONLY)) >= 0) {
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
	say("waiting for the VAX's DEUNA");

	while (!stop) {
		uint64_t now = ms();
		struct pollfd p[2];
		int some, n = 0;

		/*
		 * Is the core there? It writes MAC and OPT again every
		 * millisecond or so; OPT is spoilt here once a second to see
		 * whether it does.
		 */
		if (now - looked >= (up ? 1000 : 300) ||
		    (up && mb[2 * W_MAGIC + 1] != MAGIC >> 32)) {
			int there = get64(W_MAGIC) == MAGIC;

			if (there && !up) {
				put32(W_OPT, 0xFFFFFFFF);
				usleep(20000);
			}
			there = there && get32(W_OPT) != 0xFFFFFFFF;
			if (there && !up) {
				up = 1;
				gen = ~get32(W_GEN);
				say("the DEUNA is there");
			} else if (!there && up) {
				up = 0;
				close_net();
				name = "";
				say("the DEUNA is gone (%lu frames sent, %lu received)", n_tx, n_rx);
			}
			if (up)
				put32(W_OPT, 0xFFFFFFFF);
			looked = now;
		}
		if (!up) {
			usleep(100000);
			continue;
		}

		/* the network the OSD asks for, the DEUNA's address */
		if (get32(W_GEN) != gen) {
			gen = get32(W_GEN);
			told = 0;
		}
		if (now - told >= 500 || !told) {
			uint32_t o = get32(W_OPT);
			uint64_t m = get64(W_MAC);
			uint8_t a[6];

			if (want)
				name = want;
			else if (o != 0xFFFFFFFF)
				name = nets[o & 3];
			if (net[0] && if_nametoindex(net) != net_ix) {
				say("%s: gone", net);	/* an adapter pulled out */
				close_net();
			}
			if (name[0] && strcmp(name, net) && (now - last_try >= 1000 || !last_try)) {
				last_try = now;
				linked = 1;
				vax[0] = 0xFF;	/* none yet */
				open_net(name);
			}
			for (i = 0; i < 6; i++)
				a[i] = m >> (40 - 8 * i);
			if (net[0] && m >> 63 && (memcmp(a, vax, 6) || prom != (int)(m >> 62 & 1))) {
				memcpy(vax, a, 6);
				prom = m >> 62 & 1;
				wire_filter();
				say("the DEUNA is %s%s", addr(vax),
				    prom ? ", and listens to everything" : "");
			}
			/* a wire with no cable: said once, after some seconds */
			if (wire >= 0 && now - last_try >= 5000 && if_linked(net) != linked) {
				const char *o = others(net);

				linked = !linked;
				say("%s: %s%s%s", net, linked ? "its cable is there" : "it has no cable",
				    !linked && *o ? "; the one that has is " : "", linked ? "" : o);
			}
			/* its ROM's address, and whether there is a network */
			if (!name[0])
				continue;		/* (the OSD's word is not back yet) */
			if (!given) {
				static const uint8_t none[6];

				rom[0] = 0x08; rom[1] = 0x00; rom[2] = 0x2B;
				if ((!strncmp(name, "tap", 3) || if_addr(name, a) < 0 ||
				     !memcmp(a, none, 6)) && if_addr("eth0", a) < 0)
					memcpy(a, "\0\0\0\0\x4E\x01", 6);
				memcpy(rom + 3, a + 3, 3);
			}
			m = 1ull << 63 | (uint64_t)!!net[0] << 62;
			for (i = 0; i < 6; i++)
				m |= (uint64_t)rom[i] << (40 - 8 * i);
			if (get64(W_PMAC) != m)
				put64(W_PMAC, m);
			told = now;
		}

		/* the frames, both ways; soon again while there are some */
		some = take_from_vax();
		some += take_from(wire);
		some += take_from(tap);
		if (some)
			seen = now;
		if (wire >= 0)
			p[n++] = (struct pollfd){ .fd = wire, .events = POLLIN };
		if (tap >= 0)
			p[n++] = (struct pollfd){ .fd = tap, .events = POLLIN };
		if (some < 32) {
			struct timespec t = { 0, now - seen < 200 ? 200000 : 2000000 };

			ppoll(p, n, &t, NULL);
		}
	}

	if (up)
		put64(W_PMAC, 0);		/* nobody is here any more */
	close_net();
	say("the end: %lu frames sent, %lu received", n_tx, n_rx);
	unlink(LOCK);
	return 0;
}
