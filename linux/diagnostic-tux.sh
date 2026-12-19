#!/bin/bash
# Diagnostic Tux Droid : copiez tout ce qui s'affiche si vous demandez de l'aide.
# Ce script ne change rien : il se contente de regarder.
ICI="$(cd "$(dirname "$0")" && pwd)"
SCAYTUX="$(dirname "$ICI")"
t() { echo; echo "===== $1"; }

t "Système"
grep PRETTY_NAME /etc/os-release; uname -r; id

t "Poisson USB (attendu : 03eb:ff07)"
lsusb | grep -i 03eb || echo "POISSON NON DÉTECTÉ : rebranchez-le, essayez un autre port USB."

t "Accès HID (hidraw) du poisson"
trouve=0
for h in /sys/class/hidraw/hidraw*; do
    [ -e "$h" ] || continue
    if grep -qi "03EB.*FF07" "$h/device/uevent" 2>/dev/null; then
        d=/dev/$(basename "$h"); ls -l "$d"; getfacl -p "$d" 2>/dev/null | grep user
        [ -r "$d" ] && [ -w "$d" ] && echo "-> lecture/écriture OK" || echo "-> PAS D'ACCÈS : relancez installer-linux.sh, puis rebranchez le poisson"
        trouve=1
    fi
done
[ $trouve = 1 ] || echo "Aucun hidraw pour le poisson."
ls -l /etc/udev/rules.d/*tux* 2>/dev/null

t "Cartes son ALSA"
aplay -l 2>/dev/null | grep -i -A0 tux || echo "Pas de carte TuxDroid."

t "Sorties PipeWire/PulseAudio"
pactl list short sinks 2>/dev/null || echo "pactl indisponible"
echo "Sortie par défaut : $(pactl get-default-sink 2>/dev/null)"

t "Java / ScayTux"
java -version 2>&1 | head -1
ls -l "$SCAYTUX/target/ScayTux.jar" 2>/dev/null || echo "ScayTux.jar absent : lancez installer-linux.sh"

t "Voix"
ls "$HOME/.local/share/tux-droid/voix" 2>/dev/null
[ -x "$HOME/.local/share/tux-droid/piper/bin/piper" ] && echo "Piper : OK" || echo "Piper : absent"
command -v pico2wave espeak-ng 2>/dev/null

t "Essai de connexion à Tux (ScayTux --list)"
if [ -f "$SCAYTUX/target/ScayTux.jar" ]; then
    (cd "$SCAYTUX" && timeout 20 java -jar target/ScayTux.jar --list 2>&1 | tail -15)
fi

t "Fin du diagnostic"
