# Đặc tả đĩa game — format_version 1

Máy (`machine.py`) và mọi game (`.disc`) đều phải tuân theo tài liệu này.
Muốn đổi luật → tăng `format_version`, máy phải còn đọc được đĩa cũ.

## 1. Đĩa
File `.disc` là file **zip** (đổi đuôi). Cấu trúc:

```
game.disc
├── manifest.json   (bắt buộc, ở gốc)
├── main.lua        (file điểm vào, tên theo manifest.entry)
├── cover.png       (tuỳ chọn, ảnh bìa)
└── assets/...      (ảnh .png, âm thanh .wav/.ogg, các file .lua phụ)
```

Giới hạn: tổng dung lượng giải nén ≤ 200 MB; manifest ≤ 64 KB;
đường dẫn trong đĩa không được tuyệt đối, không chứa `..` hoặc `\`.

## 2. manifest.json

| Trường | Bắt buộc | Quy tắc |
|---|---|---|
| `format_version` | có | số nguyên, 1 ≤ n ≤ phiên bản máy hỗ trợ |
| `id` | có | dạng `com.ten.game`: chữ thường, số, `-`, `_`, có ít nhất một dấu `.` |
| `title` | có | chuỗi 1–64 ký tự |
| `version` | có | dạng `số.số.số` |
| `entry` | có | file `.lua` có trong đĩa |
| `resolution` | có | `[rộng, cao]`, mỗi số 64–1920 |
| `permissions` | không | tập con của `input`, `audio`, `save` |
| `cover` | không | ảnh bìa PNG trong đĩa; khuyên dùng 106x82 (hoặc gấp đôi 212x164), không có thì máy tự vẽ bìa |
| `description` | không | chuỗi ≤ 300 ký tự |

Không khai quyền nào thì API tương ứng **không tồn tại** (gọi sẽ lỗi).

## 3. Vòng đời game
Game viết bằng Lua 5.x, **bắt buộc** định nghĩa 3 hàm toàn cục:

- `init()` — gọi một lần khi bắt đầu
- `update(dt)` — mỗi khung hình, `dt` là giây (tối đa 0.1)
- `draw()` — mỗi khung hình, sau `update`

Máy chạy 60 FPS. Mỗi lần gọi một hàm bị giới hạn 5.000.000 lệnh Lua,
vượt quá thì game bị dừng và hiện màn hình lỗi.

## 4. API máy cung cấp
Màu `r, g, b` là 0–255 (bỏ trống = trắng). Toạ độ gốc ở góc trên trái.

**Luôn có**
- `SCREEN_W`, `SCREEN_H` — kích thước màn hình theo `resolution`
- `clear(r, g, b)` — tô nền
- `rect(x, y, w, h, r, g, b)` — hình chữ nhật đặc
- `circle(x, y, bán_kính, r, g, b)`
- `text(chuỗi, x, y, r, g, b)`
- `image(đường_dẫn, x, y)` — vẽ ảnh png trong đĩa
- `time()` — số giây từ lúc game bắt đầu
- `import("ten.module")` — nạp `ten/module.lua` từ đĩa, trả về giá trị nó return
- `log(chuỗi)` — in ra console của máy (để debug)
- `exit()` — thoát về menu

**Quyền `input`**
- `btn(tên)` — đang giữ nút? `btnp(tên)` — vừa nhấn trong khung hình này?
- Tên nút: `up down left right a b start`
  (mũi tên/WASD, Z/J = a, X/K = b, Enter/Space = start)
- `Esc` luôn do máy giữ: thoát về menu.

**Quyền `audio`**
- `play_sound(đường_dẫn)` — phát .wav/.ogg trong đĩa

**Quyền `save`**
- `save_set(khoá, giá_trị)` — giá trị là chuỗi, số hoặc boolean; tối đa 64 KB mỗi game
- `save_get(khoá)` — trả về giá trị hoặc `nil`
- Lưu tại `saves/<id>.json`, mỗi game một file riêng.

## 5. Những thứ game KHÔNG được làm
Không có `os`, `io`, `debug`, `package`, `require`, `load`, `dofile`, `loadfile`.
Game không đọc/ghi file ngoài đĩa, không dùng mạng, không gọi vào Python.
