# What the MiSTer's Linux does for the core: decvax_net, the DEUNA's network
# cable, and decvax_tty, the terminals on the DZ11's lines.
#
#   make            both, for the MiSTer: ARM, with their library inside
#   make zip        dec_vax_net.zip, what goes onto the SD card
#   make host       decvax_net.host and decvax_tty.host, for this PC
#                   (tests/net makes its own)
#
# On Debian or Ubuntu: apt install gcc-arm-linux-gnueabihf zip

CROSS   ?= arm-linux-gnueabihf-
CFLAGS  ?= -O2 -Wall -Wextra
SD      := Scripts/.config/dec_vax
PROGS   := decvax_net decvax_tty

all: $(PROGS)

$(PROGS): %: %.c
	$(CROSS)gcc $(CFLAGS) -static -s -o $@ $<

%.host: %.c
	$(CC) $(CFLAGS) -o $@ $<

host: $(PROGS:%=%.host)

zip: dec_vax_net.zip

dec_vax_net.zip: $(PROGS) $(wildcard sdcard/Scripts/*.sh)
	rm -rf sdtree $@
	mkdir -p sdtree/$(SD)
	cp sdcard/Scripts/*.sh sdtree/Scripts
	cp $(PROGS) sdtree/$(SD)
	cd sdtree && zip -q -r ../$@ Scripts
	rm -rf sdtree

clean:
	rm -rf $(PROGS) $(PROGS:%=%.host) dec_vax_net.zip sdtree

.PHONY: all host zip clean
