#!/bin/bash
# ============================================================
#  Tux Droid Revival : installation sous Debian 13 / Emmabuntüs
#  À lancer une fois, dans un terminal :   bash linux/installer-linux.sh
#
#  Ce script :
#   1. installe Java, Maven, Python/Tk et les outils son (dépôts Debian) ;
#   2. donne à votre compte le droit d'utiliser le poisson USB (03eb:ff07) ;
#   3. construit ScayTux (target/ScayTux.jar) ;
#   4. installe une voix française naturelle (Piper), hors ligne ;
#   5. crée les raccourcis « Tux Droid » dans le menu et sur le bureau.
#
#  IMPORTANT : ce script ne met JAMAIS à jour le firmware de Tux ni du poisson,
#  et n'installe aucun logiciel Kysoh/TuxBox capable de le faire.
# ============================================================

set -u
VERT='\033[0;32m'; JAUNE='\033[1;33m'; ROUGE='\033[0;31m'; NC='\033[0m'
etape() { echo -e "\n${JAUNE}== $1${NC}"; }
ok()    { echo -e "${VERT}[OK]${NC} $1"; }
pb()    { echo -e "${ROUGE}[PROBLÈME]${NC} $1"; }

ICI="$(cd "$(dirname "$0")" && pwd)"
SCAYTUX="$(dirname "$ICI")"
DONNEES="$HOME/.local/share/tux-droid"

if [ ! -f "$SCAYTUX/pom.xml" ]; then
    pb "Le dossier linux/ doit être placé DANS le dossier ScayTux (à côté de pom.xml)."
    exit 1
fi
if [ "$(id -u)" = "0" ]; then
    pb "Lancez ce script avec votre compte habituel, pas avec sudo (il demandera le mot de passe quand il le faut)."
    exit 1
fi
echo "Dossier ScayTux : $SCAYTUX"

# ------------------------------------------------------------
etape "1/5  Logiciels nécessaires (dépôts Debian)"
PAQUETS="default-jdk maven python3 python3-tk python3-venv pulseaudio-utils alsa-utils mpv ffmpeg espeak-ng curl usbutils fonts-noto-color-emoji"
echo "Paquets : $PAQUETS"
sudo apt-get update && sudo apt-get install -y $PAQUETS || { pb "L'installation des paquets a échoué."; exit 1; }
ok "Logiciels installés"

if ! command -v chromium >/dev/null 2>&1 && ! command -v google-chrome >/dev/null 2>&1; then
    echo
    echo "Le studio d'Attitunes pilote Tux depuis le navigateur (WebHID)."
    echo "Firefox ne sait pas le faire : il faut Chromium (environ 300 Mo)."
    read -r -p "Installer Chromium maintenant ? [O/n] " rep
    if [[ ! "$rep" =~ ^[Nn]$ ]]; then
        sudo apt-get install -y chromium && ok "Chromium installé"
    fi
fi

# ------------------------------------------------------------
etape "2/5  Droit d'accès au poisson USB"
REGLE=/etc/udev/rules.d/60-tuxdroid.rules
sudo tee "$REGLE" >/dev/null <<'EOF'
# Tux Droid : dongle « poisson » (Atmel 03eb:ff07)
# accès pour l'utilisateur connecté (uaccess) et pour le groupe plugdev
SUBSYSTEM=="usb", ATTR{idVendor}=="03eb", ATTR{idProduct}=="ff07", MODE="0660", GROUP="plugdev", TAG+="uaccess"
KERNEL=="hidraw*", SUBSYSTEM=="hidraw", ATTRS{idVendor}=="03eb", ATTRS{idProduct}=="ff07", MODE="0660", GROUP="plugdev", TAG+="uaccess"
EOF
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=usb --subsystem-match=hidraw
if ! id -nG "$USER" | grep -qw plugdev; then
    sudo usermod -aG plugdev "$USER"
    echo "Votre compte a été ajouté au groupe plugdev (effectif à la prochaine connexion)."
fi
ok "Règle installée : $REGLE"
echo "Conseil : débranchez puis rebranchez le poisson maintenant."

# ------------------------------------------------------------
etape "3/5  Construction de ScayTux"
cd "$SCAYTUX" || exit 1
if [ -f target/ScayTux.jar ] && [ "${1:-}" != "--reconstruire" ]; then
    ok "target/ScayTux.jar existe déjà (relancez avec --reconstruire pour le refaire)"
