#!/usr/bin/awk -f
#
# Copyright (c) 2021 Anders Magnusson (ragge@tethuvudet.se).
# All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions
# are met:
# 1. Redistributions of source code must retain the above copyright
#    notice, this list of conditions and the following disclaimer.
# 2. Redistributions in binary form must reproduce the above copyright
#    notice, this list of conditions and the following disclaimer in the
#    documentation and/or other materials provided with the distribution.
#
# THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
# IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
# OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
# IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
# INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
# NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
# DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
# THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
# (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
# THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
#
#
# Two microcode files are output;
#	uc-insn.hex - per-instruction defines and offset for next file.
#	uc-args.hex - the arg steps executed for each instruction.
#	uc-step.hex - the microcode steps taken for this instruction.
#
# uc-insn.hex is 512 rows of 64 (72) bits each: rows 0-255 for the one-byte
# opcodes, rows 256-511 for the two-byte ones (FD xx, written FDxx in the
# !OPCODES list).
# Bit definition (right to left)
#	0-7	offset into uc-args (bit 8 of it in bit 15)
#	8	instruction has args
#	9	instruction is emulated (calling macrocode)
#	37-46	time=n: how many 20 ns clocks longer a VAX 8600 takes for
#		the instruction than the core does, in half clocks (2
#		clocks where the list does not say); cpu.v, gov_on
#
# uc-args.hex is 512 rows of 64 (72) bits each.
# Each row has bit 0-4 for each arg.
# Of them 0-2 are address mode;
#	read:   100
#	write   010
#	modify: 110
#	addr:   001
#	branch: 011
#
#	The next two (3-4) are the size of the arg;
#	byte    00
#	word    01
#	long    10	(also F_floating)
#	quad    11	(also D_ and G_floating; with bit 7 octaword and
#			H_floating)
#
#	5	set if emulated
#	6	set if last arg
#	7	16 bytes (o, h)
#	15-8	argument byte if emulated
#	19-16	arg register to put arg in
#	20	a floating operand (f, d, g, h): read, it goes to slot
#		<17:16> of the floating point unit instead of arg[]
#	23-21	its format: 0 F, 1 D, 2 G, 3 H
#
#	# Bit 36-39 are used to mask the psw.
#
# uc-step.hex is 4096 rows of 88 bits, one microcode step each: bits 0-55 as
# in ucode.v, 56-71 the constant, and
#	72-77	the register the left operand crv reads: 0 the one the last crn
#		named; 1n register n (r0-r11, ap, fp, sp, pc); 20 the register
#		mask's next (rm), which leaves the mask as the step executes
#	78-83	the register a step writes ("wr0".."wr11", wap, wfp, wsp, wpc,
#		wrm: crw and wreg at once; with rmem, the longword read), the
#		same codes; the write goes on beside the next step
#	84-85	push (1), pop (2): the reference's address is the last one's
#		minus or plus 4, whatever the ALU does (cpuaddr is not needed)
#	86	nw: the step does not wait for its reference (wmem, or rmem with
#		a register); the next step that needs the bus, or eoi, does
#	87	the left operand cpa: the address of the last reference
# and in the first 56: 53 sync (waits for a reference in progress), 54 wdm
# (the data stored is the longword read last), 55 maskl (the destination mask
# with the lowest register first; mask: the highest first). zcond and nzcond
# together are mnz, "registers are left in the mask".
#
function h1tod1(h, d) {
	h = tolower(h);
	if (h == "a") d = 10;
	else if (h == "b") d = 11;
	else if (h == "c") d = 12;
	else if (h == "d") d = 13;
	else if (h == "e") d = 14;
	else if (h == "f") d = 15;
	else d = h+0;

	return d;
}

function hex2dec(h) {
	return h1tod1(substr(h,1,1)) * 16 + h1tod1(substr(h,2,1));
}

function err(s) {
	print "ERROR: " s;
	exit(1);
}

function bitset3(line, bit, val) {
	bit = 80 - bit;
#printf "bitset3: line %d bit %d val %s\n", line, bit, val#;
#printf "bitset3: pargl: %s\n", arglist[line];
	arglist[line] = substr(arglist[line], 1, bit-3) val \
		substr(arglist[line], bit+1);
#printf "bitset3: eargl: %s\n", arglist[line];
}

