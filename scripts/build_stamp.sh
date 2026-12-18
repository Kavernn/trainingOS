#!/bin/bash
# Phase de build « Build stamp » : écrit dans l'app « <hash court>[+] · <date heure> » du commit compilé.
# « + » = fichier suivi modifié (les fichiers non suivis ne comptent pas). Git illisible → aucun fichier :
# l'app affiche « build inconnu », jamais une ancienne valeur.
# Bac à sable actif : git doit lire .git ET les fichiers suivis, d'où $(SRCROOT) dans les entrées de la phase.
# usage : build_stamp.sh <dépôt> <BuildStamp.plist>
set -eu
repo="$1"; out="$2"
rm -f "$out"
commit=$(TZ=America/Montreal git -C "$repo" log -1 --abbrev=8 --date=format-local:'%Y-%m-%d %H:%M' --format='%h|%cd' 2>/dev/null) || commit=""
dirty=0; git --no-optional-locks -C "$repo" diff --quiet HEAD 2>/dev/null || dirty=$?
if [ -z "$commit" ] || [ "$dirty" -gt 1 ]; then
  echo "warning: commit illisible, ligne de build absente des Paramètres"
  exit 0
fi
[ "$dirty" = 0 ] && plus="" || plus="+"
plutil -create xml1 "$out"
plutil -insert build -string "${commit%%|*}${plus} · ${commit#*|}" "$out"
