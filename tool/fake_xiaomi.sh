#!/system/bin/sh
# For the tv-preview emulator only: plays the part of a Xiaomi TV's picture service for the Night light tests. The five
# settings always show the values of the picture mode in picture_mode; each mode keeps its own temperature, the gains
# of its presets and those under "User" (temperature 0), in /data/local/tmp/fake-xiaomi.
#   sh fake_xiaomi.sh init    writes the two modes the real TV showed (9: Home and video, 15: HDR) and one more (4), and shows mode 9
#   sh fake_xiaomi.sh run     follows picture_mode and the values written, until the folder is gone
#   sh fake_xiaomi.sh show    prints every mode as it is kept
#   sh fake_xiaomi.sh end     removes the settings and the folder
D=/data/local/tmp/fake-xiaomi
g() { settings get global "$1"; }
p() { settings put global "$1" "$2"; }
gains() { echo "$(g picture_red_gain) $(g picture_green_gain) $(g picture_blue_gain)"; }
load() { set -- $(cat "$D/$1.$2"); p picture_red_gain $1; p picture_green_gain $2; p picture_blue_gain $3; }
case "$1" in
  init)
    rm -rf $D; mkdir -p $D
    for m in 15 9 4; do echo "1024 1010 1100" > $D/$m.0; echo "1024 1000 1200" > $D/$m.1; echo "1024 1024 1024" > $D/$m.2; echo "1024 977 816" > $D/$m.3; done
    echo 2 > $D/15.temp; echo 3 > $D/9.temp; echo 2 > $D/4.temp
    p picture_mode 9; p picture_color_temperature 3; load 9 3; echo 9 > $D/now ;;
  run)
    while [ -d $D ]; do
      now=$(cat $D/now); m=$(g picture_mode)
      if [ "$m" != "$now" ] && [ -f "$D/$m.temp" ]; then
        t=$(cat $D/$m.temp); p picture_color_temperature $t; load $m $t; echo $m > $D/now
      else
        t=$(g picture_color_temperature); k=$(cat $D/$now.temp)
        case "$t" in [0-3]) ;; *) sleep 0.2; continue ;; esac   # Android is going down: that is an error, not a temperature
        if [ "$t" != "$k" ]; then load $now $t; echo $t > $D/$now.temp
        else v=$(gains); [ "$(g picture_mode)" = "$now" ] && [ "$(g picture_color_temperature)" = "$k" ] && case "$v" in *[!0-9\ ]*|\ *|*\ |*\ \ *) ;; *) echo "$v" > $D/$now.$k ;; esac; fi
      fi
      sleep 0.2
    done ;;
  show) for m in 15 9 4; do echo "$m: $(cat $D/$m.temp) | $(cat $D/$m.0) | $(cat $D/$m.1) | $(cat $D/$m.2) | $(cat $D/$m.3)"; done ;;
  end) rm -rf $D; for k in picture_mode picture_color_temperature picture_red_gain picture_green_gain picture_blue_gain; do settings delete global $k; done ;;
esac
