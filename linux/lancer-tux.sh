#!/bin/bash
# Ouvre la télécommande de Tux Droid.
ICI="$(cd "$(dirname "$0")" && pwd)"
exec python3 "$ICI/tux-commande.py" "$@" 2>>"/tmp/tux-commande-$USER.log"
