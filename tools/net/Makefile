# The DEUNA's network cable, for MiSTer's Linux (decvax_net.c).
#
#   make            decvax_net, for the MiSTer: ARM, with its library inside
#   make zip        dec_vax_net.zip, what goes onto the SD card
#   make host       decvax_net.host, for this PC (tests/net/run.py makes its
#                   own)
#
# On Debian or Ubuntu: apt install gcc-arm-linux-gnueabihf zip

CROSS   ?= arm-linux-gnueabihf-
CFLAGS  ?= -O2 -Wall -Wextra
SD      := Scripts/.config/dec_vax

decvax_net: decvax_net.c
	$(CROSS)gcc $(CFLAGS) -static -s -o $@ $<

decvax_net.host: decvax_net.c
	$(CC) $(CFLAGS) -o $@ $<

host: decvax_net.host

zip: dec_vax_net.zip

dec_vax_net.zip: decvax_net $(wildcard sdcard/Scripts/*.sh)
	rm -rf sdtree $@
	mkdir -p sdtree/$(SD)
	cp sdcard/Scripts/*.sh sdtree/Scripts
	cp decvax_net sdtree/$(SD)
	cd sdtree && zip -q -r ../$@ Scripts
	rm -rf sdtree

clean:
	rm -rf decvax_net decvax_net.host dec_vax_net.zip sdtree

.PHONY: host zip clean
