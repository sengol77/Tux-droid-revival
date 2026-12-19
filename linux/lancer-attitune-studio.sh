#!/bin/bash
# Ouvre le nouvel « Attitune Studio » (fond sombre, musique incluse dans le .att).
# Il fait bouger Tux en passant par la télécommande ouverte : il fonctionne donc aussi dans Firefox.
ICI="$(cd "$(dirname "$0")" && pwd)"
STUDIO="$(dirname "$ICI")/studio/attitune-studio.html"
if [ ! -f "$STUDIO" ]; then
    notify-send "Tux Droid" "Attitune Studio introuvable : $STUDIO" 2>/dev/null || echo "Introuvable : $STUDIO"
    exit 1
fi
for nav in chromium chromium-browser google-chrome; do
    if command -v "$nav" >/dev/null 2>&1; then
        exec "$nav" --app="file://$STUDIO" >/dev/null 2>&1
    fi
done
exec xdg-open "$STUDIO"