#
# set bit bit in string lst
# lst is expected to be llen digits.
#
function bitset(lst, bit, llen) {
	bit = llen - bit;
	return substr(lst, 1, bit-1) "1" substr(lst, bit+1);
}

function line2hex(ln, lst, llen,    i, n, rv) {
	if (length(lst) != llen)
		err("bad len " length(lst) " line " ln ": " lst);
	for (i = 1; i < llen; i+= 4) {
		n = substr(lst, i, 1) * 8 + \
		    substr(lst, i+1, 1) * 4 + \
		    substr(lst, i+2, 1) * 2 + \
		    substr(lst, i+3, 1);
		rv = rv sprintf("%X", n);
	}
	return rv;
}

function line2hex32(ln, lst,   i, n, rv) {
	if (length(lst) != 32)
		err("bad len32 " length(lst) " line " ln ": " lst);
	for (i = 1; i < 32; i+= 4) {
		n = substr(lst, i, 1) * 8 + \
		    substr(lst, i+1, 1) * 4 + \
		    substr(lst, i+2, 1) * 2 + \
		    substr(lst, i+3, 1);
		rv = rv sprintf("%X", n);
	}
	return rv;
}

function num2bit(num, sz,    shsz, i, rv) {
	for (i = shsz = 1; i < sz; i++)
		shsz *= 2;
# printf "num %d sz %d shsz %d\n", num, sz, shsz;
	num += 0; # XXX ensure numeric
	for (i = sz-1; i >= 0; i--) {
		if (num >= shsz) {
# printf "%d >= %d: rv %s\n", num, shsz, rv;
			rv = rv "1";
			num -= shsz;
		} else
			rv = rv "0";
		shsz /= 2;
	}
# printf "rv  %s\n", rv;
	return rv;
}

function aluops(op) {
	if (op in aluop)
		return aluop[op];
	err(op " aluop not found");
}

function leftops(op) {
	if (op in leftop)
		return leftop[op];
	err(op " leftop not found");
}

function rightops(op) {
	if (op in rightop)
		return rightop[op];
	err(op " rightop not found");
}

#
# Check if s is a hex string.
#
function ishex(s,    i, c) {
	for (i = 1; i <= length(s); i++) {
		c = substr(s,i,1);
		if (c !~ /[a-f]|[A-F]|[0-9]/) {
			return 0;
		}
	}
	return 1;
}

#
# Convert a hex string to binary
#
function hexcvt(s,    i, o) {
	o = "0000000000000000";
# print "hexcvt len " length(s);
	for (i = 1; i <= length(s); i++) {
		r = h1tod1(substr(s, i, 1));
		b = num2bit(r, 4);
		o = substr(o, 5) b;
# printf "hexcvt r %s b %s o %s\n", r,b,s;
	}
	return o;
}

