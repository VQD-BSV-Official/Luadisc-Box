"""machine.py - "Máy" đọc đĩa .disc và chạy game Lua theo luật trong SPEC.md.

Chạy:
    python machine.py                 # mở menu, liệt kê các đĩa trong thư mục discs/
    python machine.py discs/dodge.disc  # chạy thẳng một đĩa
"""
import io
import json
import math
import random
import sys
import textwrap
import time
from pathlib import Path

import pygame
from lupa import LuaError, LuaRuntime

from disc import Disc, DiscError

BASE = Path(__file__).parent
DISC_DIR = BASE / "discs"
SAVE_DIR = BASE / "saves"
FPS = 60
MENU_WIN = (960, 540)    # kích thước cửa sổ menu (tỉ lệ 1.5x)
MENU_SIZE = (640, 360)   # độ phân giải logic: toàn bộ UI menu được thiết kế cho cỡ này
INSTRUCTION_LIMIT = 5_000_000   # số lệnh Lua tối đa cho mỗi lần gọi init/update/draw
MAX_SAVE_BYTES = 64 * 1024

# Nút ảo của máy -> phím thật. Game chỉ biết tên nút, không biết phím.
KEYMAP = {
    "up": (pygame.K_UP, pygame.K_w),
    "down": (pygame.K_DOWN, pygame.K_s),
    "left": (pygame.K_LEFT, pygame.K_a),
    "right": (pygame.K_RIGHT, pygame.K_d),
    "a": (pygame.K_z, pygame.K_j),
    "b": (pygame.K_x, pygame.K_k),
    "start": (pygame.K_RETURN, pygame.K_SPACE),
}

# Chạy một lần khi tạo "hộp cát": gỡ các hàm nguy hiểm, đặt giới hạn lệnh mỗi khung hình.
BOOTSTRAP = """
local load, pcall, error, sethook = load, pcall, error, debug.sethook
_G.os, _G.io, _G.debug, _G.package, _G.require = nil, nil, nil, nil, nil
_G.dofile, _G.loadfile, _G.load, _G.loadstring = nil, nil, nil, nil
_G.python, _G.collectgarbage = nil, nil

local function guard(fn, ...)
  sethook(function() error("game chạy quá lâu trong một khung hình (vòng lặp vô hạn?)", 0) end,
          "", __LIMIT__)
  local ok, err = pcall(fn, ...)
  sethook()
  if not ok then error(err, 0) end
end

local function compile(code, name)
  local fn, err = load(code, "@" .. name, "t", _G)
  if not fn then error(err, 0) end
  return fn
end

return guard, compile
"""


def _deny_attr(obj, name, is_setting):
    raise AttributeError("game không được truy cập đối tượng Python")


def _col(r, g, b, default=255):
    return tuple(max(0, min(255, int(default if c is None else c))) for c in (r, g, b))


