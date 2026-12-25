#!/bin/bash
#
# The network of the dec_vax core's DEUNA and the terminals of its DZ11: off,
# and no more when the MiSTer starts (dec_vax_net_on.sh).

FAT=/media/fat
DIR=$FAT/Scripts/.config/dec_vax
START=$FAT/linux/user-startup.sh

for p in decvax_net decvax_tty; do
	[ -f $DIR/$p ] && $DIR/$p -k
done
if grep -qs "decvax_net\|decvax_tty" $START; then
	# its lines, and the empty one in front of them
	sed -i -e '/^$/{N;/\n# dec_vax: the network of its DEUNA/d}' \
		-e '/^# dec_vax: the network of its DEUNA/d' \
		-e '/decvax_net/d' -e '/decvax_tty/d' $START
fi
echo "The VAX's network and terminals are off."
