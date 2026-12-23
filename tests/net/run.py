#!/usr/bin/env python3
"""run.py - the program that carries the DEUNA's frames on MiSTer's Linux
(tools/net/decvax_net.c), tried on this machine.

    sudo python3 tests/net/run.py [-v] [ARM BINARY]

Three network namespaces: "vax", whose interface de0 is a tap that
fakecore.c ties to the DEUNA's mailbox, in a file, as the core would;
"mister", where decvax_net runs, with eth0 (or wlan0); and "pc", another
machine on the same wire, a bridge. What a VAX would do with its DEUNA is
done by the Linux of "vax". With an ARM binary it is that one, under
qemu-arm-static, that is tried.

Needs root, gcc, iproute2, ethtool, ping, tcpdump and /dev/net/tun.
"""
import hashlib
import os
import re
import signal
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, '..', '..')
verbose = '-v' in sys.argv
arm = [a for a in sys.argv[1:] if a != '-v']
fails = 0
procs = []


def sh(cmd, ns=None, ok=True):
    if ns:
        cmd = 'ip netns exec %s sh -c "%s"' % (ns, cmd.replace('"', '\\"').replace('$', '\\$'))
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True)
    if ok and r.returncode:
        raise SystemExit('%s: %s%s' % (cmd, r.stdout, r.stderr))
    return r.stdout


def start(ns, args, out=None):
    p = subprocess.Popen(['ip', 'netns', 'exec', ns] + args, stdout=out or subprocess.DEVNULL,
                         stderr=subprocess.STDOUT)
    procs.append(p)
    return p


def check(what, good, more=''):
    global fails
    print('%-66s %s' % (what, 'ok' if good else 'FAIL' + (': ' + str(more) if more else '')))
    if not good:
        fails += 1


def ping(ns, to, n=3, more=''):
    return ' 0%' in sh('ping -c %d -i 0.1 -W 1 %s %s | grep loss' % (n, more, to), ns, False)


def wait(cond, t=6):
    for _ in range(int(t * 10)):
        if cond():
            return True
        time.sleep(0.1)
    return False


def copy(src, dst, addr, size, tmp):
    """a TCP transfer from one namespace to another: the same bytes?"""
    a, b = os.path.join(tmp, 'a'), os.path.join(tmp, 'b')
    with open(a, 'wb') as f:
        f.write(os.urandom(size))
    if os.path.exists(b):
        os.unlink(b)
    py = 'import socket,sys;'
    srv = start(dst, [sys.executable, '-c', py + '''
s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("",7777)); s.listen(1); s.settimeout(30); c,_=s.accept(); c.settimeout(30)
f=open(%r,"wb")
while 1:
    d=c.recv(65536)
    if not d: break
    f.write(d)
f.close()''' % b])
    time.sleep(0.4)
    t = time.time()
    subprocess.run(['ip', 'netns', 'exec', src, sys.executable, '-c', py + '''
s=socket.create_connection((%r,7777),10); s.settimeout(30); s.sendall(open(%r,"rb").read()); s.close()'''
                    % (addr, a)], capture_output=True)
    try:
        srv.wait(40)
    except subprocess.TimeoutExpired:
        srv.kill()
    t = time.time() - t
    same = os.path.exists(b) and hashlib.md5(open(a, 'rb').read()).digest() == \
        hashlib.md5(open(b, 'rb').read()).digest()
    return same, '%.0f KB/s' % (size / 1024 / max(t, 0.001))


def wire(ns, dev):
    """what goes out is what a wire has: the sums done, a packet a frame"""
    sh('ethtool -K %s tx off tso off gso off' % dev, ns)


def setup(name):
    for ns in ('vax', 'mister', 'pc'):
        sh('ip netns add ' + ns)
        sh('ip link set lo up', ns)
    sh('ip link add brt type bridge && ip link set brt up')
    for ns, dev, ip in (('mister', name, '10'), ('pc', 'eth0', '2')):
        sh('ip link add t_%s type veth peer name %s netns %s' % (ns, dev, ns))
        sh('ip link set t_%s master brt up' % ns)
        sh('ip addr add 192.168.77.%s/24 dev %s && ip link set %s up' % (ip, dev, dev), ns)
        wire(ns, dev)
    sh('sysctl -qw net.ipv4.conf.all.rp_filter=0 net.ipv4.conf.default.rp_filter=1 '
       'net.ipv4.ip_forward=0', 'mister')


