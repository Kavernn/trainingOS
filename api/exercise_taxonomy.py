"""Pure catalogue taxonomy; no IO, persistence, prescriptions or load arithmetic."""
from exercise_taxonomy_data import TAXONOMY

GROUPS = TAXONOMY['groups']
MUSCLES = frozenset(m for values in GROUPS.values() for m in values)
PATTERNS = TAXONOMY['patterns']
EQUIPMENT = frozenset(TAXONOMY['equipment'])
LOAD_TYPES = frozenset(TAXONOMY['load_types'])
NON_STRENGTH = frozenset(('mobility','cardio','interval','protocol'))
REGIONS = frozenset(TAXONOMY['non_strength_regions'])

def _index(values, aliases):
    result={k.casefold():v for k,v in aliases.items()}
    result.update({v.casefold():v for v in values})
    return result

_MUSCLES=_index(MUSCLES,TAXONOMY['muscle_aliases'])
_GROUPS=_index(GROUPS,TAXONOMY['group_aliases'])
_EQUIPMENT=_index(EQUIPMENT,TAXONOMY['equipment_aliases'])

def _resolve(value, index):
    return index.get(value.strip().casefold()) if isinstance(value,str) else None

def canonical_muscle(value): return _resolve(value,_MUSCLES)
def canonical_group(value): return _resolve(value,_GROUPS)
def canonical_equipment(value): return _resolve(value,_EQUIPMENT)

def canonical_pattern(value, group=None):
    if value in PATTERNS:return value
    if value in TAXONOMY['pattern_aliases']:return TAXONOMY['pattern_aliases'][value]
    if isinstance(value,str) and value.lower()=='isolation':
        if group in ('Biceps','Triceps'):return 'isolation_arm'
        if group=='Avant-bras':return 'accessory_wrist'
        if group in ('Épaules','Trapèzes'):return 'isolation_shoulder'
        if group in ('Quadriceps','Ischio-jambiers','Fessiers','Mollets','Hanches'):return 'isolation_leg'
        if group=='Pectoraux':return 'isolation_chest'
        if group=='Dos':return 'isolation_back'
    return None

# ez_bar → 'ez-bar' : mode POIDS TOTAL de la carte de séance (barres EZ fixes préchargées,
# aucun poids de barre ni calcul de disques).
_LEGACY_TYPE = {'cable_single': 'cable', 'endurance': 'bodyweight', 'ez_bar': 'ez-bar'}

def legacy_type(weight_type):
    """Seule déduction de la colonne legacy `type` (miroir de weightTypeToLegacy iOS).

    weight_type est le champ d'équipement unique ; `type` n'est jamais saisi.
    Valeur hors LOAD_TYPES → ValueError (l'appelant renvoie 422).
    """
    if weight_type not in LOAD_TYPES:
        raise ValueError(f"weight_type inconnu : {weight_type!r}")
    return _LEGACY_TYPE.get(weight_type, weight_type)

def detailed_target(value):
    """Preserve unknowns visibly rather than silently dropping analytics rows."""
    return canonical_muscle(value) or canonical_group(value) or (value.strip() if isinstance(value,str) else None)

def redundant_broad_secondary(primary, secondary):
    """Anatomical containment, not mere sharing of a reporting bucket.

    Brachial is in the Biceps reporting bucket but is a different muscle.
    Tibial antérieur likewise isn't part of the calf musculature.
    """
    primary = canonical_muscle(primary)
    if not primary or secondary not in GROUPS or primary == secondary:
        return False
    if secondary == 'Biceps':
        return primary.startswith('Biceps brachial —')
    if secondary == 'Triceps':
        return primary.startswith('Triceps —')
    if secondary == 'Mollets':
        return primary.startswith('Gastrocnémien') or primary == 'Soléaire'
    if secondary == 'Pectoraux':
        return primary.startswith('Pectoral')
    return primary in GROUPS[secondary]


def normalize_metadata(row):
    """Alias normalization only. No variant inference or load conversion."""
    out=dict(row)
    out['muscle_group']=canonical_group(row.get('muscle_group')) or row.get('muscle_group')
    out['muscle_specific']=canonical_muscle(row.get('muscle_specific')) or row.get('muscle_specific')
    out['secondary_muscles']=list(dict.fromkeys(detailed_target(x) for x in row.get('secondary_muscles') or []))
    out['equipment']=list(dict.fromkeys(canonical_equipment(x) or x for x in row.get('equipment') or []))
    out['movement_pattern']=canonical_pattern(row.get('movement_pattern'),out['muscle_group']) or row.get('movement_pattern')
    return out

