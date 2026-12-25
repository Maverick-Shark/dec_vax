# Verilator simulation of the MiSTer port (run from the project root:
#   make -C sim   then   sim/obj/Vtb_top software/hello.bin 0 "1000P~"   )
MISTER = vax_uart.v vax_kbd.v vt_font.v vt_term.v vax_msg.v vax_selftest.v \
         vax_sdram.v vax_cache.v vax_sbi.v vax_uba.v vax_dz11.v vax_deuna.v vax_ethmb.v vax_dzmb.v vax_ddrarb.v vax_mba.v vax_rp07.v vax_tm78.v vax_io.v vax_stx.v \
         vax_toy.v t11.v vax_uda.v vax_csl.v vax_core.v vax_system.v
RVAX = div.v ucode.v intrpt.v intclk.v constx.v consrx.v cons86.v console.v mmu.v \
       argdecode.v alu.v vcache.v decunit.v fpunit.v cmdecode.v cpu.v
SRC = $(addprefix ../rtl/,$(RVAX)) $(addprefix ../rtl/mister/,$(MISTER)) sdram_model.v tb_top.v

UDAFW = $(addprefix ../rtl/mister/,udafw_lo.hex udafw_hi.hex)

obj/Vtb_top: $(SRC) tb.cpp hpsdisk.h hpsddr.h ethpeer.h
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 --public-flat-rw -I../rtl --top-module tb_top \
	  -Mdir obj $(SRC) tb.cpp -CFLAGS "-O1 -w" -o Vtb_top

# the same, optimized harder: for long runs (the Diagnostic Supervisor and
# EVKAE, tests/evkae/run_sim.sh)
obj_fast/Vtb_top: $(SRC) tb.cpp hpsdisk.h hpsddr.h ethpeer.h
	verilator --cc --exe --build -j 4 -O3 --x-assign fast --x-initial fast \
	  -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 \
	  --public-flat-rw -I../rtl --top-module tb_top -Mdir obj_fast $(SRC) tb.cpp \
	  -CFLAGS "-O2 -w" -o Vtb_top

fast: obj_fast/Vtb_top

# the same with checkpoints (--savable): "!Cfile" in SESSION writes one,
# RESTORE=file starts from it (tb.cpp, save_state); for runs of hours, the
# operating systems
obj_save/Vtb_top: $(SRC) tb.cpp hpsdisk.h hpsddr.h ethpeer.h
	verilator --cc --exe --build -j 4 -O3 --x-assign fast --x-initial fast --savable \
	  -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 \
	  --public-flat-rw -I../rtl --top-module tb_top -Mdir obj_save $(SRC) tb.cpp \
	  -CFLAGS "-O2 -w -DSAVABLE" -o Vtb_top

save: obj_save/Vtb_top

# CPU-level test bench (cpu, vcache, mmu, plain memory) for tests/mmu
CPUTB = $(addprefix ../rtl/,$(RVAX)) ../rtl/mister/vax_sbi.v ../rtl/mister/vax_uba.v \
        ../rtl/mister/vax_dz11.v ../rtl/mister/vax_deuna.v ../rtl/mister/t11.v ../rtl/mister/vax_uda.v ../rtl/mister/vax_mba.v \
        ../rtl/mister/vax_rp07.v ../rtl/mister/vax_tm78.v ../rtl/mister/vax_io.v ../rtl/mister/vax_stx.v cpu_tb/ubdev.v \
        cpu_tb/echo_station.v cpu_tb/dz_cables.v \
        cpu_tb/tb_cpu.v

cputb: obj_cpu/Vtb_cpu

obj_cpu/Vtb_cpu: $(CPUTB) cpu_tb/tb_cpu.cpp hpsdisk.h
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  -DMISTER -DCLKPERBIT=16 --public-flat-rw -I../rtl --top-module tb_cpu \
	  -Mdir obj_cpu $(CPUTB) cpu_tb/tb_cpu.cpp -CFLAGS "-O1 -w" -o Vtb_cpu

unit: obj_unit/Vunit_top

# the 8600's console: its processor against a model of the DCT11
# (sim/obj_t11/Vt11 [seed] [programs]), and the whole module with a console
# pack (sim/obj_csl/Vcsl PACK, from the project's root; tests/console/run.py)
t11: obj_t11/Vt11

obj_t11/Vt11: ../rtl/mister/t11.v t11_tb.cpp
	verilator --cc --exe --build -j 4 -O3 -Wno-fatal --public-flat-rw \
	  --top-module t11 -Mdir obj_t11 ../rtl/mister/t11.v t11_tb.cpp \
	  -CFLAGS "-O2 -w" -o Vt11

csl: obj_csl/Vcsl

