# TrainingOS — Spécification des 8 thèmes (validée le 8 déc. 2026)

Source : maquette « TrainingOS — 8 thèmes » validée par Vince.
Remplace les 21 thèmes actuels. Chaque thème varie TOUS les leviers : couleurs, police, formes, fond, animation, traitement de la photo de fond du Dashboard.

Règles communes
- Contraste WCAG : texte ≥ 4,5:1 sur sa surface réelle (carte, fond), texte ≥ 24 pt ≥ 3:1. Vérifié par test sur les 8 thèmes, pas à l'œil.
- « Réduire les animations » (iOS) coupe toute animation de fond et tout effet ; les transitions deviennent des fondus courts.
- La photo de fond du Dashboard reste dans tous les thèmes (choix de Vince) ; seul son traitement change. Le dégradé vers le bas garantit la lisibilité du titre blanc posé dessus.
- Les badges de programme (Force, Hypertrophie, etc.) et les couleurs de statut (« pèse », « tient ») viennent du thème, jamais d'une couleur codée en dur.
- Polices : Google Fonts (licence OFL), embarquées dans l'app, seulement les graisses listées. Repli système si une police manque.

Correspondance 21 → 8 (positions de la galerie ThemeGalleryTests, lignes de 7, L1C1 = premier thème d'AppThemeOption)
| Nouveau | Anciens (position galerie) |
|---|---|
| noir | L1C1, L1C4 (surgical) |
| ring | L1C5 (blood) |
| forge | L1C6, L3C6, L1C7, L2C1 (gold noir) |
| verre | L2C6 (aurora), L2C5 |
| terminal | L1C3, L2C3 (matrix), L3C5 |
| arcade | L2C2 (electric) |
| expedition | L3C3 (desert), L3C4 |
| patinoire | L3C1 (arctic), L3C2, L1C2, L2C4, L2C7, L3C7 |
Claude Code : imprimer la liste position → rawValue réelle et la faire valider avant d'écrire la migration.

Jetons par thème
(card = surface des cartes ; text2 = texte secondaire ; warn = « ce qui pèse » ; good = « ce qui tient » ; tagF/tagH = badges Force / Hypertrophie, fond/encre)

## 01 Noir — monochrome pur
- Police : Inter Tight 800 (titres, chiffres) · Inter 400/500/600/700 (texte)
- bg #000000 · card #0E0E0E, bord 1 px #2A2A2A, rayon 4, aucune ombre
- text #FFFFFF · text2 #A3A3A3 · accent #FFFFFF / encre #000000
- warn #D4D4D4 · good #FFFFFF · anneau piste #262626 · segment #161616 · icône #1E1E1E · séparateur #222222
- Bouton : fond #FFFFFF, encre #000000, rayon 4 · puces rayon 3
- tagF #FFFFFF/#000000 · tagH #3A3A3A/#FFFFFF
- Titres : casse normale, interlettrage −0,02 em ; libellés MAJUSCULES +0,12 em
- Fond : uni. Animation : aucune, transitions 120 ms. Photo : noir et blanc contrasté.

## 02 Ring — affiche de boxe
- Police : Anton (titres, chiffres) · Barlow Condensed 500/600/700 (texte)
- bg rayures diagonales 135° #0B0B0B / #101010 (22 px)
- card #151515, bord 1 px #262626, rayon 0, filet rouge 3 px en haut (inset)
- text #FFFFFF · text2 #BDBDBD · accent #E3141B / encre #FFFFFF
- warn #FF5A5F · good #FFFFFF · piste #2A2A2A · segment #1A1A1A · icône #2A0B0C · séparateur #262626
- Bouton : #E3141B plein, texte blanc MAJUSCULES, rayon 0 · puces rayon 0
- tagF #E3141B/#FFFFFF · tagH #FFFFFF/#0B0B0B
- Titres MAJUSCULES · Animation : impact (bouton qui s'enfonce), éclair rouge sur record. Photo : bichromie rouge/noir.
- Corrige : bouton « Saisir » rouge sur rouge de l'ancien Blood.

## 03 Forge — atelier, braises
- Police : Big Shoulders Display 700/800 (titres, chiffres) · IBM Plex Sans 400/500/600/700 (texte)
- bg #16100C + lueur radiale orange (rgba 255,106,26,0.38) au bas de l'écran
- card dégradé vertical #241B15 → #1B140F, bord 1 px #3A2C22, rayon 6, reflet interne 1 px
- text #F6EDE4 · text2 #C9B39F · accent #FF7A1A / encre #1A0E05
- warn #FF8A33 · good #E8C27A · piste #3A2C22 · segment #211812 · icône #2E1E12 · séparateur #33261C
- Bouton : dégradé #FF9A3D → #F06A10, encre #1A0E05, MAJUSCULES, rayon 6, halo orange · puces rayon 4
- tagF #FF7A1A/#1A0E05 · tagH #E8C27A/#1A0E05
- Titres MAJUSCULES · Animation : braises qui montent lentement. Photo : teinte cuivre.

## 04 Verre — aurore, verre dépoli
- Police : Sora 500/600/700 (titres, chiffres) · Manrope 400/500/600/700 (texte)
- bg #120E2E + aurore : violet #6D4BFF (haut gauche), rose #FF4FA3 (milieu droit), cyan #1EC8FF (bas)
- card rgba(20,14,50,0.42) + flou Material, bord 1 px blanc 22 %, rayon 22, ombre douce
- text #FFFFFF · text2 blanc 92 % (était 80 %) · accent #FFFFFF / encre #1B1440
- warn #FFB4D9 · good #A8F0FF · piste blanc 12 % (était 18 %) · segment blanc 12 % · icône blanc 14 % · séparateur blanc 14 %
- Bouton : blanc 92 %, encre #1B1440, rayon pilule · puces pilule
- tagF #FFB4D9/#2A0F22 · tagH #A8F0FF/#0B2530
- Animation : aurore qui dérive (cycle 30 s), ressorts souples. Photo : floutée.
- À surveiller : opacité minimale des cartes fixée pour tenir 4,5:1 sur la zone d'aurore la plus claire.
- Contraste (13 déc. 2026) : sur la piste posée sur l'aurore cyan, texte 4,45:1 et text2 3,47:1 → piste 18 → 12 % (5,08:1), text2 80 → 92 % (4,58:1).

## 05 Terminal — phosphore
- Police : JetBrains Mono 400/500/700 partout
- bg #030A05 + lignes de balayage horizontales (vert 4,5 % tous les 3 px)
- card #030A05 à 90 %, bord 1 px #1E5C36, rayon 0
- text #39FF88 · text2 #8FD9AA · accent #39FF88 / encre #021006
- warn #FFD23F (ambre) · good #39FF88 · piste #0F2A19 · segment #06150B · icône #0A2414 · séparateur #123B22
- Bouton : fond transparent, bord 1 px #39FF88, texte vert, minuscules, libellé entre crochets « [ saisir ] », halo vert · puces rayon 0
- tagF #39FF88/#021006 · tagH #FFD23F/#1A1400
- Titres en minuscules avec invite : « > santé_ » · Animation : curseur clignotant, texte qui s'écrit. Photo : monochrome vert tramé.
- Corrige : texte secondaire illisible de l'ancien Matrix.

## 06 Arcade — néon
- Police : Press Start 2P (titres courts et chiffres SEULEMENT) · Rubik 400/500/600/700 (texte)
- bg #170A33 + trame de points #2E1766 (pas 18 px)
- card #24104D, bord 2 px #0A0420, rayon 14, ombre dure 4 px 4 px #C6FF00
- text #FFFFFF · text2 #D2C4F5 · accent #C6FF00 / encre #170A33
- warn #FF5FA2 · good #3DF5FF · piste #3A2275 · segment #2B1559 · icône #331A6B · séparateur #3A2275
- Bouton : #C6FF00, encre #170A33, bord 2 px #0A0420, rayon 12, ombre dure 4 px #FF2E88, MAJUSCULES · puces rayon 10
- tagF #FF2E88/#FFFFFF · tagH #3DF5FF/#0A1A2A
- Titres 20 pt (la police est très large) · Animation : rebonds, confettis pixel sur record. Photo : pixelisée violette.

## 07 Expédition — carnet de terrain (CLAIR)
- Police : Fraunces 500/600/700 (titres, chiffres) · Work Sans 400/500/600/700 (texte)
- bg #F1E9D8 + courbes de niveau en filigrane (brun 9 %)
- card #FBF7EE, bord 1 px #D9CCB2, rayon 10, ombre 0 1 px #CDBF9F
- text #2A2418 · text2 #5E513B · accent #2F5D3A / encre #FBF7EE
- warn #A4471F · good #2F5D3A · piste #E3D8C1 · segment #E6DCC6 · icône #E4EBDD · séparateur #E6DCC6
- Bouton : #2F5D3A, encre #FBF7EE, rayon 10, ombre 0 2 px #1E3D26 · puces rayon 8
- tagF #A4471F/#FBF7EE · tagH #2F5D3A/#FBF7EE
- Animation : fondus 300 ms, aucun rebond. Photo : sépia, grain papier (dégradé sombre en bas pour le titre).
- Corrige : brun sur brun de l'ancien Desert.

## 08 Patinoire — glace (CLAIR)
- Police : Saira Condensed 500/600/700 (titres, chiffres de pointage) · Barlow 400/500/600/700 (texte)
- bg #F3F7FB + ligne bleue (#1F4FA8 à 16 %) et ligne rouge centrale (#D0202E à 16 %) en filigrane
- card #FFFFFF, bord 1 px #D6E2EE, rayon 18, ombre 0 6 16 rgba(20,50,90,0.08)
- text #0E1B2C · text2 #43566C · accent #1F4FA8 / encre #FFFFFF
- warn #C21B28 · good #1F4FA8 · piste #DCE6F1 · segment #E7EEF6 · icône #E3ECF8 · séparateur #E7EEF6
- Bouton : #1F4FA8, encre blanche, MAJUSCULES, rayon 14 · puces pilule
- tagF #C21B28/#FFFFFF · tagH #1F4FA8/#FFFFFF
- Titres MAJUSCULES · Animation : glisse latérale, aucun rebond. Photo : désaturée bleu glace.

## 09 Gameboy — écran LCD (CLAIR) — ajouté le 13 déc. 2026, planche validée par Vince
- Police : Silkscreen 400/700 (titres, chiffres) · Pixelify Sans 400/500/600/700 (texte) — embarquées, licences OFL
- Palette 4 teintes UNIQUEMENT : #0F380F (texte, accent, statuts) · #306230 (piste d'anneau, séparateurs, ombre de bouton) · #8BAC0F (cartes, segments) · #9BBC0F (fond, encre sur accent)
- bg #9BBC0F + grille de pixels LCD : lignes #0F380F à 7 % tous les 3 pt, sur les deux axes
- card #8BAC0F, bord 3 pt #0F380F, filet intérieur 2 pt #9BBC0F (double cadre), rayon 4
- text #0F380F · text2 #0F380F · accent #0F380F / encre #9BBC0F
- warn #0F380F · good #0F380F — distingués par symbole ▼ (pèse) / ▲ (tient) en plus de l'intitulé · piste #306230 · segment #8BAC0F · séparateur #306230
- Bouton : #0F380F, encre #9BBC0F, MAJUSCULES, rayon 4, ombre dure 0 4 pt #306230, libellé préfixé « ▶ » · puces rayon 2
- tagF #0F380F/#9BBC0F · tagH #9BBC0F/#0F380F
- Animation : transitions en 4 pas (pas de fondu), curseur ▶ qui clignote sur le bouton principal ; tout coupé par « Réduire les animations ». Photo : tramée (dithering) en 4 verts.

## 10 Lecteur — façade de lecteur hi-fi, écran LCD vert — ajouté le 13 déc. 2026, planche validée par Vince
- Police : Chakra Petch 400/500/600/700 (titres en MAJUSCULES +0,04 em, texte) · Share Tech Mono 400 (chiffres) — embarquées, licences OFL
- bg dégradé vertical #3A3D4B → #22242D + stries verticales blanches 2,5 % tous les 3 pt (métal brossé)
- card #0B0F0C (écran LCD), bord 2 pt #15161C, cadre extérieur 3 pt #5A5F70 puis 1 pt #15161C, ombre intérieure 0 2 6 noir 80 %, rayon 3
- text #3DFF6E · text2 #8FB89A · accent #FFC21A / encre #14110A
- warn #FF4D3D · good #3DFF6E · piste #1F2A22 · segment #121813 · icône #1A2220 · séparateur #2C3A30
- Bouton : dégradé #7C8296 → #4A4F61, encre blanche, MAJUSCULES, bord 1 pt #15161C, biseau (reflet haut-gauche blanc 45 %, ombre bas-droite noir 55 %), libellé préfixé « ▶ » ; enfoncé = biseau inversé
- tagF #FFC21A/#14110A · tagH #3DFF6E/#06140A · puces rayon 2
- Animation : titre d'exercice trop long qui défile (marquee), mini-analyseur de spectre pendant la minuterie de repos, bouton qui s'enfonce ; tout coupé par « Réduire les animations ». Photo : barres de spectre (dégradé vert → jaune → rouge sous un masque de barres verticales).

## 11 Altitude — maillot orange et marine, tableau de pointage (SOMBRE) — ajouté le 17 déc. 2026, planches 11 et 11b validées par Vince
- Interdit : logo, cheval, nom d'équipe ou de stade. « Mile High » et « 5280 PI » sont permis.
- Police : Saira Condensed 500–800 (titres et libellés en MAJUSCULES) · Graduate (chiffres : chrono, scores, dossards) · Barlow 400–600 (texte courant) — embarquées, licences OFL
- bg dégradé vertical #0B2950 → #041327, lignes horizontales blanches 4 % tous les 48 pt
- card #0E2C55, rayon 4, ombre 0 6 16 noir 45 %
- text #F4F6FA · text2 #C3CEDF · text3 #9DB0CC · accent #FB4F14 / encre TOUJOURS #041327 (jamais blanc : ≈3:1, échoue)
- Panneau tableau #030B17, bord 2 pt #1D3A66 · boutons secondaires #1D3A66, bord #3A5C8F
- Favorable = orange plein ; défavorable = rayures #C3CEDF / #6F84A6. Ils diffèrent aussi en luminosité, pas seulement en teinte.
- Ajustement de contraste : l'orange en TEXTE sur une carte ou le fond est #FF8050 (#FB4F14 n'y fait que 4,1:1 et 3,8:1) ; l'orange exact reste pour les aplats et les chiffres sur #030B17 (5,9:1).
- Cartes titrées de premier niveau : bande orange 24 pt (titre Saira 800, encre #041327), puis rayures 7 pt (blanc 2 · #041327 3 · blanc 2). Jamais sur les éléments imbriqués.
- Décor : silhouette des Rocheuses au bas des onglets (massif #14396B, neige #E9EEF6, crête #FB4F14 devant), décorative et masquée à VoiceOver. Sous du texte qui défile, la neige est un trait de 2 pt et la crête un trait de 3 pt sur #041327 (des aplats #E9EEF6 ou orange rendraient ce texte illisible) ; calottes pleines là où aucun texte ne passe (carte « Maintenant »).
- En-tête d'onglet : « MILE HIGH · 5280 PI » en orange.
- Nom affiché : constante unique `AltitudeDisplayName` (AppTheme.swift).
- Écusson facultatif : image « AltitudeMark » de l'Asset Catalog, ajoutée par Vince, jamais téléchargée. Absente = rien d'affiché, mise en page inchangée. Carte « Maintenant » en haut à droite 44 pt ; tableau de séance, centré au-dessus du chrono, 28 pt ; tableau FINAL, à côté de « TOI », 36 pt ; filigrane à 12 % sur les montagnes des onglets (72 pt). Masqué à VoiceOver.
- Variante rétro, seulement avec l'écusson : bord des tableaux, ligne de 50 et bord des boutons secondaires en bleu royal #0C5DC5 (#0A4DA2 ne fait que 2,30:1 sur #041327 ; éclairci à 3,00:1). Terrain en #041327 : sur #1D3A66, la ligne de 50 ne ferait que 1,8:1. Orange, petits textes et fond inchangés.
- Filigrane sur le massif, pire cas (partie blanche de l'image) : text 7,5:1, text2 5,1:1, text3 3,7:1, orange en texte 3,3:1 — ces deux derniers sous 4,5:1 à cet endroit.
- Séance : tableau #030B17 ; chrono de repos Graduate orange (deux-points qui battent), SÉRIE n à gauche, À FAIRE (exercices restants) à droite, « TEMPS MORT » qui clignote pendant le repos, ligne défilante exercice · série · charge · RPE (champs existants seulement). Progression = terrain : zone orange au départ, lignes tous les 10 %, ligne de 50 orange, ballon orange, zone des buts rayée orange / marine. Boutons RECUL · TEMPS MORT (orange, repos en cours) · REPRISE ▶ (orange, repos en pause) · FIN, seulement si l'action existe. « SNAP » est réservé à la série suivante (aucun bouton aujourd'hui), jamais au repos.
- Listes : numéros Graduate en dossard (01, 02…), exercice en cours en bande orange, faits en text3 avec ✓.
- Animations (deux-points, TEMPS MORT, défilement) : coupées par « Réduire les animations ».
- Santé, « Comparé à ta normale » : feuille de match. Barres horizontales de part et d'autre d'un trait blanc (milieu de ta normale) : à droite, orange plein = favorable ; à gauche, rayures = défavorable ; repère blanc = dans ta normale. Mêmes indicateurs que l'égaliseur, pas de barre sans normale. Valeur et statut : textes du serveur (il n'envoie pas d'écart chiffré : il est dessiné, jamais calculé en texte par l'app).
- Dashboard, « Maintenant » (jour de match) : en-tête orange plein, encre #041327, montagnes pleines au bas, bouton « COUP D'ENVOI ▶ » marine bordé de blanc posé dessus (« REPRENDRE ▶ » si une saisie est en cours). Liste, readiness et bonus restent sur la carte #0E2C55 dessous. Jour sans séance à lancer (repos, séance déjà faite) : même carte en #0E2C55.
- Dashboard, récupération : score Graduate 56, contour orange 1 pt ; statut dans la bande. Tuiles « Ma journée » : mini-tableaux #030B17, bord haut orange 4 pt, valeur Graduate orange.
- Récap : tableau « FINAL » #030B17 bordé d'orange 3 pt, volume du jour (TOI) en Graduate, ligne durée · exercices · séries · effort (champs existants). Le récap ne reçoit pas de normale de volume : TOI seul, ni pointage ni bandeau « VICTOIRE À DOMICILE ». Carte « Joueur du match » = premier record signalé par le récap, « TOUCHÉ ! RECORD DE CHARGE » ou « DE REPS » (le récap ne signale pas de record e1RM) ; aucun record → pas de carte. Confettis orange et blancs une fois à l'ouverture, coupés par « Réduire les animations ».