def validate_catalogue(rows):
    findings=[];ids=set();names=set()
    for r in rows:
        archived=bool(r.get('deleted_at'));strength=r.get('tracking_type') not in NON_STRENGTH
        def err(code,field,value):
            findings.append(dict(id=r.get('id'),name=r.get('name'),archived=archived,code=code,field=field,value=value))
        if not r.get('id') or r['id'] in ids:err('identity','id',r.get('id'))
        ids.add(r.get('id'))
        name=r.get('name')
        if not isinstance(name,str) or not name.strip():err('identity','name',name)
        elif not archived:
            if name.casefold() in names:err('identity','name',name)
            names.add(name.casefold())
        group=r.get('muscle_group');primary=r.get('muscle_specific')
        if isinstance(primary,list):err('invalid_primary','muscle_specific',primary)
        if not archived and strength and not (primary or group):err('missing_primary','muscle_specific',primary)
        if group and group not in GROUPS:err('unknown_group','muscle_group',group)
        if not group and not archived and strength:err('missing_group','muscle_group',group)
        if isinstance(primary,str) and primary in MUSCLES:
            owners=[g for g,ms in GROUPS.items() if primary in ms]
            if group not in owners:err('incompatible_group','muscle_group',group)
        secondary=r.get('secondary_muscles') or []
        if not isinstance(secondary,list):err('invalid_secondary','secondary_muscles',secondary);secondary=[]
        targets=([primary] if primary else [])+secondary
        for m in targets:
            if not isinstance(m,str) or (m not in MUSCLES and not (not strength and m in REGIONS)):
                err('unknown_muscle','muscle_specific' if m==primary else 'secondary_muscles',m)
        normalized=[detailed_target(x) for x in secondary if isinstance(x,str)]
        if len(normalized)!=len(set(normalized)):err('duplicate_secondary','secondary_muscles',secondary)
        if detailed_target(primary or group) in normalized or any(redundant_broad_secondary(primary, m) for m in normalized):
            err('overlap','secondary_muscles',secondary)
        equipment=r.get('equipment')
        if equipment is not None and not isinstance(equipment,list):err('invalid_equipment','equipment',equipment)
        else:
            for e in equipment or []:
                if e not in EQUIPMENT:err('invalid_equipment','equipment',e)
        if not equipment and not archived and strength:err('missing_equipment','equipment',equipment)
        for f,values,code in [('movement_pattern',PATTERNS,'invalid_pattern'),('weight_type',LOAD_TYPES,'invalid_load')]:
            value=r.get(f)
            if value not in values and (value or (not archived and strength)):err(code,f,value)
    return findings


# ── Badge de charge (load_profile) — C2 : seule source, jamais saisi ──────────────────
_NO_LOAD_TRACKING = frozenset(('time', 'mobility', 'protocol', 'cardio', 'interval'))
_UNLOADED = frozenset(('bodyweight', 'endurance'))
ISOLATION_PATTERNS = frozenset(('isolation_arm', 'isolation_shoulder', 'isolation_leg', 'isolation_chest',
                                'isolation_back', 'accessory_wrist', 'core', 'rotation', 'other'))


def deduce_load_profile(row):
    """Badge déduit : durée/mobilité/cardio, ou prescription en durée / distance (« 3x30s »,
    « 1x30min », « 2x30-40m »), → endurance ; explosif non chargé → None (« Explosif »
    à l'affichage) ; mouvement d'isolation → isolation ; sinon milieu de la plage de reps du
    default_scheme ≤ 7 → compound_heavy, > 7 → compound_hypertrophy.
    Schéma illisible sur un exercice de charge → ValueError (l'appelant renvoie 422).
    """
    import re
    tracking = row.get('tracking_type')
    from utils import scheme_has_unit
    scheme = (row.get('default_scheme') or '').strip()
    if tracking in _NO_LOAD_TRACKING or scheme_has_unit(scheme):
        return 'endurance'
    if tracking == 'plyo' and (row.get('weight_type') or 'bodyweight') in _UNLOADED:
        return None
    if row.get('movement_pattern') in ISOLATION_PATTERNS:
        return 'isolation'
    m = re.fullmatch(r'\d+x(\d+)(?:-(\d+))?', scheme)
    if not m:
        raise ValueError(f"Prescription illisible : {row.get('default_scheme')!r}")
    lo, hi = int(m[1]), int(m[2] or m[1])
    return 'compound_heavy' if (lo + hi) / 2 <= 7 else 'compound_hypertrophy'


# ── Badge effectif (décision Vince 2026-12-08) ───────────────────────────────────────
# La colonne load_profile = badge par défaut du catalogue (deduce sur default_scheme).
# Le badge EFFECTIF se calcule à la lecture sur la prescription du programme actif.