obj_csl/Vcsl: ../rtl/mister/vax_csl.v ../rtl/mister/t11.v csl_tb.cpp
	verilator --cc --exe --build -j 4 -O3 --x-assign fast --x-initial fast \
	  -Wno-fatal -DMISTER --public-flat-rw --top-module vax_csl --prefix Vcsl \
	  -GCLK_HZ=5000000 -Mdir obj_csl ../rtl/mister/vax_csl.v ../rtl/mister/t11.v \
	  csl_tb.cpp -CFLAGS "-O2 -w" -o Vcsl

# the DEUNA and its mailbox in the HPS's DDR3, with random frames
# (sim/obj_net/Vnet_top [seed] [rounds])
net: obj_net/Vnet_top

obj_net/Vnet_top: ../rtl/mister/vax_deuna.v ../rtl/mister/vax_ethmb.v net_top.v net_tb.cpp hpsddr.h ethpeer.h
	verilator --cc --exe --build -j 4 -O3 --x-assign unique --x-initial unique \
	  -Wno-fatal -Wno-WIDTH --public-flat-rw --top-module net_top -Mdir obj_net \
	  ../rtl/mister/vax_deuna.v ../rtl/mister/vax_ethmb.v net_top.v net_tb.cpp \
	  -CFLAGS "-O2 -w -I.." -o Vnet_top

# the DZ11's lines 1-7 and their mailbox, with random characters
# (sim/obj_dz/Vdz_top [seed] [rounds])
dz: obj_dz/Vdz_top

obj_dz/Vdz_top: ../rtl/mister/vax_dz11.v ../rtl/mister/vax_dzmb.v ../rtl/mister/vax_ddrarb.v dz_top.v dz_tb.cpp hpsddr.h ethpeer.h
	verilator --cc --exe --build -j 4 -O3 --x-assign unique --x-initial unique \
	  -Wno-fatal -Wno-WIDTH --public-flat-rw --top-module dz_top -Mdir obj_dz \
	  ../rtl/mister/vax_dz11.v ../rtl/mister/vax_dzmb.v ../rtl/mister/vax_ddrarb.v \
	  dz_top.v dz_tb.cpp -CFLAGS "-O2 -w -I.." -o Vdz_top

# unit test of vax_toy.v (TODR from the RTC) against the C library
toytb: obj_toy/Vvax_toy

obj_toy/Vvax_toy: ../rtl/mister/vax_toy.v toy_tb/toy_tb.cpp
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH \
	  --top-module vax_toy -Mdir obj_toy ../rtl/mister/vax_toy.v toy_tb/toy_tb.cpp \
	  -CFLAGS "-O1 -w" -o Vvax_toy

# unit test of the decimal unit against a C model of its operations
dutb: obj_du/Vdecunit

obj_du/Vdecunit: ../rtl/decunit.v du_tb/du_tb.cpp
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  --top-module decunit -Mdir obj_du ../rtl/decunit.v du_tb/du_tb.cpp \
	  -CFLAGS "-O1 -w" -o Vdecunit

# unit test of the floating point unit against the exact model in
# fpu_tb/vaxfp.py:  make -C sim fputb && python3 sim/fpu_tb/vaxfp.py v.txt
# 20000 && sim/obj_fpu/Vfpunit v.txt
fputb: obj_fpu/Vfpunit

obj_fpu/Vfpunit: ../rtl/fpunit.v fpu_tb/fpu_tb.cpp
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  --top-module fpunit -Mdir obj_fpu ../rtl/fpunit.v fpu_tb/fpu_tb.cpp \
	  -CFLAGS "-O1 -w" -o Vfpunit

# the UDA50 with a host and four images at random (sim/obj_uda/Vvax_uda
# [first seed] [rounds] [-v], from the project's root)
uda: obj_uda/Vvax_uda

obj_uda/Vvax_uda: ../rtl/mister/vax_uda.v ../rtl/mister/t11.v uda_tb.cpp $(UDAFW)
	verilator --cc --exe --build -j 4 -O3 -Wno-fatal -Wno-WIDTH --public-flat-rw \
	  -DMISTER --top-module vax_uda -Mdir obj_uda ../rtl/mister/vax_uda.v \
	  ../rtl/mister/t11.v uda_tb.cpp -CFLAGS "-O2 -w" -o Vvax_uda

clean:
	rm -rf obj obj_unit obj_nc obj_e obj_l obj_cpu obj_fast obj_save obj_toy obj_du obj_dqma obj_fpu obj_cpux obj_x obj_cpuf obj_t11 obj_csl obj_net obj_dz obj_uda

UNIT = $(addprefix ../rtl/mister/,vt_font.v vt_term.v t11.v vax_uda.v vax_kbd.v) unit_top.v

obj_unit/Vunit_top: $(UNIT) unit_tb.cpp $(UDAFW)
	verilator --cc --exe --build -j 4 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  -DMISTER --public-flat-rw --top-module unit_top \
	  -Mdir obj_unit $(UNIT) unit_tb.cpp -o Vunit_top \
	  -CFLAGS "-O1 -w -DWRAPF=$$(python3 ../tools/mkudafw.py -s wrapf)"

