#!/usr/bin/env python3
"""ysta.py - how long the CPU's paths are, without Quartus.

    python3 tools/ysta.py [-n paths] [-p register] [commit]

Synthesizes rtl/cpu.v (of the working tree, or of a commit) for the Cyclone V
with yosys and walks the netlist from register to register with the cells'
delays (yosys' own figures for the family) and a guess for the wires, 0.5 ns
and 0.1 more for each doubling of the fan-out. Prints the longest path to
each register, longest first; -p shows the ones to a register cell by cell.

The figures are not Quartus': it places and routes, and restructures logic
better. What they are good for is comparing: a change that makes the longest
path here longer than it was in a build that met its timing will be hard on
Quartus too. Bundle 28 met it with 3.2 ns to spare (the longest path then,
an internal register's value on its way into the ALU, is gone); this says
19.6 ns for it, 19.4 for bundle 29 and 18.0 for bundle 30.

Needs yosys (0.33 or so, with synth_intel_alm). A minute. The floating point
and the decimal unit are left out (small registers in their place): they
have paths of their own, which yosys maps badly, and nothing here is about
them.
"""
import collections
import getopt
import json
import math
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILES = ('div ucode intrpt intclk constx consrx cons86 console mmu argdecode '
         'alu vcache cmdecode cpu').split()
STUBS = '''`default_nettype none
module fpunit(input clk, input rst, input fu, input ld, input [1:0] ld_slot,
 input [1:0] ld_fmt, input ld_lit, input [127:0] ld_data, input wr,
 input [3:0] wa, input [31:0] wd, input [3:0] ra, output reg [31:0] rd,
 output busy);
 reg [127:0] a[3:0]; reg [31:0] m[7:0]; reg b; reg [2:0] c;
 always @(posedge clk) begin
  if (ld) a[ld_slot] <= ld_data;
  if (wr) m[wa[2:0]] <= wd;
  b <= wr & ~rst; c <= {fu, ld_fmt} ^ {3{ld_lit}};
 end
 always @* rd = ra[3] ? a[ra[1:0]][31:0] ^ a[ra[1:0]][127:96] ^
  a[ra[1:0]][95:64] ^ a[ra[1:0]][63:32] : m[ra[2:0]];
 assign busy = b ^ c[0] ^ c[1] ^ c[2];
endmodule
module decunit(input clk, input rst, input wr, input [3:0] wa, input [31:0] wd,
 input [3:0] ra, output reg [31:0] rd, output busy);
 reg [31:0] m[7:0]; reg b;
 always @(posedge clk) begin
  if (wr) m[wa[2:0]] <= wd;
  b <= wr & wa[3] & ~rst;
 end
 always @* rd = m[ra[2:0]];
 assign busy = b;
endmodule
'''
SCRIPT = '''read_verilog -DMISTER -Irtl %s
hierarchy -top cpu
synth_intel_alm -family cyclonev -top cpu -noiopad -noclkbuf -run begin:map_luts
techmap -map +/intel_alm/common/abc9_map.v
abc9 -maxlut 6 -W 600
techmap -map +/intel_alm/common/abc9_unmap.v
techmap -map +/intel_alm/common/alm_map.v
opt -fast
clean
write_json net.json
'''
# cell delays, ns: yosys, techlibs/intel_alm/common/alm_sim.v
LUT = {'ALUT6': dict(A=.605, B=.583, C=.510, D=.512, E=.400, F=.097),
       'ALUT5': dict(A=.583, B=.510, C=.512, D=.400, E=.097),
       'ALUT4': dict(A=.510, B=.512, C=.400, D=.097),
       'ALUT3': dict(A=.510, B=.400, C=.097), 'ALUT2': dict(A=.400, B=.097),
       'NOT': dict(A=.097)}
ADD = {'SO': dict(A=1.342, B=1.323, C=.927, D0=.887, D1=.785, CI=.368),
       'CO': dict(A=1.082, B=1.062, C=.813, D0=.866, D1=1.198, CI=.036)}