def prescribed(name, default_scheme, active_schemes):
    """(scheme, séance) de la prescription réelle : séance du programme actif (rep max le plus
    haut si plusieurs séances), sinon (default_scheme, None). active_schemes = {séance: {exercice: scheme}}."""
    from utils import parse_scheme_strict
    found = [(s[name], session) for session, s in sorted((active_schemes or {}).items())
             if name in s and parse_scheme_strict(s[name] or "")]
    return max(found, key=lambda f: parse_scheme_strict(f[0])[2]) if found else (default_scheme, None)


def prescribed_scheme(name, default_scheme, active_schemes):
    return prescribed(name, default_scheme, active_schemes)[0]


def effective_badge(name, row, active_schemes):
    """Badge déduit de la prescription du programme actif ; hors programme → colonne (défaut).
    ValueError si la prescription du programme est illisible pour la règle (l'appelant tranche)."""
    scheme = prescribed_scheme(name, None, active_schemes)
    if scheme is None:
        return row.get('load_profile')
    return deduce_load_profile({**row, 'default_scheme': scheme})


# ── Classification déduite des choix du formulaire (C5) ─────────────────────────────

# Régions (exercices de mobilité / cardio) → groupe stocké aujourd'hui (validé Vince 2026-12-08).
_REGION_GROUP = {'Thoracique': 'Dos', 'Hanches': 'Hanches', 'Système cardiovasculaire': 'Autre'}
# Catégorie « muscle d'abord » (validé Vince 2026-12-08). Épaules : par muscle précis.
_CATEGORY_BY_GROUP = {
    'Pectoraux': 'push', 'Triceps': 'push',
    'Dos': 'pull', 'Trapèzes': 'pull', 'Biceps': 'pull', 'Avant-bras': 'pull',
    'Quadriceps': 'legs', 'Ischio-jambiers': 'legs', 'Fessiers': 'legs', 'Mollets': 'legs', 'Hanches': 'legs',
    'Core': 'core', 'Cou': '', 'Autre': '',
}
_SHOULDER_PULL = frozenset(('Deltoïde postérieur', 'Coiffe des rotateurs', 'Sous-épineux', 'Supra-épineux',
                            'Sous-scapulaire', 'Petit rond'))
_SHOULDER_PUSH = frozenset(('Deltoïde antérieur', 'Deltoïde médial', 'Deltoïdes', 'Épaules'))


def group_of(muscle):
    """Groupe du muscle précis (taxonomie) ; None si inconnu."""
    m = canonical_muscle(muscle)
    return next((g for g, ms in GROUPS.items() if m in ms), None) if m else None


def deduce_group(muscle_specific):
    """Groupe déduit du muscle principal ; région → son groupe ; aucun muscle → « Autre ».
    Muscle inconnu → ValueError (l'appelant renvoie 422)."""
    if not muscle_specific:
        return 'Autre'
    group = group_of(muscle_specific) or _REGION_GROUP.get(muscle_specific)
    if not group:
        raise ValueError(f"Muscle inconnu : {muscle_specific}")
    return group


def deduce_category(movement_pattern, tracking_type, muscle_specific):
    """Catégorie legacy, MUSCLE D'ABORD : mouvement cardio → cardio, mesure mobilité → mobility,
    sinon groupe du muscle principal (Épaules : par muscle précis). ValueError si muscle inconnu."""
    if movement_pattern == 'cardio':
        return 'cardio'
    if tracking_type == 'mobility':
        return 'mobility'
    group = deduce_group(muscle_specific)
    if group == 'Épaules':
        m = canonical_muscle(muscle_specific)
        return 'pull' if m in _SHOULDER_PULL else 'push'
    return _CATEGORY_BY_GROUP[group]


# Champs legacy `pattern` / `muscles` (C5d) — ex-calculs iOS movementPatternToLegacy /
# muscleGroupToEnglish, lus par readiness, workout_dna, alertes, volume.
_LEGACY_PATTERN = {'push_horizontal': 'push', 'push_vertical': 'push', 'pull_horizontal': 'pull',
                   'pull_vertical': 'pull', 'squat': 'squat', 'unilateral_leg': 'squat', 'hinge': 'hinge',
                   'core': 'core', 'rotation': 'core', 'carry': 'carry'}
_LEGACY_MUSCLE = {'Pectoraux': 'chest', 'Dos': 'back', 'Épaules': 'shoulders', 'Biceps': 'biceps',
                  'Avant-bras': 'forearms', 'Trapèzes': 'traps', 'Triceps': 'triceps', 'Quadriceps': 'quads',
                  'Ischio-jambiers': 'hamstrings', 'Fessiers': 'fessiers', 'Mollets': 'calves', 'Core': 'core',
                  'Hanches': 'adductors', 'Cou': 'neck'}


def legacy_pattern(movement_pattern):
    return _LEGACY_PATTERN.get(movement_pattern, 'isolation')


def legacy_muscles(group):
    return [_LEGACY_MUSCLE.get(group, 'other')] if group else []
