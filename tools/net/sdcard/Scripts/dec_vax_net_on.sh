#!/bin/bash
#
# The network of the dec_vax core's DEUNA: on, now and every time the MiSTer
# starts. The program waits until the core runs with its DEUNA on (OSD), and
# carries its frames to and from the network the OSD chooses, eth0 unless one
# changes it. dec_vax_net_off.sh undoes this.
#
# https://github.com/Maverick-Shark/dec_vax, README_MiSTer.md, "Ethernet"

FAT=/media/fat
PROG=$FAT/Scripts/.config/dec_vax/decvax_net
START=$FAT/linux/user-startup.sh

if [ ! -f $PROG ]; then
	echo "There is no $PROG:"
	echo "copy the whole Scripts folder of dec_vax_net.zip to the SD card."
	exit 1
fi

if ! grep -qs decvax_net $START; then
	[ -s $START ] || echo '#!/bin/sh' > $START
	[ -z "$(tail -c 1 $START)" ] || echo >> $START	# (a last line without its end)
	cat >> $START << END

# dec_vax: the network of its DEUNA
[ "\$1" = start ] && [ -f $PROG ] && $PROG -b
END
fi

$PROG -b
sleep 2
cat /tmp/decvax_net.log
echo
echo "The VAX's network is on, and will be when the MiSTer starts again."
echo "In the core's OSD: DEUNA On. What it does: /tmp/decvax_net.log"