FF, RAM, MLAB, MUL, SETUP = .55, 2.9, .49, 3.9, .3
# when the CPU's inputs arrive, and what is left after its outputs
INPUTS = {'CPU_ACK_I': 6.0, 'CPU_DAT_I': 7.0, 'CPU_MMF_I': 2.0, 'IO_ERR_I': 4.0,
          'MMU_PROG_I': 5.0}
INPUT, OUTPUT = 1.5, 5.0


def netlist(commit, tmp):
    os.makedirs(os.path.join(tmp, 'rtl'))
    if commit:
        tar = subprocess.run(['git', '-C', ROOT, 'archive', commit, 'rtl'],
                             capture_output=True, check=True).stdout
        subprocess.run(['tar', '-x', '-C', tmp], input=tar, check=True)
    else:
        for f in os.listdir(os.path.join(ROOT, 'rtl')):
            if f.endswith(('.v', '.vh', '.hex')):
                data = open(os.path.join(ROOT, 'rtl', f), 'rb').read()
                open(os.path.join(tmp, 'rtl', f), 'wb').write(data)
    # yosys does not take $fdisplay (the r-vax debugging output)
    call = re.compile(r'\$f?display\s*\((?:[^()"]|"(?:[^"\\]|\\.)*"|'
                      r'\((?:[^()]|\([^()]*\))*\))*\)\s*;')
    for f in FILES:
        p = os.path.join(tmp, 'rtl', f + '.v')
        s = open(p, errors='replace').read()
        open(p, 'w').write(call.sub(';', s))
    open(os.path.join(tmp, 'rtl', 'stubs.v'), 'w').write(STUBS)
    names = ' '.join('rtl/%s.v' % f for f in FILES + ['stubs'])
    open(os.path.join(tmp, 'run.ys'), 'w').write(SCRIPT % names)
    r = subprocess.run(['yosys', '-q', 'run.ys'], cwd=tmp, capture_output=True,
                       text=True)
    if r.returncode:
        sys.exit('yosys: ' + (r.stderr or r.stdout)[-2000:])
    return json.load(open(os.path.join(tmp, 'net.json')))['modules']['cpu']


