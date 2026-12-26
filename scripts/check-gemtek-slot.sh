#!/usr/bin/env bash
# Verify the board inside U-Boot as well as the outer slot identification.
set -euo pipefail
board=${1:?board}
build=${2:?U-Boot build directory}
slot=${3:?standard slot}
dtb="$build/u-boot.dtb"
parts=/soc/spi@1fa10000/nand@0/partitions
case "$board" in
  xr1710g) primary=econet,xr1710g ;;
  w1700k|w1701k) primary=gemtek,$board ;;
  *) exit 2 ;;
esac
compatible=$(fdtget "$dtb" / compatible)
test "${compatible%% *}" = "$primary"
test "$(fdtget "$dtb" /soc/watchdog@1fbf0100 compatible)" = airoha,en7581-wdt
test "$(fdtget -l "$dtb" "$parts" | wc -l)" -eq 6
while read -r node name offset size; do
  test "$(fdtget "$dtb" "$parts/$node" label)" = "$name"
  test "$(fdtget -t x "$dtb" "$parts/$node" reg)" = "$offset $size"
done <<'PARTITIONS'
partition@0 bootloader 0 200000
partition@200000 uenv 200000 200000
partition@400000 dsd 400000 200000
partition@600000 chainloader 600000 100000
partition@700000 system 700000 1b700000
reserved_bmt@1be00000 reserved_bmt 1be00000 4200000
PARTITIONS
for vol in fit factory; do
  test "$(fdtget "$dtb" "$parts/partition@700000/volumes/ubi-volume-$vol" volname)" = "$vol"
done
grep -Fxq CONFIG_WDT_AIROHA=y "$build/.config"
if [ "$board" = w1701k ]; then
  # Both jacks have PHY LEDs. Never claim the status GPIOs for link LEDs.
  grep -Fxq CONFIG_PHY_AIROHA_EN8811=y "$build/.config"
  props=$(fdtget -p "$dtb" /)
  leds=$(fdtget -l "$dtb" /leds)
  if grep -Eq '^recovery-(green|yellow)-led-gpios$' <<< "$props" ||
     grep -q '^led-lan' <<< "$leds"; then
    echo "unexpected switch LED GPIOs on W1701K" >&2
    exit 1
  fi
else
  for phy in 5 8; do
    test "$(fdtget -t u "$dtb" "/mdio-bus/ethernet-phy@$phy" reg)" = "$phy"
  done
  for color in green yellow; do
    read -r chip a low chip2 b low2 < <(fdtget -t u "$dtb" / "recovery-$color-led-gpios")
    test "$chip $low $low2" = "$chip2 1 1"
    test "$(fdtget -t u "$dtb" "/leds/led-lan1-$color" gpios)" = "$chip $a 1"
    test "$(fdtget -t u "$dtb" "/leds/led-lan2-$color" gpios)" = "$chip $b 1"
    case "$board-$color" in
      w1700k-green) test "$a $b" = '9 27' ;;
      w1700k-yellow) test "$a $b" = '10 28' ;;
      xr1710g-green) test "$a $b" = '43 44' ;;
      xr1710g-yellow) test "$a $b" = '33 34' ;;
    esac
  done
fi
if [ "$board" = w1700k ]; then
  test "$(fdtget "$dtb" / model)" = 'Gemtek W1700K'
  grep -Fxq CONFIG_XR1710G_REQUIRE_UBI_HEADER=y "$build/.config"
  grep -aFq 'no verified UBI header' "$build/u-boot.bin"
else
  grep -Fxq '# CONFIG_XR1710G_REQUIRE_UBI_HEADER is not set' "$build/.config"
fi
fit=$(mktemp "$build/slot.XXXXXXXX")
trap 'rm -f "$fit" "$fit.payload"' EXIT
tail -c +$((0x2100 + 1)) "$slot" > "$fit"
test "$(fdtget "$fit" / dictxiong,slot-board)" = "$board"
test "$(fdtget "$fit" /configurations/config@1 loadables)" = uboot@1
"$build/tools/dumpimage" -T flat_dt -p 2 -o "$fit.payload" "$fit"
cmp "$fit.payload" "$build/u-boot.bin"
echo "$board slot, board DTB and NAND layout OK"
