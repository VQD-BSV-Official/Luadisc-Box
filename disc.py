"""disc.py - Đọc và kiểm tra "luật" của một đĩa .disc (xem SPEC.md).

File này KHÔNG phụ thuộc pygame/lupa nên test được độc lập.
"""
import json
import re
import zipfile
from pathlib import PurePosixPath

SUPPORTED_FORMAT = 1
ALLOWED_PERMISSIONS = {"input", "audio", "save"}
MAX_MANIFEST_BYTES = 64 * 1024
MAX_TOTAL_BYTES = 200 * 1024 * 1024

ID_RE = re.compile(r"^[a-z0-9][a-z0-9_-]*(\.[a-z0-9][a-z0-9_-]*)+$")
VERSION_RE = re.compile(r"^\d+\.\d+\.\d+$")


class DiscError(Exception):
    """Đĩa vi phạm luật hoặc không đọc được."""


def _safe_name(name: str) -> str:
    p = PurePosixPath(name)
    if not name or p.is_absolute() or ".." in p.parts or "\\" in name:
        raise DiscError(f"Đường dẫn không hợp lệ trong đĩa: {name!r}")
    return name


def check_manifest(m) -> dict:
    """Kiểm tra manifest theo luật, trả về bản đã điền giá trị mặc định."""
    if not isinstance(m, dict):
        raise DiscError("manifest.json phải là một object JSON")

    def need(key, typ):
        if key not in m:
            raise DiscError(f"manifest thiếu trường bắt buộc '{key}'")
        v = m[key]
        if not isinstance(v, typ) or (typ is int and isinstance(v, bool)):
            raise DiscError(f"manifest: '{key}' sai kiểu dữ liệu")
        return v

    fv = need("format_version", int)
    if fv < 1:
        raise DiscError("format_version phải >= 1")
    if fv > SUPPORTED_FORMAT:
        raise DiscError(
            f"Đĩa quá mới (format_version={fv}), máy chỉ hỗ trợ tới {SUPPORTED_FORMAT}"
        )

    disc_id = need("id", str)
    if not ID_RE.match(disc_id):
        raise DiscError("id phải dạng 'com.ten.game' (chữ thường, số, '-', '_')")

    title = need("title", str)
    if not 1 <= len(title) <= 64:
        raise DiscError("title dài 1-64 ký tự")

    version = need("version", str)
    if not VERSION_RE.match(version):
        raise DiscError("version phải dạng 'số.số.số', ví dụ 1.0.0")

    entry = _safe_name(need("entry", str))
    if not entry.endswith(".lua"):
        raise DiscError("entry phải là file .lua")

    res = need("resolution", list)
    if (len(res) != 2
            or not all(isinstance(v, int) and not isinstance(v, bool) and 64 <= v <= 1920
                       for v in res)):
        raise DiscError("resolution phải là [rộng, cao], mỗi số từ 64 đến 1920")

    perms = m.get("permissions", [])
    if not isinstance(perms, list) or not all(isinstance(p, str) for p in perms):
        raise DiscError("permissions phải là danh sách chuỗi")
    unknown = set(perms) - ALLOWED_PERMISSIONS
    if unknown:
        raise DiscError(f"Quyền không tồn tại: {sorted(unknown)}")

    cover = m.get("cover")
    if cover is not None:
        _safe_name(cover if isinstance(cover, str) else "")

    desc = m.get("description", "")
    if not isinstance(desc, str) or len(desc) > 300:
        raise DiscError("description phải là chuỗi tối đa 300 ký tự")

    return {
        "format_version": fv, "id": disc_id, "title": title, "version": version,
        "entry": entry, "resolution": res, "permissions": sorted(set(perms)),
        "cover": cover, "description": desc,
    }


class Disc:
    """Một đĩa .disc đã mở và đã được kiểm tra luật."""

    def __init__(self, path):
        self.path = str(path)
        try:
            self._zip = zipfile.ZipFile(self.path)
        except (zipfile.BadZipFile, OSError) as e:
            raise DiscError(f"Không mở được đĩa: {e}") from e
        try:
            self._validate()
        except Exception:
            self._zip.close()
            raise

    def _validate(self):
        infos = [i for i in self._zip.infolist() if not i.filename.endswith("/")]
        for i in infos:
            _safe_name(i.filename)
        if sum(i.file_size for i in infos) > MAX_TOTAL_BYTES:
            raise DiscError("Đĩa quá lớn (vượt 200 MB sau khi giải nén)")
        self._names = {i.filename for i in infos}

        if "manifest.json" not in self._names:
            raise DiscError("Đĩa không hợp lệ: thiếu manifest.json")
        if self._zip.getinfo("manifest.json").file_size > MAX_MANIFEST_BYTES:
            raise DiscError("manifest.json quá lớn")
        try:
            raw = json.loads(self._zip.read("manifest.json").decode("utf-8"))
        except (ValueError, UnicodeDecodeError) as e:
            raise DiscError(f"manifest.json không phải JSON hợp lệ: {e}") from e

        self.manifest = check_manifest(raw)
        for key in ("entry", "cover"):
            f = self.manifest[key]
            if f is not None and f not in self._names:
                raise DiscError(f"manifest khai '{key}' = '{f}' nhưng đĩa không có file đó")

    def exists(self, name: str) -> bool:
        return name in self._names

    def read(self, name: str) -> bytes:
        _safe_name(name)
        if name not in self._names:
            raise DiscError(f"Đĩa không có file '{name}'")
        return self._zip.read(name)

    def close(self):
        self._zip.close()
