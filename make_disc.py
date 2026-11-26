"""make_disc.py - Đóng gói một thư mục game thành file .disc và kiểm tra luật.

Cách dùng:  python make_disc.py games/dodge discs/dodge.disc
"""
import sys
import zipfile
from pathlib import Path

from disc import Disc, DiscError


def pack(src: Path, out: Path):
    if not (src / "manifest.json").is_file():
        sys.exit(f"Thư mục {src} không có manifest.json")
    out.parent.mkdir(parents=True, exist_ok=True)

    files = [p for p in src.rglob("*")
             if p.is_file() and not any(part.startswith(".") for part in p.relative_to(src).parts)]
    files.sort(key=lambda p: (p.name != "manifest.json", p.as_posix()))

    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for p in files:
            z.write(p, p.relative_to(src).as_posix())

    try:
        disc = Disc(out)
    except DiscError as e:
        out.unlink(missing_ok=True)
        sys.exit(f"Đĩa vi phạm luật, đã huỷ: {e}")
    m = disc.manifest
    disc.close()
    print(f"OK: {out}  ({m['title']} v{m['version']}, {len(files)} file)")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("Dùng: python make_disc.py <thư_mục_game> <đầu_ra.disc>")
    pack(Path(sys.argv[1]), Path(sys.argv[2]))
