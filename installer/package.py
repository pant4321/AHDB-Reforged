"""Build the Forever ZIP and the flat installer payload from the same files."""
import os
from pathlib import Path
import re
import zipfile

root = Path(__file__).resolve().parents[1]
addon = root / "AHDBReforged"
toc = (addon / "AHDBReforged.toc").read_text(encoding="utf-8")
version = re.search(r"^## Version: (\S+)", toc, re.M)[1]


def package(path, prefix="AHDBReforged/"):
    files = [addon / name for name in toc.splitlines() if name.endswith(".lua")]
    files += [addon / "AHDBReforged.toc", *sorted(addon.glob("*.blp")), root / "LICENSE", root / "README.md"]
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
        for file in files:
            archive.write(file, prefix + file.name)


if __name__ == "__main__":
    if not re.fullmatch(r"\d+\.\d+\.\d+(?:-rc\.\d+)?", version):
        raise SystemExit("Invalid TOC version")
    if os.getenv("GITHUB_REF_TYPE") == "tag" and os.getenv("GITHUB_REF_NAME") != "v" + version:
        raise SystemExit("Tag must match TOC version")
    out = root / "dist" / f"AHDB-Reforged-{version}-forever.zip"
    out.parent.mkdir(exist_ok=True)
    package(out)
    print(out)
