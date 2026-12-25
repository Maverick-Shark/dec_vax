#!/bin/bash
#
# The network of the dec_vax core's DEUNA and the terminals of its DZ11: on,
# now and every time the MiSTer starts. Two programs wait until the core
# runs. decvax_net carries the frames of the DEUNA (the OSD has to have it on)
# to and from the network the OSD chooses, eth0 unless one changes it;
# decvax_tty makes a terminal of the VAX of each telnet session to the
# MiSTer's port 8600. dec_vax_net_off.sh undoes this.
#
# https://github.com/Maverick-Shark/dec_vax, README_MiSTer.md, "Ethernet" and
# "More terminals"

FAT=/media/fat
DIR=$FAT/Scripts/.config/dec_vax
START=$FAT/linux/user-startup.sh
PROGS="decvax_net decvax_tty"

for p in $PROGS; do
	[ -f $DIR/$p ] && continue
	echo "There is no $DIR/$p:"
	echo "copy the whole Scripts folder of dec_vax_net.zip to the SD card."
	exit 1
done

if ! grep -qs decvax_tty $START; then
	# (an older one of these may have put the first program there alone)
	[ -f $START ] && sed -i -e '/^$/{N;/\n# dec_vax: the network of its DEUNA/d}' \
		-e '/^# dec_vax: the network of its DEUNA/d' -e '/decvax_net/d' $START
	[ -s $START ] || echo '#!/bin/sh' > $START
	[ -z "$(tail -c 1 $START)" ] || echo >> $START	# (a last line without its end)
	cat >> $START << END

# dec_vax: the network of its DEUNA, the terminals of its DZ11
[ "\$1" = start ] && [ -f $DIR/decvax_net ] && $DIR/decvax_net -b
[ "\$1" = start ] && [ -f $DIR/decvax_tty ] && $DIR/decvax_tty -b
END
fi

for p in $PROGS; do
	$DIR/$p -k > /dev/null		# (one of before)
	$DIR/$p -b
done
sleep 2
for p in $PROGS; do
	echo "$p:"
	cat /tmp/$p.log
	echo
done
echo "The VAX's network and terminals are on, and will be when the MiSTer"
echo "starts again. In the core's OSD: DEUNA On, for the network. Terminals:"
echo "telnet (PuTTY) to this MiSTer, port 8600."