else
    rm -rf target
    echo "Maven télécharge ses bibliothèques la première fois : quelques minutes..."
    if mvn -q package -DskipTests; then
        ok "ScayTux construit : target/ScayTux.jar"
    else
        pb "La construction a échoué. Pour voir le détail : cd \"$SCAYTUX\" && mvn package -DskipTests"
        exit 1
    fi
fi

# ------------------------------------------------------------
etape "4/5  Voix française (Piper, hors ligne)"
mkdir -p "$DONNEES/voix"
if [ ! -x "$DONNEES/piper/bin/piper" ]; then
    python3 -m venv "$DONNEES/piper" && "$DONNEES/piper/bin/pip" install --upgrade pip piper-tts \
        && ok "Piper installé" || pb "Piper n'a pas pu être installé : la télécommande utilisera eSpeak."
else
    ok "Piper déjà installé"
fi
# Voix : siwis (femme, la plus proche d'Hortense) et tom (homme)
URL=https://huggingface.co/rhasspy/piper-voices/resolve/main/fr/fr_FR
for v in "siwis/medium/fr_FR-siwis-medium" "tom/medium/fr_FR-tom-medium"; do
    nom=$(basename "$v")
    if [ ! -f "$DONNEES/voix/$nom.onnx" ]; then
        echo "Téléchargement de la voix $nom..."
        curl -fL -o "$DONNEES/voix/$nom.onnx" "$URL/$v.onnx" \
          && curl -fL -o "$DONNEES/voix/$nom.onnx.json" "$URL/$v.onnx.json" \
          && ok "Voix $nom" || { pb "Voix $nom non téléchargée"; rm -f "$DONNEES/voix/$nom.onnx"*; }
    fi
done
if [ -x "$DONNEES/piper/bin/piper" ] && [ -f "$DONNEES/voix/fr_FR-siwis-medium.onnx" ]; then
    echo "Bonjour, je suis Tux." | "$DONNEES/piper/bin/piper" -m "$DONNEES/voix/fr_FR-siwis-medium.onnx" \
        -f /tmp/tux-essai-voix.wav >/dev/null 2>&1 && ok "Essai de voix réussi" || pb "L'essai de Piper a échoué"
fi

# ------------------------------------------------------------
etape "5/5  Raccourcis"
chmod +x "$ICI"/*.sh "$ICI/tux-commande.py"
APPS="$HOME/.local/share/applications"
mkdir -p "$APPS"
cat > "$APPS/tux-droid.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Tux Droid
Comment=Télécommande du robot Tux Droid
Exec=bash "$ICI/lancer-tux.sh"
Icon=applications-games
Terminal=false
Categories=Utility;
EOF
cat > "$APPS/tux-droid-studio.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Tux Droid Studio
Comment=Éditeur de chorégraphies (Attitunes) pour Tux Droid
Exec=bash "$ICI/lancer-studio.sh"
Icon=applications-multimedia
Terminal=false
Categories=AudioVideo;
EOF
cat > "$APPS/tux-droid-attitune-studio.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Attitune Studio
Comment=Créer des chorégraphies pour Tux Droid (musique incluse dans le .att)
Exec=bash "$ICI/lancer-attitune-studio.sh"
Icon=applications-multimedia
Terminal=false
Categories=AudioVideo;
EOF
BUREAU="$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Bureau")"
if [ -d "$BUREAU" ]; then
    for f in tux-droid.desktop tux-droid-studio.desktop tux-droid-attitune-studio.desktop; do
        cp "$APPS/$f" "$BUREAU/$f"; chmod +x "$BUREAU/$f"
        gio set "$BUREAU/$f" metadata::trusted true 2>/dev/null || true
    done
    ok "Raccourcis créés dans le menu et sur le bureau"
else
    ok "Raccourcis créés dans le menu"
fi

echo
echo -e "${VERT}Installation terminée.${NC}"
echo "1. Allumez Tux, branchez le poisson, attendez que ses yeux soient fixes."
echo "2. Double-cliquez sur « Tux Droid » (bureau ou menu)."
echo "En cas de souci : bash \"$ICI/diagnostic-tux.sh\""