BEGIN {
	# Get instruction name<->opcode mapping
#	FN="opcode.def";
#	while ((getline < FN) > 0) {
#		if (substr($1,1,1) == "#")
#			continue;
#		opmap[$2] = hex2dec($1)+0;
#	}
#	close(FN);

	# get legal microcode bit names and numbers
	FN="ucode.v";
	while ((getline < FN) > 0) {
		if ($1 != "`define")
			continue;
		legalbits[tolower($2)] = $3;
	}
	close(FN);

	# get ALU opcode names and numbers
	FN="aluops.vh";
	while ((getline < FN) > 0) {
		if ($1 != "`define")
			continue;
		aluop[tolower(substr($2,5))] = substr($3,4);
	}
	close(FN);

	# hidden bits
	fakearg["0"] = "00000000";
	fakearg["1"] = "00000001";
	fakearg["2"] = "00000010";
	fakearg["4"] = "00000100";
	fakearg["5"] = "00000101";
	fakearg["8"] = "00001000";
	fakearg["C"] = "00001100";
	fakearg["fp"] = "01011101";
	fakearg["sp"] = "01011110";
	fakearg["pc"] = "01011111";
	fakearg["(sp)+"] = "10001110";
	fakearg["-(sp)"] = "01111110";
	fakearg["(pc)+"] = "10001111";
	fakearg["b^d(pc)"] = "10101111";
	fakearg["w^d(pc)"] = "11001111";

	# used for ALU MUX
	leftop["arg1"] = rightop["arg1"] = 0;
	leftop["arg2"] = rightop["arg2"] = 1;
	leftop["arg3"] = rightop["arg3"] = 2;
	leftop["arg4"] = rightop["arg4"] = 3;
	leftop["argd0"] = rightop["argd0"] = 4;
	leftop["argd1"] = rightop["argd1"] = 5;
	leftop["argp0"] = rightop["argp0"] = 6;	# a register operand reads as
	leftop["argp1"] = rightop["argp1"] = 7;	# C0000000 + its number
	leftop["psl"] = rightop["psl"] = 8;
	leftop["const"] = rightop["const"] = 9;
	leftop["civ"] = 10; #  rightop["OPu"] = 10;
	leftop["crv"] = 11; # rightop["OPu"] = 10;
	leftop["rmemdat"] = 12; # rightop["OPu"] = 10;
	leftop["savpsw"] = 13; # rightop["OPu"] = 10;
	leftop["ures"] = 14; # rightop["OPu"] = 10;
	leftop["opc"] = 15;	# PC of the current instruction (oldpc)
	leftop["cpa"] = 14;	# the last reference's address (with bit 87)
	# crv of a named register: bits 77-72
	for (i = 0; i < 12; i++)
		regno["r" i] = i;
	regno["ap"] = 12;
	regno["fp"] = 13;
	regno["sp"] = 14;
	regno["pc"] = 15;
	regno["rm"] = 32;	# the register mask's
	for (r in regno) {
		leftop[r] = 11;
		regcode[r] = regno[r] == 32 ? "100000" : "01" num2bit(regno[r], 4);
	}
	# compatibility mode (cmdecode.v): the register field's register
	# number and that of R OR 1 (as crn takes them), what a branch or SOB
	# adds to PC, the instruction word
	rightop["cmr"] = 10;
	rightop["cmr1"] = 11;
	rightop["cmbr"] = 12;
	rightop["cmir"] = 13;

	# args to microcode instructions
	stepargs["wipr"] = 12;	# write to IPR
	stepargs["wmem"] = 13;	# write to memory
	stepargs["wreg"] = 14;	# write to memory
	stepargs["eoi"] = 15;	# last instruction
	stepargs["zcond"] = 16;	# only if result zero
	stepargs["nzcond"] = 17;# only if result !zero
	stepargs["wback"] = 18;	# write back results
	stepargs["savc"] = 19;	# save carry from op
	stepargs["ncond"] = 20;	# only if result negative
	stepargs["nncond"] = 21;# only if result !negative
	stepargs["wback2"] = 22;# write back results 2
	stepargs["goto"] = 23;	# goto somewhere
	stepargs["savnz"] = 24;	# save NZ flags from op
	stepargs["rmem"] = 25;	# next state is READMEM
	stepargs["savv"] = 30;	# set current reg
	stepargs["use8"] = 31;	# Use 8-bit for alu
	stepargs["resopflt"] = 32; # generate resopflt
	stepargs["use16"] = 33;	# Use 16-bit for alu
	stepargs["phys"] = 34;	# Address physical memory
	# 35-36 are size
	stepargs["wint"] = 37;	# rmem with write (modify) intent
	stepargs["probe"] = 38; # rmem only translates/checks (PROBEx; with phys: TBCHK)
	stepargs["xpush"] = 39; # wmem pushes an exception/interrupt frame
	# 40-51 the goto address
	stepargs["cmsz"] = 52;	# ALU at the compatibility mode operand size
	stepargs["sync"] = 53;	# wait for the reference in progress
	stepargs["wdm"] = 54;	# store the longword read last

	# sizes
	sizeres["byte"] = 0;
	sizeres["word"] = 1;
	sizeres["long"] = 2;
	sizeres["quad"] = 3;

	# destination for alu result
	alures["psl"] = 1;
	alures["argd0"] = 2;
	alures["argd1"] = 3;
	alures["arg1"] = 4;
	alures["arg2"] = 5;
	alures["arg3"] = 6;
	alures["arg4"] = 7;
	alures["argp0"] = 8;
	alures["argp1"] = 9;
	alures["crn"] = 10;
	alures["cpuaddr"] = 11;
	alures["crw"] = 12;
	alures["fpdv"] = 13;	# FPD save routine address, enables FPD faults
	alures["jmp"] = 14;	# computed goto: the next step is the result
	alures["mask"] = 15;	# the register mask, highest register first
	alures["maskl"] = 15;	# ... lowest first

	curargoff=0;
	emuloff = 1;
	stepoff = 0;

	# arglist contains the argument specifications.
	# inslist contains the instructions
	#
	# Create instruction specifications
	FN="ucode.def";
	lineno = 1;
	while ((getline < FN) > 0) {
		lineno++;
		if (substr($1,1,1) == "#")
			continue;
		if (NF == 0)
			continue;
		if ($1 == "!OPCODES") { state = 1; continue; }
		if ($1 == "!MICROCODE") { state = 2; continue; }
		if ($1 == "!INSTRUCTIONS") { state = 3; continue; }

		if (state == 1) {
			# FDxx: a two-byte opcode, FD then xx
			if (length($1) == 4) {
				if (toupper(substr($1,1,2)) != "FD")
					err("bad opcode " $1);
				opmap[$2] = 256 + hex2dec(substr($1,3,2));
			} else
				opmap[$2] = hex2dec($1)+0;
			continue;
		}

		if (state == 2) {
			shiftoff = 1;
			while ($shiftoff ~ /.*:/) {
				steplbl[substr($1,1,length($1)-1)] = stepoff;
				shiftoff++;
			}
			if (shiftoff > NF)
				continue;

			aop = aluops($shiftoff);
			shiftoff++;
			hval = "0000000000000000";
			# a step has one constant field: two different
			# constants cannot be both operands
			lconst = rconst = "";
# print " LOP " $shiftoff;
			# @label: the step address of label as the constant
			if (substr($shiftoff,1,1) == "@") {
				lop = leftops("const");
				constref[stepoff] = substr($shiftoff,2);
				lconst = $shiftoff;
			} else if (ishex($shiftoff)) {
				lop = leftops("const");
				hval = hexcvt($shiftoff);
				lconst = hval;
			} else
				lop = leftops($(shiftoff));
			shiftoff++;
# print " ROP " $shiftoff;
			if (substr($shiftoff,1,1) == "@") {
				rop = rightops("const");
				constref[stepoff] = substr($shiftoff,2);
				rconst = $shiftoff;
			} else if (ishex($shiftoff)) {
				rop = rightops("const");
				hval = hexcvt($shiftoff);
				rconst = hval;
# print " ROP2 hval " hval;
			} else
				rop = rightops($shiftoff);
			if (lconst != "" && rconst != "" && lconst != rconst)
				err("two different constants, line " lineno ": " $0);
			shiftoff++;

			# the register crv reads, the address as an operand
			xrs = "000000"; xrd = "000000"; xam = "00";
			xnw = "0"; xcpa = "0";
			if ($(shiftoff-2) in regcode)
				xrs = regcode[$(shiftoff-2)];
			if ($(shiftoff-2) == "cpa")
				xcpa = "1";
			if ($(shiftoff-1) in regcode)
				err("a register on the right, line " lineno);

			# ucstep[stepoff] = substr(hval,9)
			ucstep[stepoff] = hval "0000000000000000" \
			    "0000000000000000000000000000" \
			    num2bit(lop, 4) \
			    num2bit(rop, 4) \
			    num2bit(aop, 4);

			# bit 0-11 are input and op of the ALU.
			# 
			gotsize = 0;
			for (i = shiftoff; i <= NF; i++) {
				if ($i == "#")
					break;
				if ($i == "push") { xam = "01"; continue; }
				if ($i == "pop") { xam = "10"; continue; }
				if ($i == "nw") { xnw = "1"; continue; }
				if ($i == "mnz") {
					# registers left in the mask
					ucstep[stepoff] = bitset(bitset( \
					    ucstep[stepoff], 16, 72), 17, 72);
					continue;
				}
				if (substr($i,1,1) == "w" && \
				    substr($i,2) in regcode) {
					# crw and wreg at once, the register named
					xrd = regcode[substr($i,2)];
					ucstep[stepoff] = \
					    bitset(ucstep[stepoff], 14, 72);
					if (substr(ucstep[stepoff],43,4) == "0000")
						ucstep[stepoff] = \
						    substr(ucstep[stepoff],1,42) \
						    num2bit(12, 4) \
						    substr(ucstep[stepoff],47);
					continue;
				}
				if ($i in alures) {
					if ($i == "maskl")
						ucstep[stepoff] = \
						    bitset(ucstep[stepoff], 55, 72);
					s = ucstep[stepoff];
					if (substr(s,43,4) != "0000")
						err("duplicate alures");
					ucstep[stepoff] = substr(s,1,42) \
					    num2bit(alures[$i], 4) \
					    substr(s,47);
					continue;
				}
				if ($i in sizeres) {
					s = ucstep[stepoff];
					ucstep[stepoff] = substr(s,1,35) \
					    num2bit(sizeres[$i], 2) \
					    substr(s,38);
					gotsize = 1;
					continue;
				}
				if (!($i in stepargs))
					err($i " not in stepargs");
				ucstep[stepoff] = \
				    bitset(ucstep[stepoff], stepargs[$i], 72);
				if ($i == "goto") {
					i++;
			#		resolve[$i] = stepoff;
					resolve[stepoff] = $i;
				}
			}
			# compat
			if (gotsize == 0) {
				s = ucstep[stepoff];
				ucstep[stepoff] = substr(s,1,35) \
				    "10" substr(s,38);
			}
			# bits 87-72
			ucext[stepoff] = xcpa xnw xam xrd xrs;
			stepoff++;
			continue;
		}

		if (!($1 in opmap))
			err($1 " not found");
		insnr = opmap[$1];	# insnr is instruction number

		if (insnr in inslist)
			err("duplicate " $1);

	if ($2 in got_this_arg) {
		gotnum = got_this_arg[$2];
		got_skip = 1;
	} else {
		got_skip = 0;
		gotnum = curargoff;
		got_this_arg[$2] = curargoff;
	}
	

		if (gotnum >= 512)
			err("argument ROM full");
		instime = 2;
		inslist[insnr] = "0000000000000000000000000000000000000000" \
		    "00000000" (gotnum >= 256 ? "1" : "0") "000000" \
		    ($2 != "-" ? "1" : "0") num2bit(gotnum % 256,8);

	if (got_skip == 0) {
		n = split($2,a,",");
		rdcnt = 0;
		wrcnt = 0;
		if ($2 != "-")
		for (i = 1; i <= n; i++) {
			setrd = setwr = 0;
			rdno = -1;
			c = substr(a[i], 1, 1);
			if (c >= 0 && c <= 9) {
				rdno = c+0;
				a[i] = substr(a[i], 2);
				c = substr(a[i], 1, 1);
			}
# print $1 ": rdno " rdno " a[i] " a[i];

			if (c == "r") { al = "100"; setrd = 1; }
			else if (c == "w") { al = "010"; setwr = 1; }
			else if (c == "m") { al = "110"; setwr = setrd = 1; }
			else if (c == "a") { al = "001"; setrd = 1; }
			else if (c == "b") { al = "011"; setrd = 1; } # XXX
			else err("bad c " c);

			# size; o and h are 16 bytes (quad and the octa bit),
			# f d g h floating (the fpu bit and the format)
			c = substr(a[i], 2, 1);
			octa = "0";
			fpu = "0";
			fmt = "000";
			if (c == "b") al = "00" al;
			else if (c == "w") al = "01" al;
			else if (c == "l") al = "10" al;
			else if (c == "q") al = "11" al;
			else if (c == "o") { al = "11" al; octa = "1"; }
			else if (c == "f") { al = "10" al; fpu = "1"; }
			else if (c == "d") { al = "11" al; fpu = "1"; fmt = "001"; }
			else if (c == "g") { al = "11" al; fpu = "1"; fmt = "010"; }
			else if (c == "h") { al = "11" al; fpu = "1"; fmt = "011";
				octa = "1"; }
			else err("bad c2 " c);

			earg = "00000000";
			isearg = "0";
			if (length(a[i]) > 2) {
				if (substr(a[i], 3, 1) != "#")
					err("bad arg " a[i]);
				c = substr(a[i], 4);
				if (c in fakearg) {
					earg = fakearg[c];
					isearg = "1";
				} else
					err("bad fake arg " a[i]);
			}

			rdwr = "0000";
			if (rdno >= 0) {
				rdwr = num2bit(rdno,3);
				rdcnt++;
			} else if (setrd) {
				rdwr = num2bit(rdcnt,3);
				rdcnt++;
			} else
				rdwr = "000";
			if (setwr) {
				rdwr = wrcnt rdwr;
				wrcnt++;
			} else
				rdwr = "0" rdwr;
			arglist[curargoff++] = \
			    "0000000000000000000000000000000000000000" \
			    fmt fpu rdwr earg octa (i==n? "1" : "0") isearg al;

		}
	}

		for (i = 3; i <= NF; i++) {
			if ($i == "#")
				break;
			if (substr($i,1,4) == "lbl=") {
				lbl = substr($i,5);
				if (lbl in steplbl) {
#printf "lbl %s step %s insl1 %s\n", lbl, steplbl[lbl], inslist[insnr];
					inslist[insnr] = \
					    substr(inslist[insnr], 1, 64-59) \
					    num2bit(steplbl[lbl], 12) \
					    substr(inslist[insnr], 64-46);
#printf "lbl2 %s step %s insl1 %s\n", lbl, steplbl[lbl], inslist[insnr];
				} else
					err("bad label " lbl);

			} else if (substr($i,1,5) == "time=") {
				instime = substr($i,6) + 0;
			} else if ($i in legalbits) {
				inslist[insnr] = \
				    bitset(inslist[insnr], legalbits[$i], 64);
			} else
				err("bad bit " $i " line " lineno);
		}

		# a VAX 8600's speed: bits 46-37
		if (instime < 1 || instime > 511 ||
		    instime * 2 != int(instime * 2))
			err("bad time= line " lineno);
		inslist[insnr] = substr(inslist[insnr], 1, 17) \
		    num2bit(instime * 2, 10) substr(inslist[insnr], 28);

	}
	close(FN);

	for (i in resolve) {
		if (!(resolve[i] in steplbl))
			err(resolve[i] " not defined");
print "resolving " resolve[i] " pos " i " as " steplbl[resolve[i]];
		s = ucstep[i];
		# bits 51-40 (the step ROM has 4096 words); 55-52 are flags
		ucstep[i] = substr(s,1,20) num2bit(steplbl[resolve[i]], 12) \
		    substr(s,33);
	}

	# the hardware enters the compatibility mode table here (cpu.v,
	# CM_TABLE)
	if (!("cm_table" in steplbl) || steplbl["cm_table"] != 16)
		err("cm_table must be at step 16");

	for (i in constref) {
		if (!(constref[i] in steplbl))
			err(constref[i] " not defined");
		s = ucstep[i];
		ucstep[i] = num2bit(steplbl[constref[i]], 16) substr(s,17);
	}

	# print out instructions
	FN="uc-insn.hex";
	system("rm -f " FN);
	for (i = 0; i < 512; i++) {
		if (i in inslist) {
			print line2hex(i, inslist[i], 64) >> FN;
			numinst++;
		} else
			print "8000000000000000" >> FN;
	}
	close(FN);
	print "instructions " numinst;

	# print out arguments
	FN="uc-args.hex";
	system("rm -f " FN);
	if (curargoff > 512)
		err("argument ROM full");
	for (i = 0; i < 512; i++) {
		if (i in arglist) {
			print line2hex(i, arglist[i], 64) >> FN;
			numargs++;
		} else
			print "0000000000000000" >> FN;
	}
	close(FN);
	print "arguments " numargs;

	# print out microcode steps
	FN="uc-step.hex";
	system("rm -f " FN);
	if (stepoff > 4096)
		err("microcode step ROM full");
	for (i = 0; i < 4096; i++) {
		if (i in ucstep) {
			print line2hex(i, ucext[i] ucstep[i], 88) >> FN;
			numstep++;
		} else
			print "0000000000000000000000" >> FN;
	}
	close(FN);
	print "microcode steps " numstep;

}
