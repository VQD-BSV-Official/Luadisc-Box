-- Khủng long mất mạng 240x135 cho Hộp đĩa (scale 4 nguyên). Chỉ dùng API trong SPEC.md.
local W, H = SCREEN_W, SCREEN_H
local GY, DX = 112, 22                          -- mặt đất, vị trí x cố định của khủng long
local GRAV, JV, SHORT, FALL = 880, 260, 1.3, 2  -- trọng lực, vận tốc nhảy, hệ số khi nhả nút sớm, hệ số rơi nhanh
local V0, VMAX, ACC = 95, 230, 1.8              -- tốc độ cuộn px/s: đầu, tối đa, tăng mỗi giây chơi
local MINGAP, GAPVAR = 0.8, 0.9                 -- khoảng trống giữa 2 vật cản = tốc độ * (MINGAP + rnd * GAPVAR)
local BIRD_AT, BIRD_P = 200, 0.3                -- điểm bắt đầu có chim, xác suất mỗi vật cản
local MILE, NIGHT_EVERY = 100, 3                -- mốc điểm phát tiếng ting, số mốc giữa mỗi lần đổi ngày/đêm
local floor, min, max, rnd = math.floor, math.min, math.max, math.random

-- Font pixel 3x5 (chuỗi 15 bit, đọc theo hàng)
local GL = {
  ["0"]="111101101101111", ["1"]="010110010010111", ["2"]="111001111100111", ["3"]="111001111001111",
  ["4"]="101101111001001", ["5"]="111100111001111", ["6"]="111100111101111", ["7"]="111001001001001",
  ["8"]="111101111101111", ["9"]="111101111001111",
  A="010101111101101", B="110101110101110", D="110101101101110", E="111100111100111", G="011100101101011",
  H="101101111101101", I="111010010010111", M="101111111101101", N="111101101101101", O="111101101101111",
  P="111101111100100", R="110101110101101", S="011100010001110", T="111010010010010", U="101101101101111",
  V="101101101101010", W="101101111111101",
}
local OFF8 = {{-1,0},{1,0},{0,-1},{0,1},{-1,-1},{1,1},{1,-1},{-1,1}}

-- Sprite: '#' thân, 'e' mắt, '.' trống
local HEAD = {
  "..........########..", "..........##########", "..........###e######", "..........##########",
  "..........##########", "..........#####.....", "..........#####.....", "#.........#####.....",
  "#........######.....", "##.......#######.#..", "###.....########.##.", "####...#########....",
  "#######.########....", ".##############.....", "..#############.....", "...###########......",
  "....#########.......",
}
local LEGS = {
  S = {".....###..###.......", ".....###..###.......", ".....###..###.......", ".....####.####......"},
  A = {".....###..###.......", ".....###..###.......", ".....###............", ".....####..........."},
  B = {".....###..###.......", ".....###..###.......", "..........###.......", "..........####......"},
}
local DUCK = {
  "..............########", "..............#e######", "..............########", "..............#####...",
  "#......##########.....", "##....############....", "###..#############....", "#################.....",
  ".###############......", "..#############.......",
}
local DLEGS = {
  A = {".....###..###", ".....###......"},
  B = {".....###..###", "..........###"},
}