class Net:
    def __init__(self, m):
        self.cells = m['cells']
        self.name = {}          # a net's shortest name from the source
        for nn, v in m['netnames'].items():
            for i, b in enumerate(v['bits']):
                nm = '%s[%d]' % (nn, i) if len(v['bits']) > 1 else nn
                old = self.name.get(b)
                if isinstance(b, int) and (old is None or (
                        nm[0] != '$' and (old[0] == '$' or len(nm) < len(old)))):
                    self.name[b] = nm
        self.fan = collections.Counter()
        self.arr, self.come, self.cell = {}, {}, {}
        self.walk(m)

    def wire(self, b, pin):
        return 0.0 if pin == 'CI' else .5 + .1 * math.log2(1 + self.fan[b])

    def walk(self, m):
        comb, driver = {}, {}
        for cn, c in self.cells.items():
            t = c['type'].replace('MISTRAL_', '')
            pins = [(p, b, c['port_directions'].get(p) == 'output')
                    for p, bits in c['connections'].items() for b in bits
                    if isinstance(b, int)]
            ins = [(p, b) for p, b, o in pins if not o and
                   p not in ('CLK', 'CLK1', 'ACLR')]
            outs = [(p, b) for p, b, o in pins if o]
            for _, b in ins:
                self.fan[b] += 1
            for _, b in outs:
                driver[b] = cn
                self.cell[b] = t
            if t in LUT or t == 'ALUT_ARITH' or t == 'MLAB' or 'MUL' in t:
                comb[cn] = (t, ins, outs)
            else:
                for _, b in outs:
                    self.arr[b] = RAM if t == 'M10K' else FF
        for pn, p in m['ports'].items():
            if p['direction'] == 'input':
                for b in p['bits']:
                    self.arr[b] = INPUTS.get(pn, INPUT)
        left = {cn: len({b for _, b in ins if driver.get(b) in comb})
                for cn, (_, ins, _) in comb.items()}
        users = collections.defaultdict(set)
        for cn, (_, ins, _) in comb.items():
            for _, b in ins:
                if driver.get(b) in comb:
                    users[b].add(cn)
        ready = [cn for cn in comb if not left[cn]]
        while ready:
            cn = ready.pop()
            t, ins, outs = comb[cn]
            for po, bo in outs:
                best = (0.0, None)
                for p, b in ins:
                    if t == 'MLAB' and not p.startswith('B'):
                        continue
                    d = LUT[t][p] if t in LUT else ADD[po][p] \
                        if t == 'ALUT_ARITH' else MLAB if t == 'MLAB' else MUL
                    best = max(best, (self.arr.get(b, 0.0) + self.wire(b, p) + d,
                                      b), key=lambda x: x[0])
                self.arr[bo], self.come[bo] = best
            for b in {b for _, b in outs}:
                for x in users[b]:
                    left[x] -= 1
                    if not left[x]:
                        ready.append(x)
        self.ends = {}
        for cn, c in self.cells.items():
            if cn in comb:
                continue
            t = c['type'].replace('MISTRAL_', '')
            for p, bits in c['connections'].items():
                if c['port_directions'].get(p) == 'output' or \
                        p in ('CLK', 'CLK1', 'ACLR'):
                    continue
                if t == 'FF':
                    end = self.name.get(c['connections']['Q'][0], cn) + \
                        {'ENA': ' (enable)', 'SCLR': ' (clear)'}.get(p, '')
                else:
                    end = re.sub(r'(\.\d+)+$|\$.*', '', cn) + ' ' + p
                for b in bits:
                    if isinstance(b, int) and b in self.arr:
                        self.end(end, self.arr[b] + self.wire(b, p) + SETUP, b)
        for pn, p in m['ports'].items():
            if p['direction'] == 'output':
                for b in p['bits']:
                    if isinstance(b, int) and b in self.arr:
                        self.end('output ' + pn, self.arr[b] + OUTPUT, b)

    def end(self, name, d, b):
        group = re.sub(r'\[\d+\]', '', name)
        if d > self.ends.get(group, (0,))[0]:
            self.ends[group] = (d, b, name)

    def path(self, b):
        while b is not None:
            yield b
            b = self.come.get(b)


def main():
    opts, args = getopt.getopt(sys.argv[1:], 'n:p:h')
    opts = dict(opts)
    if '-h' in opts:
        print(__doc__)
        return
    with tempfile.TemporaryDirectory() as tmp:
        net = Net(netlist(args[0] if args else None, tmp))
    kinds = collections.Counter(c['type'].replace('MISTRAL_', '')
                                for c in net.cells.values())
    print('LUTs %d, adder bits %d, registers %d' % (
        sum(n for t, n in kinds.items() if t in LUT and t != 'NOT'),
        kinds['ALUT_ARITH'], kinds['FF']))
    want = opts.get('-p')
    count = int(opts.get('-n', 5 if want else 25))
    for d, b, name in sorted(net.ends.values(), reverse=True):
        if want and want not in name or name.startswith('$'):
            continue
        steps = list(net.path(b))
        print('%6.2f  %-32s from %s, %d cells' % (
            d, name, net.name.get(steps[-1], '?'), len(steps) - 1))
        if want:
            for x in steps:
                print('        %6.2f  %-44s fan-out %4d  %s' % (
                    net.arr.get(x, 0), net.name.get(x, '?')[:44], net.fan[x],
                    net.cell.get(x, 'input')))
        count -= 1
        if not count:
            break


if __name__ == '__main__':
    main()