# measurement build with the cache forced to always miss
obj_nc/Vtb_top: $(SRC) tb.cpp
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 -DCACHE_NOHIT --public-flat-rw \
	  -I../rtl --top-module tb_top -Mdir obj_nc $(SRC) tb.cpp -CFLAGS "-O1 -w" -o Vtb_top

nocache: obj_nc/Vtb_top

# builds that model read data arriving one SDRAM clock early or late
obj_e/Vtb_top: $(SRC) tb.cpp
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 --public-flat-rw -I../rtl \
	  --top-module tb_top -GCL_SKEW=-1 -Mdir obj_e $(SRC) tb.cpp -CFLAGS "-O1 -w" -o Vtb_top

obj_l/Vtb_top: $(SRC) tb.cpp
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 --public-flat-rw -I../rtl \
	  --top-module tb_top -GCL_SKEW=1 -Mdir obj_l $(SRC) tb.cpp -CFLAGS "-O1 -w" -o Vtb_top

skew: obj_e/Vtb_top obj_l/Vtb_top

# the same, with the SDRAM chip taking its byte masks from A11/A12 (the
# wiring of the 128 MB modules), optimised like obj_fast
obj_dqma/Vtb_top: $(SRC) tb.cpp
	verilator --cc --exe --build -j 4 -O3 --x-assign fast --x-initial fast \
	  -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 \
	  -DDQM_ON_A --public-flat-rw -I../rtl --top-module tb_top -Mdir obj_dqma \
	  $(SRC) tb.cpp -CFLAGS "-O2 -w" -o Vtb_top

dqma: obj_dqma/Vtb_top

# Power-up state. These builds start every register that has no initial
# value with random contents (and the all-ones or random choice is made when
# they run: +verilator+rand+reset+1 or +verilator+rand+reset+2 with
# +verilator+seed+n, after the other arguments), where the builds above
# start them at zero. Whatever processor initialization leaves undefined and
# the machine then depends on shows up as a failing test; on the board such
# a register is at the mercy of how Quartus implements it.
#   RTLBIN="sim/obj_cpux/Vtb_cpu" with tests/mmu/run.py (RTLARGS for the
#   plusargs), sim/obj_x/Vtb_top like sim/obj/Vtb_top.
obj_cpux/Vtb_cpu: $(CPUTB) cpu_tb/tb_cpu.cpp hpsdisk.h
	verilator --cc --exe --build -j 4 -O2 --x-initial unique --x-assign unique \
	  -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  -DMISTER -DCLKPERBIT=16 --public-flat-rw -I../rtl --top-module tb_cpu \
	  -Mdir obj_cpux $(CPUTB) cpu_tb/tb_cpu.cpp -CFLAGS "-O1 -w" -o Vtb_cpu

cputbx: obj_cpux/Vtb_cpu

# The CPU bench with the translation buffer's RAM as Quartus builds it: the
# altsyncram instance of rtl/mmu.v (TB_ALTSYNCRAM, which files.qip defines
# for Quartus) on a model of the megafunction, altsyncram_model.v. The tests
# must pass here as on obj_cpu (RTLBIN="sim/obj_cpuf/Vtb_cpu" with
# tests/mmu/run.py). It also takes a fault in that RAM: +TBFAULT=100+k
# (bit k of the word written stuck at 1) or +TBFAULT=200+k (stuck at 0),
# after the other arguments; tests/diag/tbfault.py runs mmudiag.bin with
# every fault and checks what the diagnostic says.
obj_cpuf/Vtb_cpu: $(CPUTB) altsyncram_model.v cpu_tb/tb_cpu.cpp hpsdisk.h
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD \
	  -DMISTER -DCLKPERBIT=16 -DTBFAULT -DTB_ALTSYNCRAM --public-flat-rw -I../rtl \
	  --top-module tb_cpu -Mdir obj_cpuf $(CPUTB) altsyncram_model.v \
	  cpu_tb/tb_cpu.cpp -CFLAGS "-O1 -w" -o Vtb_cpu

cputbf: obj_cpuf/Vtb_cpu

obj_x/Vtb_top: $(SRC) tb.cpp hpsdisk.h
	verilator --cc --exe --build -j 4 -O2 --x-initial unique --x-assign unique \
	  -Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 \
	  --public-flat-rw -I../rtl --top-module tb_top -Mdir obj_x $(SRC) tb.cpp \
	  -CFLAGS "-O1 -w" -o Vtb_top

sysx: obj_x/Vtb_top

# a strict second opinion on the Verilog: Icarus Verilog must compile it all
lint:
	iverilog -g2012 -o /dev/null -I../rtl -DMISTER -DCLKPERBIT=16 -DCACHEIDX=10 \
	  -s tb_top $(SRC)
	iverilog -g2012 -o /dev/null -I../rtl -DMISTER -s decunit ../rtl/decunit.v
	iverilog -g2012 -o /dev/null -I../rtl -DMISTER -s fpunit ../rtl/fpunit.v
