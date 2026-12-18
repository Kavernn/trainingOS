#!/bin/bash
# Phase de build « Build stamp » : écrit dans l'app « <hash court>[+] · <date heure> » du commit compilé.
# « + » = arbre modifié (fichiers non suivis compris). Git illisible → aucun fichier : l'app affiche
# « build inconnu », jamais une ancienne valeur.
# usage : build_stamp.sh <dépôt> <BuildStamp.plist>
set -eu
repo="$1"; out="$2"
rm -f "$out"
if ! commit=$(TZ=America/Montreal git -C "$repo" log -1 --abbrev=8 --date=format-local:'%Y-%m-%d %H:%M' --format='%h|%cd' 2>/dev/null) \
  || ! changes=$(git --no-optional-locks -C "$repo" status --porcelain 2>/dev/null); then
  echo "warning: commit illisible, ligne de build absente des Paramètres"
  exit 0
fi
plutil -create xml1 "$out"
plutil -insert build -string "${commit%%|*}${changes:++} · ${commit#*|}" "$out"
