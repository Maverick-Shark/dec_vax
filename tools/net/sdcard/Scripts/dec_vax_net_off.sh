#!/bin/bash
#
# The network of the dec_vax core's DEUNA: off, and no more when the MiSTer
# starts (dec_vax_net_on.sh).

FAT=/media/fat
PROG=$FAT/Scripts/.config/dec_vax/decvax_net
START=$FAT/linux/user-startup.sh

[ -f $PROG ] && $PROG -k
if grep -qs decvax_net $START; then
	# its two lines, and the empty one in front of them
	sed -i -e '/^$/{N;/\n# dec_vax: the network of its DEUNA/d}' \
		-e '/^# dec_vax: the network of its DEUNA/d' -e '/decvax_net/d' $START
fi
echo "The VAX's network is off."
