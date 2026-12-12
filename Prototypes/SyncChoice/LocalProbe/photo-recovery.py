"""Withhold one transport asset from a new peer, restore it, and check recovery."""
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile

source = Path(sys.argv[1]).resolve(strict=True)
with tempfile.TemporaryDirectory(prefix="romanesco-asset-retry-") as tmp:
    root = Path(tmp)
    shutil.copytree(source / "transport", root / "transport")
    shutil.copy(source / "expected-photo.sha256", root)
    asset, = (root / "transport/SyntheticHousehold/data").iterdir()
    held = root / "held"
    asset.rename(held)

    def run(action):
        return subprocess.run([source / "probe", root, "recovering", action],
                              capture_output=True, text=True, timeout=90)

    first = run("sync")
    db = root / "recovering/recipe.sqlite"
    with sqlite3.connect(f"file:{db}?mode=ro", uri=True) as connection:
        recipes = connection.execute("select count(*) from ZRECIPE").fetchone()[0]
        photos = connection.execute("select count(*) from ZPHOTO").fetchone()[0]
    incomplete = run("verify")
    if incomplete.returncode == 0:
        raise RuntimeError("Fresh replica unexpectedly verified without its asset")
    print(f"While asset was missing: sync exit {first.returncode}, {recipes} recipes, {photos} photos; collection verification failed.")
    held.rename(asset)
    retry = run("sync")
    if retry.returncode:
        raise RuntimeError(retry.stderr[:1200])
    verified = run("verify")
    if verified.returncode:
        raise RuntimeError(verified.stderr[:1200])
    print(verified.stdout.strip())
