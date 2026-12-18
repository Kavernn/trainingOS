"""Ligne de build (lot 3.5) : scripts/build_stamp.sh écrit « <hash> · <date heure> » du commit compilé."""
import pathlib
import plistlib
import subprocess

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "scripts" / "build_stamp.sh"


def _git(repo, *args):
    env = {"GIT_AUTHOR_DATE": "2026-12-18T12:05:00+00:00", "GIT_COMMITTER_DATE": "2026-12-18T12:05:00+00:00",
           "PATH": "/usr/bin:/bin:/opt/homebrew/bin", "HOME": str(repo)}
    return subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t", *args],
                          check=True, capture_output=True, text=True, env=env).stdout.strip()


def _stamp(repo, out):
    subprocess.run(["bash", str(SCRIPT), str(repo), str(out)], check=True, capture_output=True)
    return plistlib.loads(out.read_bytes())["build"] if out.exists() else None


def test_clean_dirty_and_no_repository(tmp_path):
    repo, out = tmp_path / "repo", tmp_path / "BuildStamp.plist"
    repo.mkdir()
    assert _stamp(repo, out) is None                     # pas de dépôt : rien d'inventé
    _git(repo, "init", "-q")
    (repo / "a.swift").write_text("1")
    _git(repo, "add", "a.swift")
    _git(repo, "commit", "-qm", "x")
    short = _git(repo, "rev-parse", "--short=8", "HEAD")
    assert _stamp(repo, out) == f"{short} · 2026-12-18 07:05"      # heure de Montréal
    (repo / "a.swift").write_text("2")
    assert _stamp(repo, out) == f"{short}+ · 2026-12-18 07:05"     # modifié
    _git(repo, "checkout", "-q", "a.swift")
    (repo / "b.swift").write_text("3")
    assert _stamp(repo, out) == f"{short} · 2026-12-18 07:05"      # fichier non suivi : pas de « + »
    _git(repo, "add", "b.swift")
    assert _stamp(repo, out) == f"{short}+ · 2026-12-18 07:05"     # ajouté à l'index : suivi
    (repo / ".git").rename(tmp_path / "parti")
    assert _stamp(repo, out) is None                     # l'ancienne valeur ne survit pas


def test_phase_runs_sandboxed():
    pbx = (SCRIPT.parent.parent / "TrainingOS.xcodeproj" / "project.pbxproj").read_text()
    assert "ENABLE_USER_SCRIPT_SANDBOXING = NO" not in pbx
    phase = pbx.split("/* Build stamp */ = {", 1)[1].split("};", 1)[0]
    for path in ('"$(SRCROOT)/.git/HEAD"', '"$(SRCROOT)/.git/refs"', '"$(SRCROOT)"'):
        assert path in phase
