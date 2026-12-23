#!/usr/bin/env bash
# Generate random AmneziaWG 2.0 obfuscation parameters.
# Usage: ./awg-gen.sh               -> print values
#        ./awg-gen.sh params.txt    -> also save them to params.txt
#        ./awg-gen.sh -r [file]     -> use H1-H4 ranges (2.0 feature)
#
# Paste the output into the [Interface] section of BOTH the server
# and client configs. S1-S4 and H1-H4 must match on both sides.

set -euo pipefail

command -v shuf >/dev/null || { echo "shuf not found (install coreutils)"; exit 1; }

RANGES=0
if [ "${1:-}" = "-r" ]; then RANGES=1; shift; fi

# Junk packets (sender-side only, don't need to match). Jmax must be < 1280.
JC=$(shuf -i 4-12 -n1)
JMIN=$(shuf -i 40-100 -n1)
JMAX=$(shuf -i $((JMIN + 200))-1279 -n1)

# Handshake padding. Padded sizes of init (148), response (92) and
# cookie (64) packets must all differ, or they become a fingerprint.
while :; do
    S1=$(shuf -i 15-150 -n1)
    S2=$(shuf -i 15-150 -n1)
    S3=$(shuf -i 15-150 -n1)
    a=$((148 + S1)); b=$((92 + S2)); c=$((64 + S3))
    [ "$a" -ne "$b" ] && [ "$a" -ne "$c" ] && [ "$b" -ne "$c" ] && break
done
S4=$(shuf -i 0-32 -n1)   # data packet padding, max 32

# Custom headers, all unique
if [ "$RANGES" -eq 1 ]; then
    # 8 unique sorted numbers -> 4 non-overlapping ranges, in random order
    mapfile -t N < <(shuf -i 5-2147483647 -n8 | sort -n)
    mapfile -t ORDER < <(shuf -i 0-3)
    for i in 0 1 2 3; do
        R[${ORDER[$i]}]="${N[$((i * 2))]}-${N[$((i * 2 + 1))]}"
    done
    H1=${R[0]} H2=${R[1]} H3=${R[2]} H4=${R[3]}
else
    mapfile -t H < <(shuf -i 5-2147483647 -n4)
    H1=${H[0]} H2=${H[1]} H3=${H[2]} H4=${H[3]}
fi

OUTPUT="Jc = $JC
Jmin = $JMIN
Jmax = $JMAX
S1 = $S1
S2 = $S2
S3 = $S3
S4 = $S4
H1 = $H1
H2 = $H2
H3 = $H3
H4 = $H4"

# Suggested MTU. WireGuard's default 1420 assumes a 1500-byte link;
# S4 padding is added to every data packet, so subtract it.
# 1280 is the floor (IPv6 minimum) and works on almost any mobile network.
MTU_STD=$((1420 - S4))
MTU_MOBILE=1280

MTU_NOTE="# MTU differs per device, add ONE of these to each [Interface]:
# MTU = $MTU_STD    # server, home/wired/Wi-Fi clients
# MTU = $MTU_MOBILE    # phones on mobile data, or if some sites stall"

echo "$OUTPUT"
echo
echo "$MTU_NOTE"

if [ $# -ge 1 ]; then
    printf '%s\n\n%s\n' "$OUTPUT" "$MTU_NOTE" > "$1"
    chmod 600 "$1"
    echo
    echo "Saved to $1"
fi
