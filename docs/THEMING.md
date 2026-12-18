# TrainingOS — Système de thèmes

> État au 2026-12-09 (après la bascule 21 → 8). Spécification visuelle : `docs/THEMES_SPEC.md`.
> Source canonique : `Utilities/AppTheme.swift`. Ce document décrit le code ; en cas d'écart, le code fait foi.

---

## Thèmes disponibles

`AppTheme.swift:6` — enum `AppThemeOption` — **11 cas**, dans l'ordre de la galerie :

| Clé | Nom affiché | Schéma |
|---|---|---|
| `.noir` | Noir | sombre |
| `.ring` | Ring | sombre (défaut d'une nouvelle installation) |
| `.forge` | Forge | sombre |
| `.verre` | Verre | sombre |
| `.terminal` | Terminal | sombre |
| `.arcade` | Arcade | sombre |
| `.expedition` | Expédition | clair |
| `.patinoire` | Patinoire | clair |
| `.gameboy` | Gameboy | clair (ajouté le 13 déc. 2026) |
| `.lecteur` | Lecteur | sombre (ajouté le 13 déc. 2026) |
| `.altitude` | Altitude | sombre (ajouté le 17 déc. 2026) |

`preferredColorScheme` impose `.light` ou `.dark` pour chaque thème.

**Persistance :** clé UserDefaults `"app_theme"` (`AppTheme.storageKey`), côté iOS seulement (le serveur ne
stocke pas le thème). `AppTheme.init` lit la valeur ; une ancienne valeur (21 thèmes d'avant le 8 déc. 2026)
passe par `AppThemeOption.migrated(fromLegacy:)` (`AppTheme.swift:18`) puis est réenregistrée ; une valeur
inconnue ou absente donne `.ring`. Un test par ancien rawValue : `ThemeIdentityTests.testMigration_*`.

---

## Deux couches par thème

Chaque thème = **une palette** (`AppThemeColors`) + **une identité** (`ThemeIdentity`). Les deux sont des
`static let` du même nom, en fin d'`AppTheme.swift` (section « Les 8 thèmes »). Règle : aucune vue ne teste
`selectedTheme == .x` ; une différence entre thèmes passe par un champ de ces deux types.

### Palette — `AppThemeColors` (`AppTheme.swift:410`)

Construite par `AppThemeColors.spec(…)` à partir des jetons de la spec :

| Jeton spec | Champs |
|---|---|
| bg | `background` |
| card | `surfaceCard` (+ `cardBorderColor`, `cardBorderWidth`, `cardCornerRadius`, ombre) |
| text | `textPrimary`, `onBackground`, `onSurface` |
| text2 | `textSecondary` **et** `textMuted` (contraste ≥ 4,5:1) ; `text3` facultatif → `textMuted` (Altitude) |
| accent / encre | `accent`, `accentLight`, `onAccent`, `selectedControlBackground` / `Foreground`, `info` |
| warn | `danger`, `warning` |
| good | `success` |
| piste | `surfaceInset` |
| segment | `surfaceElevated` |
| icône | `accentMuted` |
| séparateur | `separator`, `separatorSubtle`, `separatorStrong` |

Autres champs encore lus : `cardStyle` (`flat` sans ombre, `raised` avec ombre), `chartPalette`,
`accentGradientColors`, `heroNumberSize`, `heroFontDesign` / `titleFontDesign` / `displayWeight` (repli
système), `sectionTitleTracking` / `sectionTitleUppercased` (repli si `sectionLabel` est nil).
`identityLayer` vaut `.none` pour les 8 thèmes (`IdentityLayerView` ne dessine plus rien) ;
`cardAccentFillOpacity` / `cardAccentStrokeOpacity` sont orphelins.

### Identité — `ThemeIdentity` (`AppTheme.swift:344`)

| Champ | Rôle | Lu par |
|---|---|---|
| `status: ThemeStatusColors` | statuts vert/orange/bleu/violet/jaune/cyan/rouge, tendances, `accentOnSurface`, `onSuccess` | `Color.status*`, `trend*`, `accentOnSurface` (`Extensions.swift`) |
| `background: ThemeBackground` | `.solid`, `.gradient`, `.radialGlow`, `.texture`, `.blobs` (aurore), `.embers` (braises), `.layers`, `.animated` | `ThemeBackgroundView` dans `AmbientBackground` |
| `ambientHalos` | anciens halos radiaux (false pour les 8 thèmes) | `AmbientBackground` |
| `material` | matière des cartes (Verre) | `GlassCard` |
| `bodyFont` / `titleFont` | `ThemeFont` (police embarquée ou système) | `Font.app*` (`DesignSystem.swift`) |
| `cardFill`, `cardInnerLine`, `cardHardShadow` | dégradé, filet intérieur, ombre dure des cartes | `GlassCard` |
| `chipRadius`, `fieldRadius` | rayons des puces et des champs | `CGFloat.appPillRadius`, `.appFieldRadius` |
| `button: ThemeButton` | remplissage, encre, bordure, rayon, halo, ombre dure, casse, préfixe/suffixe | `PrimaryButton` |
| `motion: ThemeMotion` | ressorts d'appui, apparitions (décalage en `CGSize`) | `SpringButtonStyle`, `ScaleButtonStyle`, `appearAnimation`, `hotAppear` |
| `tags: ThemeTagColors` | badges Force / Hypertrophie (fond, encre) | `CatalogueRow.profileStyle` (`InventaireView.swift:491`) |
| `weighs` / `holds` | « Ce qui pèse » / « Ce qui tient » | `Color.appWeighs` / `.appHolds` → `HealthTone`, `MorningRevealView` |
| `weighsMark` / `holdsMark` | symbole devant l'intitulé quand pèse = tient en couleur (Gameboy ▼ / ▲) | `Text.marked` → `HealthRecoveryList`, `RevealReadinessList` |
| `sectionLabel: ThemeSectionLabel` | couleur, casse, préfixe/suffixe (« > santé_ »), interlettrage em | `SectionLabel` |
| `titleSize` | taille de `Font.appTitle` (Arcade : 20) | `Font.appTitle` |
| `numberFont` | police des chiffres si ≠ titres (Lecteur : Share Tech Mono) | `Font.appHero`, `appCardHero`, `appCardMetric` |
| `cardOuterFrame`, `cardInnerShadow` | cadres autour de la carte, ombre intérieure (Lecteur) | `themeCardHardShadow` (`ThemeOuterFrameView`), `GlassCard` |
| `marqueeTitles` | titre d'exercice trop long qui défile (Lecteur) | `View.themeMarquee` → `ExerciseCard` (exercice en cours) |
| `restSpectrum` | couleurs du mini-analyseur de repos (Lecteur) | `RestSpectrumView` → `FloatingRestTimerCard` |
| `cardChrome` | habillage des cartes titrées (`glassCard(windowTitle:)`) : `.windowTitleBar` (Lecteur), `.jerseyBand` (Altitude : bande orange + rayures) ; `hasWindowBar` = titre interne effacé | `GlassCard.chromed` |
| `backgroundDecor`, `headerTag` | montagnes au bas des onglets, mention d'en-tête (Altitude) | `ThemeMountainsView` (`AmbientBackground`, `ThemeScreenBackground`), `ThemeHeaderTag` / `themeTabHeaderTag()` |
| `sessionDisplay`, `listStyle`, `scoreboard` | séance active : `.lcdPlayer` (Lecteur), `.scoreboard` (Altitude, couleurs `ThemeScoreboard`) ; listes `.playlist` / `.gamePlan` (`current` = fond et encre de la ligne en cours) | `WorkoutActiveView` → `LecteurPlayerView`, `ScoreboardSessionView`, `SessionPlaylistView` |
| `healthIndicatorsStyle` | `.equalizer` (Lecteur), `.matchSheet` (Altitude) | `HealthNormalsCard` → `HealthEqualizer`, `HealthMatchSheet` |
| `readouts`, `heroStyle` | chiffres du Dashboard `.lcd` (Lecteur) / `.scoreboard` (Altitude) ; carte « Maintenant » `.gameDay` (Altitude) | `DashboardHeroState`, `DomainTile`, `TodayCardView` |
| `recapStyle` | `.finalScoreboard` (Altitude) | `RecapVerdictPage` → `RecapFinalBoard`, `RecapPlayerCard` |
| `photo: ThemePhotoTreatment`, `photoOverlay` | traitement de la photo d'ambiance du Dashboard, motif posé dessus | `ThemePhotoView`, `ThemeTextureView` (`DashboardHeroState.swift`) |

Sous `DEBUG`, `AppTheme.identityOverride` remplace l'identité (tests de rendu seulement).

---

## Polices

`ThemeFont.custom(family:weights:fallback:)` (`DesignSystem.swift:94`) : nom PostScript `<famille>-<Style>`,
graisse embarquée la plus proche ; police absente → police système `fallback`, journalisée une fois.
Fichiers : `TrainingOS/Fonts/` (`.ttf` statiques + licences OFL), enregistrés au lancement par
`ThemeFontRegistry`. Familles : Inter, InterTight, Anton, BarlowCondensed, Barlow, BigShouldersDisplay,
IBMPlexSans, Sora, Manrope, JetBrainsMono, PressStart2P, Rubik, Fraunces72pt, WorkSans, SairaCondensed,
Silkscreen, PixelifySans, ChakraPetch, ShareTechMono, Graduate, AltusCondensed (= Saira Condensed 800 renommée : dans la famille Saira, iOS la choisissait pour les titres `.weight(.black)` de Patinoire ; nom changé car « Saira » est réservé par l’OFL ; Pixelify Sans : instances statiques figées avec fontTools depuis la police variable).

---

## Réduire les animations

`@Environment(\.accessibilityReduceMotion)` : `ThemeBackground.resolved(reduceMotion: true)` fige tout fond
animé ; `ThemeMotion` supprime ressorts et effets d'appui, les apparitions deviennent `ThemeMotion.reducedFade`
(fondu 0,15 s, sans décalage ni zoom).
Effets ponctuels : libellés de Terminal qui s'écrivent puis curseur « _ » clignotant (`TypewriterLabel`,
`ThemeSectionLabel.typewriter`) — libellé entier et curseur fixe sous Réduire les animations ou horloge figée
(`DisplayClock.isFrozen`, galerie). Motif sur la photo : `ThemeIdentity.photoOverlay` (trame Terminal, grain
papier Expédition, statiques).
Gameboy : transitions en 4 pas (`ThemeMotion.stepped`, `SteppedAnimation`), préfixe « ▶ » du bouton principal qui
clignote (`ThemeButton.blinkingPrefix`) — fixe sous Réduire les animations ou horloge figée ; apparitions = `reducedFade`.
Lecteur : titre qui défile (`MarqueeModifier`), analyseur de spectre pendant le repos (`RestSpectrumView`), bouton
biseauté qui s'enfonce de 1 pt (`ThemeButton.bevel`, `SpringButtonStyle`) — défilement et analyseur absents sous Réduire
les animations ou horloge figée, bouton sans déplacement (le biseau inversé reste : c'est l'état appuyé).
Altitude : deux-points et « TEMPS MORT » qui battent, ligne défilante (`ScoreboardSessionView`), confettis du récap — fixes sous Réduire les
animations ou horloge figée.
Tests : `ThemeIdentityTests.testReduceMotionStopsEffectsAndFadesForEveryTheme`, `testLecteurLevers`.

---

## Contraste

`TrainingOSTests/ThemeContrastTests.swift` : texte ≥ 4,5:1 sur sa surface **réelle** (fond composé avec chaque
élément du fond, cartes composées dessus), pour les 11 thèmes. Les couleurs de la spec ajustées pour passer
sont commentées « contraste : » dans `AppTheme.swift`.

---

## Galerie

`TrainingOSTests/ThemeGalleryTests.swift` : 11 thèmes × 3 écrans (+ photo du hero) (Dashboard, Santé, Catalogue), date figée
(`DisplayClock`), animations coupées. Lancée seulement si `TEST_RUNNER_THEME_GALLERY_DIR` est défini.
Comparaison : `scripts/theme_gallery_diff.py <avant> <après>` (seuil 2/255 par canal).

---

## Fonds fixes — carve-outs hors thème

Ces fonds ne suivent **pas** le thème actif (ambiance de la vue indépendante des préférences).

`Utilities/Extensions.swift:152-154` :
```swift
static let voidBg          = Color(red: 0.020, green: 0.031, blue: 0.063)
static let pssBg           = Color(hex: "0C0C18")
static let ritualEveningBg = Color(hex: "0D0906")
```

**Usages :** `Views/MentalHealth/MeditationView.swift:28, 189` (`voidBg`), `Views/PSS/PSSView.swift:507`
(`pssBg`), `Views/Intelligence/RitualEveningView.swift:26` (`ritualEveningBg`).

Ne pas convertir ces fonds en tokens thémés.

---

## Ajouter ou modifier un thème

1. Palette `static let x: AppThemeColors = .spec(…)` et identité `static let x = ThemeIdentity(…)`.
2. Cas dans `AppThemeOption` + `displayName`, `previewColor`, `colors`, `identity`, `preferredColorScheme`.
3. `ThemeContrastTests.specThemes`, puis galerie avant/après.
