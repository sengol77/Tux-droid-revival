#!/bin/bash
# Ouvre le studio d'Attitunes dans Chromium (Firefox ne gère pas WebHID).
ICI="$(cd "$(dirname "$0")" && pwd)"
STUDIO="$(dirname "$ICI")/studio/tux-attitunes-studio.html"
if [ ! -f "$STUDIO" ]; then
    notify-send "Tux Droid" "Studio introuvable : $STUDIO" 2>/dev/null || echo "Studio introuvable : $STUDIO"
    exit 1
fi
for nav in chromium chromium-browser google-chrome; do
    if command -v "$nav" >/dev/null 2>&1; then
        exec "$nav" --app="file://$STUDIO" >/dev/null 2>&1
    fi
done
notify-send "Tux Droid" "Chromium n'est pas installé : sudo apt install chromium" 2>/dev/null
xdg-open "$STUDIO"
