"""Galerie de thèmes (ThemeGalleryTests, THEME_GALLERY_DIR) avant/après : différence pixel par pixel des PNG.
Usage : python3 scripts/theme_gallery_diff.py <dossier_avant> <dossier_apres> [dossier_masques] [--seuil N]

Écart d'un pixel = max des écarts absolus sur R, G, B et alpha (0–255).
Seuil de tolérance (--seuil, défaut 2) : anticrénelage du compositeur iOS (bords de texte et du
bouton en verre système, au plus 2/255 d'un lancement à l'autre). Un pixel dont l'écart est
≤ seuil est TOLÉRÉ et compté à part ; > seuil = différence réelle. Tout est imprimé :
on voit toujours combien de pixels le seuil absorbe. --seuil 0 = comparaison stricte.
Code de sortie 1 s'il existe une différence réelle (ou image manquante / de taille différente).
"""
import sys, os, glob
from PIL import Image, ImageChops

args = sys.argv[1:]
seuil = 2
if '--seuil' in args:
    i = args.index('--seuil'); seuil = int(args[i + 1]); del args[i:i + 2]
before, after = args[0], args[1]
masks = args[2] if len(args) > 2 else None
if masks: os.makedirs(masks, exist_ok=True)
names = sorted(os.path.basename(p) for p in glob.glob(os.path.join(before, '*.png')))
missing = [n for n in names if not os.path.exists(os.path.join(after, n))]
same = tolerated_imgs = real_imgs = 0
tolerated_px = real_px = 0
for n in names:
    if n in missing: continue
    a = Image.open(os.path.join(before, n)).convert('RGBA')
    b = Image.open(os.path.join(after, n)).convert('RGBA')
    if a.size != b.size:
        print(f'{n}: TAILLE {a.size} -> {b.size}'); real_imgs += 1; continue
    # Écart max par pixel sur les 4 canaux (une conversion en gris arrondirait 1/255 de bleu à 0).
    d = None
    for ca, cb in zip(a.split(), b.split()):
        c = ImageChops.difference(ca, cb)
        d = c if d is None else ImageChops.lighter(d, c)
    hist = d.histogram()
    low = sum(hist[1:seuil + 1]); high = sum(hist[seuil + 1:])
    if low == 0 and high == 0:
        same += 1; continue
    mx = max(i for i, c in enumerate(hist) if c)
    if high == 0:
        tolerated_imgs += 1; tolerated_px += low
        print(f'{n}: identique au seuil — {low} px tolérés (écart ≤ {seuil}), écart max {mx}')
        continue
    real_imgs += 1; real_px += high; tolerated_px += low
    over = d.point(lambda v: 255 if v > seuil else 0)
    print(f'{n}: {high} px au-dessus du seuil ({100*high/(a.size[0]*a.size[1]):.3f} %), '
          f'{low} px tolérés, écart max {mx}, zone {over.getbbox()}')
    if masks:
        base = Image.eval(a.convert('RGB'), lambda v: v // 3)
        base.paste(Image.new('RGB', a.size, (255, 0, 0)), mask=over)
        base.save(os.path.join(masks, n))
print(f'seuil {seuil}/255 — identiques : {same} ; identiques au seuil : {tolerated_imgs} ({tolerated_px} px tolérés) ; '
      f'différentes : {real_imgs} ({real_px} px) ; total {len(names)}' + (f' ; manquantes : {missing}' if missing else ''))
sys.exit(1 if real_imgs or missing else 0)