def clean():
    for p in procs:
        if p.poll() is None:
            p.send_signal(signal.SIGKILL)
            p.wait()
    procs.clear()
    # the links by name: with their namespace they go when the kernel has time
    for link in ('t_mister', 't_pc', 't_other', 'brt'):
        sh('ip link del ' + link, ok=False)
    for ns in ('vax', 'mister', 'pc'):
        sh('ip netns del ' + ns, ok=False)


def one(osd, name, tmp, prog, tun=True):
    print('--- %s%s' % (name, '' if tun else ', a Linux without taps'))
    if not tun:                         # what was MiSTer's until August 2026
        prog = ['unshare', '-m', 'sh', '-c', 'mount -t tmpfs none /dev/net; exec "$@"', 'sh'] + prog
    clean()
    setup(name)
    mb, log = os.path.join(tmp, 'mb'), os.path.join(tmp, 'log')
    if os.path.exists(mb):
        os.unlink(mb)
    core = start('vax', [os.path.join(tmp, 'fakecore'), mb, str(osd)],
                 open(os.path.join(tmp, 'corelog'), 'w'))
    wait(lambda: os.path.exists(mb) and os.path.getsize(mb) == 65536)
    p = start('mister', prog + ['-m', mb] + (['-v'] if verbose else []), open(log, 'w'))
    text = lambda: open(log).read()
    hw = sh('cat /sys/class/net/%s/address' % name, 'mister').strip()
    want = '08:00:2b:' + hw[9:]
    check('the DEUNA gets its address', wait(lambda: want in sh('ip link show de0', 'vax')),
          sh('ip link show de0', 'vax') + text())
    sh('ip addr add 192.168.77.20/24 dev de0 && ip link set de0 up', 'vax')
    wait(lambda: 'open' in text())
    check('ping, the VAX to a PC', wait(lambda: ping('vax', '192.168.77.2')), text())
    check('ping, the PC to the VAX', ping('pc', '192.168.77.20'))
    check('ping, 1500 bytes', ping('vax', '192.168.77.2', 5, '-s 1472'))
    ways = [('vax', 'pc', '2', 'the VAX to the PC'), ('pc', 'vax', '20', 'the PC to the VAX')]
    if tun:
        check('ping, the VAX to the MiSTer', ping('vax', '192.168.77.10'), text())
        check('ping, the MiSTer to the VAX', ping('mister', '192.168.77.20'))
        ways += [('vax', 'mister', '10', 'the VAX to the MiSTer'),
                 ('mister', 'vax', '20', 'the MiSTer to the VAX')]
    else:
        check('it says that there is no tap', 'no tap' in text(), text())
        check('no ping, the MiSTer to the VAX', not ping('mister', '192.168.77.20', 1))
        check('the PC and the MiSTer', ping('pc', '192.168.77.10'))
    for a, b, ip, what in ways:
        good, speed = copy(a, b, '192.168.77.' + ip, 3000000, tmp)
        check('TCP, 3 MB from %s (%s)' % (what, speed), good)

    # what the PC sees of the VAX: its own address on a wire, the MiSTer's on the air
    sh('ip neigh flush all', 'pc')
    ping('pc', '192.168.77.20', 1)
    seen = re.search(r'192\.168\.77\.20 .*lladdr (\S+)', sh('ip neigh', 'pc'))
    if name[0] == 'e':
        check('the PC sees the DEUNA\'s address', seen and seen.group(1) == want, sh('ip neigh', 'pc'))
        # any protocol, both ways: a frame of LAT (60-04) to its multicast address
        cap = os.path.join(tmp, 'cap')
        for a, b, dev, src in (('vax', 'pc', 'de0', want), ('pc', 'vax', 'eth0', None)):
            other = 'eth0' if dev == 'de0' else 'de0'
            td = start(b, ['timeout', '4', 'tcpdump', '-l', '-nn', '-e', '-i', other, '-c', '1', 'ether proto 0x6004'],
                       open(cap, 'w'))
            time.sleep(1.2)
            sh('python3 -c \'import socket; s=socket.socket(17,3); s.bind(("%s",0)); '
               'm=open("/sys/class/net/%s/address").read().strip(); '
               's.send(bytes.fromhex("09002b00000f"+m.replace(":","")+"6004")+bytes(50))\'' % (dev, dev), a)
            td.wait()
            check('LAT\'s multicast, from the %s' % ('VAX' if a == 'vax' else 'PC'),
                  '09:00:2b:00:00:0f' in open(cap).read(), open(cap).read())
        # DECnet gives the DEUNA another address
        sh('ip link set de0 address aa:00:04:00:01:04', 'vax')
        check('another address for the DEUNA (AA-00-04-00-01-04)',
              wait(lambda: 'AA-00-04-00-01-04' in text()) and ping('vax', '192.168.77.2') and
              ping('pc', '192.168.77.20', 5), text())
        other = sh('ip -s link show %s' % name, 'mister')
        # an adapter pulled out and put in again
        sh('ip link set t_mister down')
        time.sleep(0.5)
        sh('ip link set t_mister up')
        check('the cable out and in again', wait(lambda: ping('vax', '192.168.77.2', 1), 10), text())
        sh('ip link del t_mister')
        check('the adapter out', wait(lambda: 'gone' in text(), 4) and
              wait(lambda: 'there is no such network' in text(), 4), text())
        sh('ip link add t_mister type veth peer name %s netns mister' % name)
        sh('ip link set t_mister master brt up')
        sh('ip addr add 192.168.77.10/24 dev %s && ip link set %s up' % (name, name), 'mister')
        wire('mister', name)
        check('the adapter in again', wait(lambda: ping('vax', '192.168.77.2', 1), 10), text())
        # no cable in it, and one in another adapter
        sh('ip link add t_other type veth peer name eth3 netns mister')
        sh('ip link set t_other master brt up')
        sh('ip link set eth3 up', 'mister')
        sh('ip link set t_mister down')
        check('no cable, and which one has', wait(lambda: 'eth0: it has no cable; the one that has is eth3' in text(), 9),
              text())
        sh('ip link set t_mister up')
        check('  and there again', wait(lambda: 'eth0: its cable is there' in text(), 9) and
              wait(lambda: ping('vax', '192.168.77.2', 1), 10), text())
        sh('ip link del t_other')
    else:
        hwn = sh('cat /sys/class/net/%s/address' % name, 'mister').strip()
        check('the PC sees the MiSTer\'s address', seen and seen.group(1) == hwn, sh('ip neigh', 'pc'))

    # the DEUNA off and on in the OSD; the core gone; the program gone
    core.send_signal(signal.SIGUSR1)
    check('the DEUNA off (OSD)', wait(lambda: 'is gone' in text(), 4), text())
    check('  and nothing of ours left', 'vax0' not in sh('ip link', 'mister') and
          'PROMISC' not in sh('ip link', 'mister') and
          sh('cat /proc/sys/net/ipv4/ip_forward', 'mister').strip() == '0', sh('ip link', 'mister'))
    core.send_signal(signal.SIGUSR1)
    check('  and on', wait(lambda: ping('vax', '192.168.77.2', 1), 10), text())
    n = text().count('is gone')
    core.send_signal(signal.SIGUSR2)
    check('another core loaded', wait(lambda: text().count('is gone') > n, 5), text())
    core.kill()
    core.wait()
    core = start('vax', [os.path.join(tmp, 'fakecore'), mb, str(osd)],
                 open(os.path.join(tmp, 'corelog'), 'a'))
    time.sleep(1)
    sh('ip addr add 192.168.77.20/24 dev de0; ip link set de0 up', 'vax', False)
    check('and this one again', wait(lambda: ping('vax', '192.168.77.2', 1), 10), text())
    r = subprocess.run(['ip', 'netns', 'exec', 'mister'] + prog + ['-m', mb], capture_output=True, text=True)
    check('only one at a time', 'already running' in r.stdout, r.stdout)
    r = subprocess.run(['ip', 'netns', 'exec', 'mister'] + prog + ['-k'], capture_output=True, text=True)
    check('stopped with -k', 'stopped' in r.stdout and wait(lambda: p.poll() == 0, 3), r.stdout)
    check('  and nothing of ours left', 'vax0' not in sh('ip link', 'mister') and
          sh('cat /proc/sys/net/ipv4/ip_forward', 'mister').strip() == '0')
    check('the core heard no bad frame', core.poll() is None, open(os.path.join(tmp, 'corelog')).read())
    if verbose:
        print(text())


def main():
    with tempfile.TemporaryDirectory() as tmp:
        sh('gcc -O2 -o %s/fakecore %s/fakecore.c' % (tmp, HERE))
        if arm:
            prog = ['qemu-arm-static', os.path.abspath(arm[0])]
        else:
            sh('gcc -O2 -o %s/decvax_net %s/tools/net/decvax_net.c' % (tmp, ROOT))
            prog = [os.path.join(tmp, 'decvax_net')]
        try:
            one(0, 'eth0', tmp, prog)
            one(0, 'eth0', tmp, prog, False)
            one(2, 'wlan0', tmp, prog)
        finally:
            clean()
    print('%d failed' % fails)
    return fails != 0


if __name__ == '__main__':
    sys.exit(main())