local function comp(rows)   -- hàng chữ -> danh sách đoạn ngang {x, y, dài, ký tự}
  local out = {}
  for y, row in ipairs(rows) do
    local x, n = 1, #row
    while x <= n do
      local c, e = row:sub(x, x), x
      while e < n and row:sub(e + 1, e + 1) == c do e = e + 1 end
      if c ~= "." then out[#out + 1] = { x - 1, y - 1, e - x + 1, c } end
      x = e + 1
    end
  end
  return out
end

local function cat(a, b)
  local o = {}
  for _, v in ipairs(a) do o[#o + 1] = v end
  for _, v in ipairs(b) do o[#o + 1] = v end
  return o
end

local SP_S, SP_A, SP_B = comp(cat(HEAD, LEGS.S)), comp(cat(HEAD, LEGS.A)), comp(cat(HEAD, LEGS.B))
local SP_DA, SP_DB = comp(cat(DUCK, DLEGS.A)), comp(cat(DUCK, DLEGS.B))

-- Bảng màu ngày/đêm, nội suy theo nt (0 = ngày, 1 = đêm)
local DAY = {
  sky0 = {110,185,232}, sky1 = {226,243,250}, hill = {166,208,198}, cloud = {255,255,255},
  fg = {83,83,83}, eye = {255,255,255}, cac = {60,140,76}, cacl = {112,192,112}, cacd = {36,96,52},
  gnd = {232,216,184}, gbump = {196,178,142}, gline = {120,104,80}, hud2 = {150,160,170},
}
local NIGHT = {
  sky0 = {10,12,30}, sky1 = {44,48,92}, hill = {24,28,58}, cloud = {58,64,110},
  fg = {232,232,238}, eye = {30,30,50}, cac = {70,170,100}, cacl = {130,220,150}, cacd = {40,110,64},
  gnd = {50,46,72}, gbump = {32,30,52}, gline = {110,106,150}, hud2 = {120,124,160},
}
local P = {}
for k in pairs(DAY) do P[k] = {0, 0, 0} end

local function mixc(a, b, f) return floor(a + (b - a) * f + 0.5) end
local function pal(f)
  for k, d in pairs(DAY) do
    local n, p = NIGHT[k], P[k]
    for i = 1, 3 do p[i] = mixc(d[i], n[i], f) end
  end
end
local function C(k) local p = P[k] return p[1], p[2], p[3] end

local ox, oy = 0, 0   -- độ rung màn hình, chỉ áp dụng cho thế giới game (không áp cho HUD)
local function R(x, y, w, h, r, g, b) rect(x + ox, y + oy, w, h, r, g, b) end

local function spr(s, x, y, k)
  local fr, fg, fb = C(k)
  local er, eg, eb = C("eye")
  for i = 1, #s do
    local u = s[i]
    if u[4] == "#" then R(x + u[1], y + u[2], u[3], 1, fr, fg, fb)
    else R(x + u[1], y + u[2], u[3], 1, er, eg, eb) end
  end
end

-- ---------- chữ pixel & giao diện ----------
local function gw(s, sz) return #s * 4 * sz - sz end

local function glyphs(s, x, y, sz, r, g, b, ol)
  local n = #s
  local function pass(px, py, cr, cg, cb)
    for i = 1, n do
      local p = GL[s:sub(i, i)]
      if p then
        local bx = x + (i - 1) * 4 * sz + px
        for k = 0, 14 do
          if p:byte(k + 1) == 49 then
            rect(bx + (k % 3) * sz, y + floor(k / 3) * sz + py, sz, sz, cr, cg, cb)
          end
        end
      end
    end
  end
  if ol then
    local t2 = sz >= 3 and 2 or 1
    for _, o in ipairs(OFF8) do pass(o[1] * t2, o[2] * t2, 24, 26, 40) end
  end
  pass(0, 0, r, g, b)
end

local function cglyph(s, cx, y, sz, r, g, b, ol) glyphs(s, cx - floor(gw(s, sz) / 2), y, sz, r, g, b, ol) end

local function ulen(s) return select(2, s:gsub("[^\128-\191]", "")) end   -- đếm ký tự UTF-8
local function ctext(s, y, r, g, b)
  local x = floor((W - ulen(s) * 6) / 2)
  text(s, x + 1, y + 1, 24, 26, 40)
  text(s, x, y, r, g, b)
end

local function box(x, y, w, h)
  rect(x, y, w, h, 24, 26, 40)
  rect(x + 1, y + 1, w - 2, h - 2, 36, 40, 66)
  rect(x + 2, y + 2, w - 4, h - 4, 48, 54, 88)
end

-- biểu tượng mất sóng: 4 vạch + dấu X đỏ
local function sig(x, y)
  local r, g, b = C("fg")
  rect(x, y + 6, 2, 3, r, g, b); rect(x + 3, y + 4, 2, 5, r, g, b)
  rect(x + 6, y + 2, 2, 7, r, g, b); rect(x + 9, y, 2, 9, r, g, b)
  for i = 0, 4 do
    rect(x + 12 + i, y + 4 + i, 1, 1, 230, 50, 50)
    rect(x + 16 - i, y + 4 + i, 1, 1, 230, 50, 50)
  end
end

-- ---------- trạng thái ----------
local HILLS = { {30, 12}, {120, 16}, {215, 10} }
local BIRDY = { GY - 38, GY - 24, GY - 12 }   -- cao (đi qua dưới), giữa (phải cúi), thấp (phải nhảy)
local bumps = {}
for i = 1, 40 do bumps[i] = { rnd(0, 255), rnd(3, 20), rnd(2, 6) } end

local st, score, best, newbest, dist, spd, tp, jy, vy, air, duck
local obs, parts, clouds, stars, since, gap, ms, lastf
local t, nt, night, blink, dead_t, shake, flash, paused

function init()
  st, score, dist, spd, tp, jy, vy, air, duck = "ready", 0, 0, 0, 0, 0, 0, false, false
  obs, parts, since, gap, ms, lastf = {}, {}, 0, 150, 0, 0
  blink, dead_t, shake, flash, newbest, paused, night = 0, 0, 0, 0, false, false, false
  t, nt = t or 0, 0
  best = floor(tonumber(save_get("best")) or 0)
  clouds = {}
  for i = 1, 4 do clouds[i] = { x = rnd(W), y = 10 + rnd(40) } end
  if not stars then
    stars = {}
    for i = 1, 16 do stars[i] = { rnd(W), rnd(70) } end
  end
end

local function dust(n)
  for _ = 1, n do
    parts[#parts + 1] = { x = DX + 4 + rnd(8), y = GY - 1, vx = -20 - rnd(30), vy = -10 - rnd(25), l = 0.25 + rnd() * 0.2, c = "gbump" }
  end
end

local function die()
  st, dead_t, shake, flash = "dead", 0, 0.35, 1
  play_sound("assets/hit.wav")
  for _ = 1, 18 do
    local a = rnd() * 6.283
    parts[#parts + 1] = { x = DX + 10, y = GY - jy - 10, vx = math.cos(a) * (20 + rnd(60)),
      vy = math.sin(a) * (20 + rnd(60)) - 20, l = 0.4 + rnd() * 0.4, c = "fg" }
  end
  if score > best then
    best, newbest = score, true
    save_set("best", best)
  end
end

local function spawn()
  local o = { x = W + 4 }
  if score >= BIRD_AT and rnd() < BIRD_P then
    o.kind, o.w, o.h, o.y = 3, 16, 10, BIRDY[rnd(3)]
  else
    local big = rnd() < 0.5
    o.kind, o.tw, o.h = big and 2 or 1, big and 4 or 3, big and 19 or 13
    o.n, o.a = rnd(big and 2 or 3), rnd(0, 4)
    o.b1, o.b2 = big and 7 or 5, big and 8 or 6
    o.uw = o.tw + 6
    o.w = o.n * o.uw + (o.n - 1) * 2
  end
  return o
end

local function ov(ax, ay, aw, ah, bx, by, bw, bh)
  return ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah
end

local function collide()
  local dy = GY - jy
  for i = 1, #obs do
    local o = obs[i]
    local bx, by, bw, bh
    if o.kind == 3 then bx, by, bw, bh = o.x + 1, o.y + 2, 14, 7
    else bx, by, bw, bh = o.x + 2, GY - o.h, o.w - 4, o.h end
    if duck then
      if ov(DX + 14, dy - 12, 8, 5, bx, by, bw, bh) or ov(DX + 3, dy - 8, 15, 7, bx, by, bw, bh) then return true end
    elseif ov(DX + 10, dy - 21, 9, 8, bx, by, bw, bh) or ov(DX + 4, dy - 13, 11, 12, bx, by, bw, bh) then
      return true
    end
  end
  return false
end

local function jpress() return btnp("a") or btnp("up") or btnp("start") end
local function jhold() return btn("a") or btn("up") or btn("start") end

function update(dt)
  if st == "play" and btnp("b") then paused = not paused end
  if paused then return end
  t = t + dt
  flash = max(0, flash - dt * 8)
  shake = max(0, shake - dt)
  blink = max(0, blink - dt)
  nt = nt + ((night and 1 or 0) - nt) * min(1, dt * 1.5)

  for i = 1, #clouds do
    local c = clouds[i]
    c.x = c.x - (5 + spd * 0.1) * dt
    if c.x < -32 then c.x, c.y = W + rnd(10, 60), 10 + rnd(40) end
  end
  for i = #parts, 1, -1 do
    local p = parts[i]
    p.l = p.l - dt
    if p.l <= 0 then table.remove(parts, i)
    else p.vy = p.vy + 220 * dt; p.x, p.y = p.x + p.vx * dt, p.y + p.vy * dt end
  end

  local jp = jpress()
  if st == "dead" then
    dead_t = dead_t + dt
    if dead_t > 0.5 and jp then init() end
    return
  end
  if st == "ready" then
    if not jp then return end
    st = "play"
    if math.randomseed then math.randomseed(floor(t * 100000)) end
  end

  tp = tp + dt
  spd = min(VMAX, V0 + ACC * tp)
  dist = dist + spd * dt
  score = floor(dist / 8)
  local m = floor(score / MILE)
  if m > ms then
    ms, blink = m, 0.8
    play_sound("assets/point.wav")
    if m % NIGHT_EVERY == 0 then night = not night end
  end

  if jp and jy <= 0 then
    vy, air = JV, true
    play_sound("assets/jump.wav")
    dust(5)
  end
  if air then
    local g = GRAV
    if vy > 0 and not jhold() then g = g * SHORT end   -- nhả nút sớm: nhảy thấp
    if btn("down") then g = g * FALL end
    vy = vy - g * dt
    jy = jy + vy * dt
    if jy <= 0 then jy, vy, air = 0, 0, false; dust(4) end
  end
  duck = not air and btn("down")

  local f = floor(dist / 14)
  if f ~= lastf then
    lastf = f
    if not air then dust(1) end
  end

  for i = #obs, 1, -1 do
    local o = obs[i]
    o.x = o.x - (spd + (o.kind == 3 and 30 or 0)) * dt
    if o.x + o.w < -2 then table.remove(obs, i) end
  end
  since = since + spd * dt
  if since >= gap then
    local o = spawn()
    obs[#obs + 1] = o
    since, gap = 0, o.w + spd * (MINGAP + rnd() * GAPVAR)
  end
  if collide() then die() end
end

-- ---------- vẽ ----------
local function sky()
  local bh = math.ceil(GY / 6)
  local a, b = P.sky0, P.sky1
  for i = 0, 5 do
    local f = i / 5
    R(-4, i * bh, W + 8, bh, mixc(a[1], b[1], f), mixc(a[2], b[2], f), mixc(a[3], b[3], f))
  end
end

local function sunmoon()
  circle(196 + ox, 24 + oy, 8, mixc(255, 236, nt), mixc(214, 236, nt), mixc(84, 214, nt))
  if nt > 0.5 then
    circle(193 + ox, 22 + oy, 2, 205, 205, 188)
    circle(200 + ox, 27 + oy, 1, 205, 205, 188)
    circle(199 + ox, 20 + oy, 1, 205, 205, 188)
  end
end

local function hills()
  local r, g, b = C("hill")
  for i = 1, #HILLS do
    local h = HILLS[i]
    local cx, bh = floor((h[1] - dist * 0.15) % 320) - 40, h[2]
    for k = 0, bh - 1 do
      local w = 4 + k * 5
      R(cx - floor(w / 2), GY - bh + k, w, 1, r, g, b)
    end
  end
end

local function cloud(x, y)
  local r, g, b = C("cloud")
  R(x + 7, y, 8, 2, r, g, b); R(x + 3, y + 2, 18, 2, r, g, b); R(x, y + 4, 26, 3, r, g, b)
end

local function ground()
  R(-4, GY, W + 8, H - GY + 4, C("gnd"))
  local r, g, b = C("gbump")
  for i = 1, #bumps do
    local bp = bumps[i]
    local x = floor((bp[1] - dist) % 256)
    if x < W then R(x, GY + bp[2], bp[3], 1, r, g, b) end
  end
  R(-4, GY, W + 8, 1, C("gline"))
end

local function cactus(ux, h, tw, a1, a2)
  local y0, tx = GY - h, ux + 3
  local r, g, b = C("cac")
  R(tx, y0 + 1, tw, h - 1, r, g, b)
  R(tx + 1, y0, tw - 2, 1, r, g, b)
  R(ux, y0 + a1 - 4, 2, 5, r, g, b); R(ux, y0 + a1, 4, 2, r, g, b)                       -- tay trái
  R(ux + tw + 4, y0 + a2 - 5, 2, 6, r, g, b); R(ux + tw + 2, y0 + a2, 4, 2, r, g, b)     -- tay phải
  R(tx + 1, y0 + 2, 1, h - 4, C("cacl"))
  R(tx + tw - 1, y0 + 2, 1, h - 3, C("cacd"))
end

local function bird(o)
  local x, y = floor(o.x), o.y
  local r, g, b = C("fg")
  R(x, y + 4, 3, 1, r, g, b); R(x + 2, y + 2, 4, 4, r, g, b)
  R(x + 4, y + 3, 10, 4, r, g, b); R(x + 13, y + 2, 3, 2, r, g, b)
  R(x + 3, y + 3, 1, 1, C("eye"))
  if floor(t * 8) % 2 == 0 then
    R(x + 7, y + 2, 6, 1, r, g, b); R(x + 8, y + 1, 4, 1, r, g, b); R(x + 9, y, 2, 1, r, g, b)
  else
    R(x + 7, y + 7, 6, 1, r, g, b); R(x + 8, y + 8, 4, 1, r, g, b); R(x + 9, y + 9, 2, 1, r, g, b)
  end
end

local function dino()
  local y = GY - floor(jy)
  local run = floor(dist / 14) % 2
  R(DX + 3, GY + 2, max(4, 14 - floor(jy / 3)), 1, C("gbump"))
  if duck then
    spr(run == 0 and SP_DA or SP_DB, DX, y - 12, "fg")
  else
    spr((air or st ~= "play") and SP_S or (run == 0 and SP_A or SP_B), DX, y - 21, "fg")
  end
  if st == "dead" then   -- mắt chữ X
    local ex, ey = DX + 12, y - 20
    local r, g, b = C("eye")
    R(ex, ey, 1, 1, r, g, b); R(ex + 2, ey, 1, 1, r, g, b); R(ex + 1, ey + 1, 1, 1, r, g, b)
    R(ex, ey + 2, 1, 1, r, g, b); R(ex + 2, ey + 2, 1, 1, r, g, b)
  end
end

local function hud()
  local sc, bs = string.format("%05d", score), string.format("%05d", best)
  local x = W - 4 - gw(sc, 2)
  if blink <= 0 or floor(blink * 10) % 2 == 1 then glyphs(sc, x, 4, 2, C("fg")) end
  local bx = x - 8 - gw(bs, 2)
  glyphs(bs, bx, 4, 2, C("hud2"))
  glyphs("HI", bx - 4 - gw("HI", 2), 4, 2, C("hud2"))
end

function draw()
  pal(nt)
  if shake > 0 then ox, oy = rnd(-2, 2), rnd(-2, 2) else ox, oy = 0, 0 end
  clear(C("sky0"))
  sky()
  sunmoon()
  if nt > 0.4 then
    local r, g, b = 230, 230, 255
    for i = 1, #stars do
      if (floor(t * 2) + i) % 5 ~= 0 then R(stars[i][1], stars[i][2], 1, 1, r, g, b) end
    end
  end
  hills()
  for i = 1, #clouds do cloud(floor(clouds[i].x), clouds[i].y) end
  ground()
  for i = 1, #obs do
    local o = obs[i]
    if o.kind == 3 then bird(o)
    else
      for u = 0, o.n - 1 do
        cactus(floor(o.x) + u * (o.uw + 2), o.h, o.tw, o.b1 + (o.a + u * 2) % 5, o.b2 + (o.a + u * 3) % 5)
      end
    end
  end
  dino()
  for i = 1, #parts do
    local p = parts[i]
    R(floor(p.x), floor(p.y), 2, 2, C(p.c))
  end
  ox, oy = 0, 0
  hud()

  if st == "play" and tp < 4 and not paused then ctext("Giữ Xuống để cúi, X để tạm dừng", 118, 255, 255, 255) end
  if st == "ready" then
    box(30, 20, 180, 64)
    cglyph("DINO", W / 2, 26, 4, 120, 230, 120, true)
    ctext("Mất mạng rồi, chạy thôi!", 52, 255, 255, 255)
    if floor(t * 2) % 2 == 0 then ctext("Nhấn Z hoặc Space để nhảy", 66, 255, 230, 120) end
  elseif paused then
    box(75, 36, 90, 44)
    cglyph("PAUSE", W / 2, 44, 3, 255, 255, 255, true)
    ctext("Nhấn X để tiếp tục", 64, 200, 210, 240)
  elseif st == "dead" and dead_t > 0.3 then
    box(45, 18, 150, 68)
    cglyph("GAME OVER", W / 2, 24, 3, 252, 120, 50, true)
    ctext("Mất kết nối rồi...", 46, 255, 255, 255)
    if newbest then
      rect(100, 62, 40, 9, 230, 60, 50)
      cglyph("NEW BEST", W / 2, 64, 1, 255, 255, 255)
    end
    if dead_t > 0.5 and floor(t * 2) % 2 == 0 then ctext("Nhấn Z để thử lại", 70, 255, 230, 120) end
  end
  if flash > 0.7 then rect(0, 0, W, H, 255, 255, 255) end
end