class Game:
    """Nạp một đĩa, dựng hộp cát Lua, cung cấp API theo quyền đĩa khai báo."""

    def __init__(self, disc: Disc):
        self.disc = disc
        m = disc.manifest
        self.w, self.h = m["resolution"]
        self.perms = set(m["permissions"])
        self.running = True
        self.pressed = set()
        self.held = pygame.key.get_pressed()
        self.images, self.sounds = {}, {}
        self.t0 = time.time()

        self.screen = display.set_logical((self.w, self.h), f"{m['title']} v{m['version']}")
        self.font = get_font(13)

        self.save = self._load_save() if "save" in self.perms else {}

        self.lua = LuaRuntime(register_eval=False, register_builtins=False,
                              attribute_filter=_deny_attr)
        self.guard, self.compile = self.lua.execute(
            BOOTSTRAP.replace("__LIMIT__", str(INSTRUCTION_LIMIT)))
        self._build_api()

        code = disc.read(m["entry"]).decode("utf-8")
        self.guard(self.compile(code, m["entry"]))
        g = self.lua.globals()
        for hook in ("init", "update", "draw"):
            if g[hook] is None:
                raise DiscError(f"Game vi phạm luật: thiếu hàm {hook}()")

    # ---------- API đưa cho game ----------
    def _build_api(self):
        api = {
            "clear": self.clear, "rect": self.rect, "circle": self.circle,
            "text": self.text, "image": self.image, "time": self.now,
            "exit": self.quit_game, "log": lambda s: print("[game]", s),
            "import": self.import_module,
        }
        if "input" in self.perms:
            api.update(btn=self.btn, btnp=self.btnp)
        if "audio" in self.perms:
            api.update(play_sound=self.play_sound)
        if "save" in self.perms:
            api.update(save_set=self.save_set, save_get=self.save_get)

        g = self.lua.globals()
        g["SCREEN_W"], g["SCREEN_H"] = self.w, self.h
        for name, fn in api.items():
            g[name] = fn

    def clear(self, r=0, g=0, b=0):
        self.screen.fill(_col(r, g, b, 0))

    def rect(self, x, y, w, h, r=255, g=255, b=255):
        pygame.draw.rect(self.screen, _col(r, g, b), (int(x), int(y), int(w), int(h)))

    def circle(self, x, y, radius, r=255, g=255, b=255):
        pygame.draw.circle(self.screen, _col(r, g, b), (int(x), int(y)), int(radius))

    def text(self, s, x, y, r=255, g=255, b=255):
        self.screen.blit(self.font.render(str(s), False, _col(r, g, b)), (int(x), int(y)))

    def image(self, name, x, y):
        surf = self.images.get(name)
        if surf is None:
            surf = pygame.image.load(io.BytesIO(self.disc.read(name)), name).convert_alpha()
            self.images[name] = surf
        self.screen.blit(surf, (int(x), int(y)))

    def now(self):
        return time.time() - self.t0

    def quit_game(self):
        self.running = False

    def import_module(self, name):
        path = str(name).replace(".", "/") + ".lua"
        return self.compile(self.disc.read(path).decode("utf-8"), path)()

    def btn(self, name):
        return any(self.held[k] for k in KEYMAP.get(name, ()))

    def btnp(self, name):
        return name in self.pressed

    def play_sound(self, name):
        if not pygame.mixer.get_init():
            return
        snd = self.sounds.get(name)
        if snd is None:
            snd = pygame.mixer.Sound(file=io.BytesIO(self.disc.read(name)))
            self.sounds[name] = snd
        snd.play()

    def _save_path(self):
        return SAVE_DIR / f"{self.disc.manifest['id']}.json"

    def _load_save(self):
        try:
            return json.loads(self._save_path().read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return {}

    def save_set(self, key, value):
        if not isinstance(value, (str, int, float, bool)):
            raise ValueError("save_set chỉ nhận chuỗi, số hoặc boolean")
        self.save[str(key)] = value
        data = json.dumps(self.save, ensure_ascii=False)
        if len(data.encode("utf-8")) > MAX_SAVE_BYTES:
            raise ValueError("Dữ liệu lưu vượt 64 KB")
        SAVE_DIR.mkdir(exist_ok=True)
        self._save_path().write_text(data, encoding="utf-8")

    def save_get(self, key):
        return self.save.get(str(key))

    # ---------- Vòng lặp chạy game ----------
    def call(self, name, *args):
        self.guard(self.lua.globals()[name], *args)

    def draw_error(self, msg):
        self.screen.fill((60, 0, 0))
        width = max(20, self.w // 6)
        lines = ["GAME BỊ LỖI:"] + textwrap.wrap(msg, width) + ["", "Nhấn Esc để thoát"]
        for i, line in enumerate(lines[: max(1, self.h // 16)]):
            self.screen.blit(self.font.render(line, False, (255, 220, 220)), (6, 6 + i * 16))

    def run(self):
        """Trả về 'menu' hoặc 'quit'."""
        clock = pygame.time.Clock()
        error = None
        try:
            self.call("init")
        except Exception as e:  # lỗi trong game không được làm sập máy
            error = str(e)

        while self.running:
            dt = clock.tick(FPS) / 1000
            self.pressed.clear()
            for ev in pygame.event.get():
                if ev.type == pygame.QUIT:
                    return "quit"
                if ev.type == pygame.KEYDOWN:
                    if ev.key == pygame.K_ESCAPE:
                        return "menu"
                    for name, keys in KEYMAP.items():
                        if ev.key in keys:
                            self.pressed.add(name)
            self.held = pygame.key.get_pressed()

            if error is None:
                try:
                    self.call("update", min(dt, 0.1))
                    self.call("draw")
                except Exception as e:
                    error = str(e)
            if error is not None:
                self.draw_error(error)
            display.present()
        return "menu"


# ---------- Khung hiển thị pixel ----------
class Display:
    """Vẽ lên một bề mặt "logic" nhỏ rồi phóng to nguyên số lần (không làm mờ) ra cửa sổ."""

    def __init__(self):
        self.size = MENU_SIZE
        self.surface, self.integer, self.texts, self.images, self._ic = None, True, [], [], {}
        self.scale, self.offset = 1, (0, 0)

    def set_logical(self, size, title, win=None):
        self.size, self.integer = size, win is None   # có win -> cho phép scale lẻ (menu)
        self.texts.clear()
        self.images.clear()
        w, h = size
        if pygame.display.get_surface() is None:      # chỉ tạo cửa sổ một lần, game dùng lại cửa sổ menu
            pygame.display.set_mode(MENU_WIN, pygame.RESIZABLE)
        pygame.display.set_caption(title)
        self.surface = pygame.Surface(size)
        return self.surface

    def present(self):
        win = pygame.display.get_surface()
        ww, wh = win.get_size()
        w, h = self.size
        s = min(ww / w, wh / h)
        if s >= 1 and self.integer:
            s = int(s)
        dw, dh = max(1, int(w * s)), max(1, int(h * s))
        win.fill((0, 0, 0))
        win.blit(pygame.transform.scale(self.surface, (dw, dh)), ((ww - dw) // 2, (wh - dh) // 2))
        self.scale, self.offset = s, ((ww - dw) // 2, (wh - dh) // 2)
        ox0, oy0 = self.offset
        if len(self._ic) > 64:
            self._ic.clear()
        for img, r in self.images:                 # ảnh bìa: thu/phóng thẳng từ ảnh gốc ra cỡ cửa sổ, không qua bước trung gian
            x0, y0 = ox0 + round(r.x * s), oy0 + round(r.y * s)
            tw, th = round(r.right * s) - round(r.x * s), round(r.bottom * s) - round(r.y * s)
            key = (id(img), tw, th)
            if key not in self._ic:
                self._ic[key] = fit_cover(img, max(1, tw), max(1, th))
            win.blit(self._ic[key], (x0, y0))
        for t in self.texts:                       # chữ nhỏ của menu vẽ ở độ phân giải cửa sổ cho sắc nét
            self._text_hires(win, *t)
        pygame.display.flip()

    def _text_hires(self, win, s, pos, color, size, bold, anchor, outline, ow):
        k, (ox, oy) = self.scale, self.offset
        fs = max(8, round(size * k))
        img = get_font(fs, bold).render(s, True, color)
        rect = img.get_rect(**{anchor: (ox + pos[0] * k, oy + pos[1] * k)})
        if outline:
            ol, d = get_font(fs, bold).render(s, True, outline), max(1, round(ow * k))
            for dx in range(-d, d + 1):
                for dy in range(-d, d + 1):
                    if dx or dy:
                        win.blit(ol, rect.move(dx, dy))
        win.blit(img, rect)

    def to_logical(self, pos):
        return (int((pos[0] - self.offset[0]) / self.scale),
                int((pos[1] - self.offset[1]) / self.scale))


display = Display()

# ---------- Giao diện pixel (màn hình chọn game retro) ----------
GOLD = (255, 210, 60)
NAVY = (12, 18, 56)
EDGE = (205, 220, 255)
INK = (10, 14, 60)
TEXT = (225, 232, 255)
FONT_NAMES = "tahoma,microsoftsansserif,verdana,arial,dejavusans,sans"
PERM_LABEL = {"input": "Phím", "audio": "Âm thanh", "save": "Lưu game"}
CARD_W, CARD_H, STEP, CARD_Y, VIS = 112, 108, 123, 86, 4   # thẻ đĩa
COVER_W, COVER_H = 106, 82                                 # vùng ảnh bìa trong thẻ thường
_fonts, _text_cache, _bg_cache = {}, {}, None


def get_font(size, bold=False):
    key = (size, bold)
    if key not in _fonts:
        _fonts[key] = pygame.font.SysFont(FONT_NAMES, size, bold=bold)
    return _fonts[key]


def _render(s, color, size, bold, scale):
    key = (s, color, size, bold, scale)
    img = _text_cache.get(key)
    if img is None:
        if len(_text_cache) > 600:
            _text_cache.clear()
        img = get_font(size, bold).render(s, False, color).convert_alpha()  # không khử răng cưa
        if scale != 1:
            img = pygame.transform.scale(img, (img.get_width() * scale, img.get_height() * scale))
        _text_cache[key] = img
    return img


def draw_text(surf, s, pos, color=TEXT, size=12, bold=False, anchor="topleft",
              scale=1, outline=None, ow=1):
    img = _render(s, color, size, bold, scale)
    rect = img.get_rect(**{anchor: pos})
    if scale == 1 and surf is display.surface and not display.integer:
        display.texts.append((s, pos, color, size, bold, anchor, outline, ow))
        return rect
    if outline:
        ol = _render(s, outline, size, bold, scale)
        for dx in range(-ow, ow + 1):
            for dy in range(-ow, ow + 1):
                if dx or dy:
                    surf.blit(ol, rect.move(dx, dy))
    surf.blit(img, rect)
    return rect


def fit_text(s, size, bold, maxw):
    f = get_font(size, bold)
    if f.size(s)[0] <= maxw:
        return s
    while s and f.size(s + "..")[0] > maxw:
        s = s[:-1]
    return s + ".."


def wrap_px(s, size, maxw, bold=False):
    f, lines, cur = get_font(size, bold), [], ""
    for word in s.split():
        test = (cur + " " + word).strip()
        if f.size(test)[0] <= maxw:
            cur = test
        else:
            if cur:
                lines.append(cur)
            cur = word
    if cur:
        lines.append(cur)
    return lines


def _notched(surf, color, r, n):
    pygame.draw.rect(surf, color, (r.x + n, r.y, r.w - 2 * n, r.h))
    pygame.draw.rect(surf, color, (r.x, r.y + n, r.w, r.h - 2 * n))


def pbox(surf, rect, fill, border, n=2):
    """Hộp viền pixel, bốn góc khuyết."""
    r = pygame.Rect(rect)
    _notched(surf, border, r, n)
    _notched(surf, fill, r.inflate(-2, -2), max(0, n - 1))


def glow(surf, rect, color, alpha, grow=4):
    r = pygame.Rect(rect).inflate(grow * 2, grow * 2)
    g = pygame.Surface(r.size, pygame.SRCALPHA)
    _notched(g, color + (alpha,), g.get_rect(), 3)
    surf.blit(g, r.topleft)


def brackets(surf, rect, color, length=10, thick=3):
    r = pygame.Rect(rect)
    for cx, cy, sx, sy in ((r.left, r.top, 1, 1), (r.right, r.top, -1, 1),
                           (r.left, r.bottom, 1, -1), (r.right, r.bottom, -1, -1)):
        pygame.draw.rect(surf, color, (cx if sx > 0 else cx - length, cy if sy > 0 else cy - thick, length, thick))
        pygame.draw.rect(surf, color, (cx if sx > 0 else cx - thick, cy if sy > 0 else cy - length, thick, length))


def star(surf, cx, cy, r, color):
    pts = []
    for i in range(10):
        a = -math.pi / 2 + i * math.pi / 5
        rr = r if i % 2 == 0 else r * 0.45
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    pygame.draw.polygon(surf, color, pts)


def block(surf, x, y, s, c):
    pygame.draw.rect(surf, tuple(max(0, v - 70) for v in c), (x, y, s, s))
    pygame.draw.rect(surf, c, (x + 1, y + 1, s - 2, s - 2))
    pygame.draw.rect(surf, tuple(min(255, v + 60) for v in c), (x + 1, y + 1, s - 3, 2))


def check(surf, x, y):
    pygame.draw.line(surf, (60, 205, 90), (x, y + 5), (x + 3, y + 8), 3)
    pygame.draw.line(surf, (60, 205, 90), (x + 3, y + 8), (x + 10, y), 3)


def keycap(surf, x, y, label=None, arrow=None, s=16):
    r = pygame.Rect(x, y, s, s)
    pbox(surf, r, (232, 238, 255), (20, 28, 80), 2)
    pygame.draw.rect(surf, (150, 160, 210), (x + 2, y + s - 4, s - 4, 2))
    cx, cy = r.centerx, r.centery - 1
    if arrow:
        dx, dy = arrow
        if dx == 0:
            pts = [(cx, cy + 4 * dy), (cx - 4, cy - 3 * dy), (cx + 4, cy - 3 * dy)]
        else:
            pts = [(cx + 4 * dx, cy), (cx - 3 * dx, cy - 4), (cx - 3 * dx, cy + 4)]
        pygame.draw.polygon(surf, (20, 28, 80), pts)
    else:
        draw_text(surf, label, (cx, cy), (20, 28, 80), 11, True, "center")


def draw_trophy(surf, cx, y):
    gold, light, dark = (255, 200, 40), (255, 238, 130), (190, 130, 20)
    pygame.draw.rect(surf, dark, (cx - 9, y + 26, 18, 4))
    pygame.draw.rect(surf, gold, (cx - 3, y + 19, 6, 8))
    pygame.draw.rect(surf, gold, (cx - 10, y + 4, 20, 16))
    pygame.draw.rect(surf, light, (cx - 8, y + 6, 3, 10))
    pygame.draw.rect(surf, dark, (cx + 6, y + 6, 3, 12))
    pygame.draw.rect(surf, gold, (cx - 16, y + 7, 6, 9), 2)
    pygame.draw.rect(surf, gold, (cx + 10, y + 7, 6, 9), 2)
    pygame.draw.rect(surf, light, (cx - 2, y + 9, 4, 4))
    for sx, sy in ((cx - 20, y), (cx + 18, y - 2), (cx + 16, y + 26)):
        pygame.draw.rect(surf, GOLD, (sx, sy + 2, 5, 1))
        pygame.draw.rect(surf, GOLD, (sx + 2, sy, 1, 5))


def draw_gamepad(surf, x, y):
    dark, body, light = (52, 52, 110), (176, 178, 222), (214, 216, 244)
    pygame.draw.rect(surf, dark, (x, y + 8, 46, 22))
    pygame.draw.rect(surf, dark, (x + 4, y + 4, 12, 6))
    pygame.draw.rect(surf, dark, (x + 30, y + 4, 12, 6))
    pygame.draw.rect(surf, dark, (x + 2, y + 24, 14, 10))
    pygame.draw.rect(surf, dark, (x + 30, y + 24, 14, 10))
    pygame.draw.rect(surf, body, (x + 2, y + 10, 42, 18))
    pygame.draw.rect(surf, body, (x + 5, y + 6, 8, 4))
    pygame.draw.rect(surf, body, (x + 33, y + 6, 8, 4))
    pygame.draw.rect(surf, body, (x + 4, y + 26, 10, 6))
    pygame.draw.rect(surf, body, (x + 32, y + 26, 10, 6))
    pygame.draw.rect(surf, light, (x + 2, y + 10, 42, 2))
    pygame.draw.rect(surf, dark, (x + 11, y + 13, 4, 12))
    pygame.draw.rect(surf, dark, (x + 7, y + 17, 12, 4))
    for bx, by, c in ((34, 12, (60, 200, 100)), (30, 17, (70, 130, 240)),
                      (38, 17, (235, 70, 70)), (34, 22, (255, 200, 50))):
        pygame.draw.rect(surf, c, (x + bx, y + by, 4, 4))
    pygame.draw.rect(surf, (120, 120, 170), (x + 20, y + 20, 3, 2))
    pygame.draw.rect(surf, (120, 120, 170), (x + 26, y + 20, 3, 2))
    for dx, dy in ((-9, 4), (-3, -2), (4, -6)):
        pygame.draw.line(surf, GOLD, (x + dx, y + dy + 8), (x + dx + 4, y + dy + 1), 3)


def build_background():
    global _bg_cache
    if _bg_cache is not None:
        return _bg_cache
    W, H = MENU_SIZE
    bg = pygame.Surface((W, H))
    horizon = 248
    bands = [(8, 10, 44), (12, 18, 70), (16, 28, 98), (22, 42, 130), (30, 62, 168), (44, 88, 204), (70, 124, 224)]
    bh = horizon / len(bands)
    for i, c in enumerate(bands):
        bg.fill(c, (0, int(i * bh), W, int(bh) + 1))

    far = [(0, 236), (40, 205), (70, 222), (120, 190), (170, 225), (230, 198), (290, 228), (350, 196),
           (410, 224), (470, 192), (530, 226), (590, 200), (640, 222), (640, horizon), (0, horizon)]
    near = [(0, 244), (60, 222), (110, 240), (180, 214), (250, 242), (330, 220), (400, 243), (470, 218),
            (540, 242), (600, 224), (640, 240), (640, horizon), (0, horizon)]
    pygame.draw.polygon(bg, (28, 54, 140), far)
    pygame.draw.polygon(bg, (20, 40, 112), near)

    pygame.draw.circle(bg, (228, 238, 255), (554, 36), 20)           # mặt trăng
    for cx, cy, r in ((547, 41, 4), (563, 30, 3), (559, 47, 3)):
        pygame.draw.circle(bg, (200, 214, 242), (cx, cy), r)

    for x, y, w in ((8, 58, 70), (30, 126, 56), (548, 92, 70), (590, 140, 40)):   # mây
        pygame.draw.rect(bg, (92, 132, 215), (x, y + 6, w, 8))
        pygame.draw.rect(bg, (92, 132, 215), (x + 6, y + 1, w // 2, 7))
        pygame.draw.rect(bg, (92, 132, 215), (x + w // 2, y + 3, w // 3, 6))
        pygame.draw.rect(bg, (130, 170, 238), (x + 6, y + 1, w // 2, 2))

    def pine(cx, base, h):
        pygame.draw.rect(bg, (96, 60, 34), (cx - 3, base - 10, 6, 10))
        step = h / 4
        for k in range(4):
            top = base - 10 - h + k * step
            hw = (8 + k * 6) * h / 90
            pts = [(cx, top), (cx - hw, top + step * 1.8), (cx + hw, top + step * 1.8)]
            pygame.draw.polygon(bg, (22, 100, 58), pts)
            pygame.draw.polygon(bg, (14, 70, 44), [(cx, top), (cx + hw, top + step * 1.8), (cx, top + step * 1.8)])

    for cx, base, h in ((22, 252, 100), (56, 254, 62), (614, 252, 100), (582, 254, 58)):
        pine(cx, base, h)

    for x in (2, 18, 34):                                              # hàng rào
        pygame.draw.rect(bg, (150, 98, 52), (x, 222, 5, 28))
        pygame.draw.rect(bg, (190, 130, 70), (x, 222, 5, 2))
    pygame.draw.rect(bg, (130, 84, 44), (0, 230, 44, 3))
    pygame.draw.rect(bg, (130, 84, 44), (0, 239, 44, 3))

    for cx, cy, r in ((565, 238, 9), (579, 231, 11), (594, 238, 9)):   # bụi cây
        pygame.draw.circle(bg, (36, 140, 66), (cx, cy), r)
        pygame.draw.circle(bg, (60, 180, 90), (cx - 3, cy - 3), r // 3)

    rng = random.Random(3)
    pygame.draw.rect(bg, (86, 200, 48), (0, 248, W, 7))
    pygame.draw.rect(bg, (150, 235, 90), (0, 248, W, 2))
    for x in range(0, W, 7):
        pygame.draw.rect(bg, (46, 140, 40), (x + rng.randint(0, 3), 251, 3, 3))
    pygame.draw.rect(bg, (112, 72, 42), (0, 255, W, H - 255))
    for _ in range(140):
        pygame.draw.rect(bg, rng.choice(((140, 96, 56), (84, 52, 30))),
                         (rng.randint(0, W - 2), rng.randint(258, H - 2), 2, 2))
    _bg_cache = bg
    return bg


_STARS = None


def draw_stars(surf, t):
    global _STARS
    if _STARS is None:
        rng = random.Random(11)
        _STARS = [(rng.randint(4, 636), rng.randint(4, 170), rng.random() * 6.28) for _ in range(46)]
    for x, y, ph in _STARS:
        b = 0.5 + 0.5 * math.sin(t * 2 + ph)
        if b > 0.3:
            surf.fill((255, 255, 255), (x, y, 1, 1))
        if b > 0.85:
            surf.fill((255, 255, 255), (x - 1, y, 3, 1))
            surf.fill((255, 255, 255), (x, y - 1, 1, 3))


def draw_title(surf):
    f = get_font(16, True)
    w1, w2 = f.size("CHỌN")[0] * 2, f.size("GAME")[0] * 2
    total = w1 + 14 + w2
    x = 352 - total // 2
    draw_gamepad(surf, x - 70, 14)
    draw_text(surf, "CHỌN", (x, 12), (255, 255, 255), 16, True, "topleft", 2, INK, 2)
    draw_text(surf, "GAME", (x + w1 + 14, 12), GOLD, 16, True, "topleft", 2, INK, 2)
    cx = x + total // 2
    pygame.draw.rect(surf, GOLD, (x - 30, 66, total // 2 - 12 + 30, 3))
    pygame.draw.rect(surf, GOLD, (cx + 22, 66, total // 2 - 22 + 30, 3))
    star(surf, cx, 67, 9, INK)
    star(surf, cx, 67, 7, GOLD)


def generate_cover(it):
    """Ảnh bìa tự vẽ (khối xếp ngẫu nhiên theo id) cho đĩa chưa có cover."""
    surf = pygame.Surface((COVER_W, COVER_H))
    if it["error"]:
        surf.fill((70, 14, 24))
        letter = "!"
    else:
        rng = random.Random(it["manifest"]["id"])
        surf.fill((14, 20, 60))
        for gx in range(0, COVER_W, 10):
            surf.fill((24, 34, 86), (gx, 0, 1, COVER_H))
        for gy in range(0, COVER_H, 10):
            surf.fill((24, 34, 86), (0, gy, COVER_W, 1))
        palette = [(230, 70, 70), (70, 200, 100), (70, 140, 240), (250, 200, 50), (180, 90, 220), (240, 140, 50)]
        for col in range(10):
            c = rng.choice(palette)
            for row in range(rng.randint(1, 4)):
                block(surf, 3 + col * 10, COVER_H - 12 - row * 10, 10, c)
        letter = (it["manifest"]["title"][:1] or "?").upper()
    draw_text(surf, letter, (COVER_W // 2, 26), (255, 255, 255), 16, True, "center", 3, INK, 2)
    return surf


def load_cover(it):
    if it["cover"] and not it["error"]:
        try:
            return pygame.image.load(io.BytesIO(it["cover"])).convert_alpha()
        except pygame.error:
            pass
    return generate_cover(it)


def fit_cover(img, w, h):
    """Phóng ảnh vừa khít ô (w, h) mà không méo: giữ tỉ lệ, cắt phần thừa ở giữa."""
    iw, ih = img.get_size()
    k = max(w / iw, h / ih)
    nw, nh = max(w, round(iw * k)), max(h, round(ih * k))
    resize = pygame.transform.smoothscale if k < 1 else pygame.transform.scale   # thu nhỏ thì mịn, phóng to giữ nét pixel
    out = pygame.Surface((w, h), pygame.SRCALPHA)
    out.blit(resize(img, (nw, nh)), ((w - nw) // 2, (h - nh) // 2))
    return out


def blit_cover(surf, img, rect):
    """Menu (cửa sổ phóng lẻ): hoãn vẽ ảnh bìa tới lúc present() để vẽ ở độ phân giải thật; ngược lại vẽ ngay."""
    rect = pygame.Rect(rect)
    if surf is display.surface and not display.integer:
        display.images.append((img, rect))
    else:
        surf.blit(fit_cover(img, rect.w, rect.h), rect.topleft)


def draw_card(surf, rect, title, cover_fn, selected, t):
    r = pygame.Rect(rect)
    if selected:
        r = r.inflate(12, 12)
        glow(surf, r, GOLD, int(55 + 30 * math.sin(t * 5)))
    pbox(surf, r, (10, 14, 50), GOLD if selected else EDGE, 3)
    cr = pygame.Rect(r.x + 3, r.y + 3, r.w - 6, r.h - 26)
    blit_cover(surf, cover_fn(cr.w, cr.h), cr)
    lr = pygame.Rect(r.x + 3, r.bottom - 23, r.w - 6, 20)
    pygame.draw.rect(surf, (8, 10, 40), lr)
    draw_text(surf, fit_text(title, 12, True, lr.w - 8), lr.center, (255, 255, 255), 12, True, "center")
    if selected:
        brackets(surf, r.inflate(6, 6), GOLD)


def draw_exit(surf, rect, focused, t):
    if focused:
        glow(surf, rect, GOLD, int(55 + 30 * math.sin(t * 5)))
    pbox(surf, rect, (38, 40, 110), GOLD if focused else EDGE, 3)
    ix, cy, w = rect.x + 34, rect.centery, (235, 240, 255)
    pygame.draw.polygon(surf, w, [(ix, cy - 2), (ix + 9, cy - 9), (ix + 9, cy + 5)])
    pygame.draw.rect(surf, w, (ix + 8, cy - 5, 11, 5))
    pygame.draw.rect(surf, w, (ix + 15, cy - 5, 5, 11))
    pygame.draw.rect(surf, w, (ix + 8, cy + 3, 8, 3))
    draw_text(surf, "Thoát", (rect.x + 62, cy), (255, 255, 255), 15, True, "midleft", 1, INK, 1)
    if focused:
        brackets(surf, rect.inflate(6, 6), GOLD)


def draw_panel(surf, it, thumb):
    pr = pygame.Rect(21, 262, 602, 78)
    pbox(surf, pr, NAVY, EDGE, 3)
    label = "Luật Chơi & Hướng Dẫn"
    badge = pygame.Rect(26, 246, get_font(13, True).size(label)[0] + 44, 22)
    pbox(surf, badge, (20, 22, 76), GOLD, 3)
    star(surf, badge.x + 14, badge.centery, 7, GOLD)
    draw_text(surf, label, (badge.x + 28, badge.centery), GOLD, 13, True, "midleft")

    if it is None:
        draw_text(surf, "Chưa có đĩa nào. Bỏ file .disc vào thư mục discs/ rồi nhấn F5.", (40, 292), TEXT, 12)
        return
    m = it["manifest"]
    if m is None:
        draw_text(surf, "Đĩa không đọc được", (40, 274), (255, 130, 130), 14, True)
        for j, line in enumerate(wrap_px(it["error"], 12, 560)[:3]):
            draw_text(surf, line, (40, 294 + j * 14), (255, 200, 200), 12)
        return

    blit_cover(surf, thumb, (32, 280, 52, 40))
    pygame.draw.rect(surf, EDGE, (31, 279, 54, 42), 1)
    draw_text(surf, fit_text(m["title"], 14, True, 128), (94, 274), GOLD, 14, True)
    for j, line in enumerate(wrap_px(m["description"] or "(Chưa có mô tả)", 11, 128)[:3]):
        draw_text(surf, line, (94, 292 + j * 13), TEXT, 11)

    pygame.draw.rect(surf, (60, 76, 140), (228, 274, 2, 56))
    draw_text(surf, "Điều khiển:", (240, 274), GOLD, 13, True)
    for i, d in enumerate(((0, -1), (-1, 0), (0, 1), (1, 0))):
        keycap(surf, 240 + i * 18, 294, arrow=d)
    draw_text(surf, ": Di chuyển", (316, 296), TEXT, 12)
    keycap(surf, 240, 316, "Z")
    draw_text(surf, ": Nút A", (260, 318), TEXT, 12)
    keycap(surf, 312, 316, "X")
    draw_text(surf, ": Nút B", (332, 318), TEXT, 12)

    pygame.draw.rect(surf, (60, 76, 140), (388, 274, 2, 56))
    draw_text(surf, "Lưu ý chung:", (400, 274), GOLD, 13, True)
    check(surf, 400, 294)
    draw_text(surf, "Mỗi game có luật riêng.", (418, 292), TEXT, 12)
    check(surf, 400, 309)
    draw_text(surf, "Chơi vui, đừng gian lận!", (418, 307), TEXT, 12)
    pygame.draw.rect(surf, (110, 160, 255), (402, 326, 6, 6))
    perms = ", ".join(PERM_LABEL[p] for p in m["permissions"]) or "không"
    draw_text(surf, fit_text("Quyền: " + perms, 12, False, 150), (418, 322), TEXT, 12)
    draw_trophy(surf, 596, 290)


def scan_discs():
    items = []
    for p in sorted(DISC_DIR.glob("*.disc")):
        try:
            d = Disc(p)
            cover = d.read(d.manifest["cover"]) if d.manifest["cover"] else None
            items.append({"path": p, "manifest": d.manifest, "cover": cover, "error": None})
            d.close()
        except DiscError as e:
            items.append({"path": p, "manifest": None, "cover": None, "error": str(e)})
    return items


def run_menu():
    """Trả về đường dẫn đĩa được chọn, hoặc None nếu thoát."""
    screen = display.set_logical(MENU_SIZE, "Hộp đĩa", MENU_WIN)
    W, H = MENU_SIZE
    bg = build_background()
    items, sel, first = scan_discs(), 0, 0
    on_exit = not items
    covers, scaled, hit = {}, {}, []
    last_click = (None, 0.0)
    exit_rect = pygame.Rect(0, 0, 140, 35)
    exit_rect.midtop = (W // 2, 211)
    clock = pygame.time.Clock()

    def cover_of(i, w, h):
        key = str(items[i]["path"])
        if key not in covers:
            covers[key] = load_cover(items[i])
        if (key, w, h) not in scaled:
            scaled[(key, w, h)] = covers[key]
        return scaled[(key, w, h)]

    while True:
        for ev in pygame.event.get():
            if ev.type == pygame.QUIT:
                return None
            if ev.type == pygame.KEYDOWN:
                k = ev.key
                if k == pygame.K_ESCAPE:
                    return None
                elif k == pygame.K_F5:
                    items, sel, first, covers, scaled = scan_discs(), 0, 0, {}, {}
                    on_exit = not items
                elif k in (pygame.K_LEFT, pygame.K_a) and items and not on_exit:
                    sel = max(0, sel - 1)
                elif k in (pygame.K_RIGHT, pygame.K_d) and items and not on_exit:
                    sel = min(len(items) - 1, sel + 1)
                elif k in (pygame.K_DOWN, pygame.K_s):
                    on_exit = True
                elif k in (pygame.K_UP, pygame.K_w) and items:
                    on_exit = False
                elif k in (pygame.K_RETURN, pygame.K_SPACE, pygame.K_z):
                    if on_exit or not items:
                        return None
                    if items[sel]["error"] is None:
                        return items[sel]["path"]
            elif ev.type == pygame.MOUSEWHEEL and items:
                on_exit = False
                sel = max(0, min(len(items) - 1, sel - ev.y))
            elif ev.type == pygame.MOUSEBUTTONDOWN and ev.button == 1:
                pos = display.to_logical(ev.pos)
                if exit_rect.collidepoint(pos):
                    return None
                for i, r in hit:
                    if r.collidepoint(pos):
                        now = time.time()
                        if last_click[0] == i and now - last_click[1] < 0.4 and items[i]["error"] is None:
                            return items[i]["path"]          # bấm đúp = chạy
                        sel, on_exit, last_click = i, False, (i, now)
                        break

        if items:
            first = max(0, min(first, len(items) - VIS))
            if sel < first:
                first = sel
            if sel >= first + VIS:
                first = sel - VIS + 1

        t = time.time()
        display.texts.clear()
        display.images.clear()
        screen.blit(bg, (0, 0))
        draw_stars(screen, t)
        draw_title(screen)

        hit = []
        if items:
            n_vis = min(VIS, len(items) - first)
            x0 = (W - ((n_vis - 1) * STEP + CARD_W)) // 2
            for i in sorted(range(first, first + n_vis), key=lambda i: i == sel):   # đĩa chọn vẽ sau cùng
                r = pygame.Rect(x0 + (i - first) * STEP, CARD_Y, CARD_W, CARD_H)
                hit.append((i, r))
                title = items[i]["manifest"]["title"] if items[i]["manifest"] else items[i]["path"].stem
                draw_card(screen, r, title, lambda w, h, i=i: cover_of(i, w, h), i == sel and not on_exit, t)
            cy = CARD_Y + CARD_H // 2
            if first > 0:
                pygame.draw.polygon(screen, GOLD, [(x0 - 22, cy), (x0 - 12, cy - 9), (x0 - 12, cy + 9)])
            if first + VIS < len(items):
                ex = x0 + (n_vis - 1) * STEP + CARD_W
                pygame.draw.polygon(screen, GOLD, [(ex + 22, cy), (ex + 12, cy - 9), (ex + 12, cy + 9)])
        else:
            draw_text(screen, "Chưa có đĩa nào", (W // 2, 120), (255, 255, 255), 18, True, "center", 1, INK, 2)
            draw_text(screen, "Bỏ file .disc vào thư mục discs/ rồi nhấn F5", (W // 2, 148),
                      TEXT, 12, False, "center", 1, INK, 1)

        draw_exit(screen, exit_rect, on_exit, t)
        draw_panel(screen, items[sel] if items else None, cover_of(sel, 52, 40) if items else None)

        display.present()
        clock.tick(30)


def message_screen(text):
    """Hộp thoại lỗi theo phong cách pixel."""
    screen = display.set_logical(MENU_SIZE, "Hộp đĩa", MENU_WIN)
    W, H = MENU_SIZE
    screen.blit(build_background(), (0, 0))
    pr = pygame.Rect(0, 0, 460, 160)
    pr.center = (W // 2, H // 2 - 10)
    pbox(screen, pr, NAVY, (255, 120, 120), 3)
    draw_text(screen, "KHÔNG NẠP ĐƯỢC ĐĨA", (pr.centerx, pr.y + 14), (255, 130, 130), 15, True,
              "midtop", 1, INK, 1)
    for i, line in enumerate(wrap_px(text, 12, pr.w - 40)[:5]):
        draw_text(screen, line, (pr.x + 20, pr.y + 44 + i * 15), TEXT, 12)
    ok = pygame.Rect(0, 0, 80, 24)
    ok.midbottom = (pr.centerx, pr.bottom - 10)
    pbox(screen, ok, (38, 40, 110), GOLD, 3)
    draw_text(screen, "OK", ok.center, (255, 255, 255), 13, True, "center")
    display.present()
    while True:
        ev = pygame.event.wait()
        if ev.type in (pygame.QUIT, pygame.KEYDOWN, pygame.MOUSEBUTTONDOWN):
            return
        if ev.type in (pygame.VIDEORESIZE, pygame.WINDOWEXPOSED, pygame.WINDOWSIZECHANGED):
            display.present()


def play(path):
    """Chạy một đĩa. Trả về 'menu' hoặc 'quit'."""
    disc = None
    try:
        disc = Disc(path)
        return Game(disc).run()
    except (DiscError, LuaError) as e:
        print(f"Lỗi đĩa {path}: {e}", file=sys.stderr)
        message_screen(str(e))
        return "menu"
    finally:
        if disc:
            disc.close()


def main():
    pygame.init()
    try:
        pygame.mixer.init()
    except pygame.error:
        print("Cảnh báo: không có thiết bị âm thanh", file=sys.stderr)

    if len(sys.argv) > 1:
        play(Path(sys.argv[1]))
    else:
        while True:
            chosen = run_menu()
            if chosen is None or play(chosen) == "quit":
                break
    pygame.quit()


if __name__ == "__main__":
    main()
