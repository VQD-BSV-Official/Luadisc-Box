-- Flappy Bird 144x256 cho Hộp đĩa. Chỉ dùng API trong SPEC.md.
local W, H = SCREEN_W, SCREEN_H
local GY = H - 28                           -- mặt đất
local GAP, PW, SP, SPEED = 54, 24, 84, 56   -- khe hở, bề rộng ống, khoảng cách ống, tốc độ cuộn
local GRAV, FLAP, VMAX, BX = 640, -190, 280, 44
local floor, sin, cos, min, max, rnd = math.floor, math.sin, math.cos, math.min, math.max, math.random

-- Font pixel 3x5 (chuỗi 15 bit, đọc theo hàng)
local GL = {
  ["0"]="111101101101111", ["1"]="010110010010111", ["2"]="111001111100111", ["3"]="111001111001111",
  ["4"]="101101111001001", ["5"]="111100111001111", ["6"]="111100111101111", ["7"]="111001001001001",
  ["8"]="111101111101111", ["9"]="111101111001111",
  A="010101111101101", B="110101110101110", C="011100100100011", D="110101101101110",
  E="111100111100111", F="111100111100100", G="011100101101011", I="111010010010111",
  L="100100100100111", M="101111111101101", N="101111111111101", O="111101101101111",
  P="111101111100100", R="110101110101101", S="011100010001110", T="111010010010010",
  V="101101101101010", W="101101111111101", Y="101101010010010",
}
local OFF8 = {{-1,0},{1,0},{0,-1},{0,1},{-1,-1},{1,1},{1,-1},{-1,1}}

local function gw(s, sz) return #s * 4 * sz - sz end

local function glyphs(s, x, y, sz, r, g, b, ol)
  local n = #s
  local function pass(ox, oy, cr, cg, cb)
    for i = 1, n do
      local p = GL[s:sub(i, i)]
      if p then
        local bx = x + (i - 1) * 4 * sz + ox
        for k = 0, 14 do
          if p:byte(k + 1) == 49 then
            rect(bx + (k % 3) * sz, y + floor(k / 3) * sz + oy, sz, sz, cr, cg, cb)
          end
        end
      end
    end
  end
  if ol then
    local t = sz >= 3 and 2 or 1
    for _, o in ipairs(OFF8) do pass(o[1] * t, o[2] * t, 40, 28, 40) end
  end
  pass(0, 0, r, g, b)
end

local function ulen(s) return select(2, s:gsub("[^\128-\191]", "")) end   -- đếm ký tự UTF-8
local function ctext(s, y, r, g, b)
  local x = floor((W - ulen(s) * 6) / 2)
  text(s, x + 1, y + 1, 40, 28, 40)
  text(s, x, y, r, g, b)
end

local function mix(a, b, t) return floor(a + (b - a) * t + 0.5) end
local function mix3(c1, c2, t) return mix(c1[1], c2[1], t), mix(c1[2], c2[2], t), mix(c1[3], c2[3], t) end

local DAY_T, DUSK_T, DAY_B, DUSK_B = {72,184,236}, {36,28,88}, {196,238,250}, {252,160,104}
local STARS, CLOUDS = {}, {{10,52,1}, {70,28,1.4}, {118,76,1}, {40,104,0.8}}
for i = 1, 16 do STARS[i] = { rnd(4, W - 4), rnd(4, GY - 90) } end

local st, by, vy, pipes, score, best, off, t, th, goal, flash, dead_t, parts, newbest

-- ---------- vẽ cảnh ----------
local function sky()
  local N = 16
  local h = math.ceil(GY / N) + 1
  local tr, tg, tb = mix3(DAY_T, DUSK_T, th)
  local br, bg, bb = mix3(DAY_B, DUSK_B, th)
  for i = 0, N - 1 do
    local f = i / (N - 1)
    rect(0, floor(i * GY / N), W, h, mix(tr, br, f), mix(tg, bg, f), mix(tb, bb, f))
  end
  circle(112, 40, 10, mix3({255,236,140}, {238,236,255}, th))
  if th > 0.4 then
    for i, s in ipairs(STARS) do
      if sin(t * 3 + i) > -0.6 then rect(s[1], s[2], 1, 1, 255, 255, 255) end
    end
  end
  local cr, cg, cb = mix3({255,255,255}, {255,196,190}, th)
  for _, c in ipairs(CLOUDS) do
    local x, y, s = ((c[1] - off * 0.12 * c[3]) % (W + 60)) - 30, c[2], c[3]
    circle(x, y, 5 * s, cr, cg, cb)
    circle(x + 7 * s, y - 3 * s, 6 * s, cr, cg, cb)
    circle(x + 14 * s, y, 5 * s, cr, cg, cb)
    rect(x, y, 14 * s, 5 * s, cr, cg, cb)
  end
end

local function hills(o, base, amp, ph, r, g, b)
  for x = 0, W - 1, 3 do
    local h = floor(base + amp * sin((x + o) * 0.045 + ph) + amp * 0.5 * sin((x + o) * 0.11 + ph * 2))
    rect(x, GY - h, 3, h, r, g, b)
  end
end

local function pipe(x, y, h, cy)
  rect(x, y, PW, h, 60, 88, 28)
  rect(x + 1, y, PW - 2, h, 126, 200, 50)
  rect(x + 3, y, 4, h, 190, 240, 110)
  rect(x + PW - 7, y, 5, h, 84, 150, 36)
  rect(x - 2, cy, PW + 4, 9, 60, 88, 28)
  rect(x - 1, cy + 1, PW + 2, 7, 126, 200, 50)
  rect(x + 1, cy + 1, 4, 7, 190, 240, 110)
  rect(x + PW - 5, cy + 1, 5, 7, 84, 150, 36)
end

local function ground()
  rect(0, GY, W, H - GY, 222, 208, 130)
  rect(0, GY, W, 1, 60, 88, 28)
  rect(0, GY + 1, W, 4, 100, 180, 50)
  rect(0, GY + 5, W, 2, 70, 130, 40)
  local o = floor(off) % 16
  for i = -1, floor(W / 16) + 1 do
    local x = i * 16 - o
    rect(x, GY + 1, 8, 4, 160, 235, 90)
    rect(x + 4, GY + 10, 8, 3, 196, 180, 108)
    rect(x + 12, GY + 17, 8, 3, 196, 180, 108)
  end
end

-- Sprite chim 17x11 (K viền, Y thân, L bóng sáng, W mắt, R mỏ, O bụng); cánh vẽ riêng theo khung vỗ
local BS = {
  ".....KKKKKK......", "...KKLLLYKWWWK...", "..KLYYYYYKWWWWWK.", "..KYYYYYYKWWKKWK.",
  ".KYYYYYYYKWWKKWK.", ".KYYYYYYYYKWWWWK.", ".KYYYYYYYYYKKKKKK", ".KYYYYYYYYYKRRRRK",
  ".KYYYYYYYYYKKKKKK", ".KKYYYYYYOOKRRRK.", "..KKKKKKKKKKKKK..",
}
local BC = { K = {36,24,28}, Y = {232,216,48}, L = {252,244,200}, W = {252,252,244}, R = {240,96,80}, O = {240,152,32} }
local BR = {}   -- sprite gộp thành các đoạn ngang {x, y, dài, màu} để vẽ ít rect nhất
for y, row in ipairs(BS) do
  local x, n = 1, #row
  while x <= n do
    local c, e = row:sub(x, x), x
    while e < n and row:sub(e + 1, e + 1) == c do e = e + 1 end
    if c ~= "." then BR[#BR + 1] = { x - 1, y - 1, e - x + 1, BC[c] } end
    x = e + 1
  end
end

local function bird(x, y, dead)
  x, y = floor(x) - 8, floor(y) - 5
  for i = 1, #BR do
    local u = BR[i]
    local c = u[4]
    rect(x + u[1], y + u[2], u[3], 1, c[1], c[2], c[3])
  end
  local wy = 2 + (dead and 1 or floor(t * 14) % 3) * 2   -- cánh: lên / giữa / xuống
  rect(x + 1, y + wy, 7, 5, 36, 24, 28)
  rect(x + 2, y + wy + 1, 5, 3, 252, 246, 220)
end

-- ---------- logic ----------
local function burst(x, y, n, r, g, b, sp)
  for _ = 1, n do
    local a, v = rnd() * 6.283, rnd() * sp
    parts[#parts + 1] = { x = x, y = y, vx = cos(a) * v, vy = sin(a) * v, l = 0.35 + rnd() * 0.3, r = r, g = g, b = b }
  end
end

local function add_pipe(x, prev)
  local gy = rnd(38, GY - GAP - 30)
  if prev then gy = max(prev - 64, min(prev + 64, gy)) end   -- không lệch quá xa ống trước
  pipes[#pipes + 1] = { x = x, gy = gy, done = false }
end

function init()
  st, by, vy, score, off, dead_t, flash, goal, newbest = "ready", H / 2 - 20, 0, 0, 0, 0, 0, 0, false
  pipes, parts, t, th = {}, {}, t or 0, th or 0
  best = tonumber(save_get("best")) or 0
  add_pipe(W + 24)
end

local function flap()
  vy = FLAP
  play_sound("assets/flap.wav")
  burst(BX - 6, by + 3, 3, 255, 255, 255, 40)
end

local function die()
  st, dead_t, flash, vy = "dead", 0, 1, -90
  play_sound("assets/hit.wav")
  burst(BX, by, 16, 255, 215, 70, 110)
  if score > best then
    best, newbest = score, true
    save_set("best", best)
  end
end

function update(dt)
  t = t + dt
  th = th + max(-dt * 0.5, min(dt * 0.5, goal - th))
  flash = max(0, flash - dt * 8)
  for i = #parts, 1, -1 do
    local p = parts[i]
    p.l = p.l - dt
    if p.l <= 0 then table.remove(parts, i)
    else p.x, p.y, p.vy = p.x + p.vx * dt, p.y + p.vy * dt, p.vy + 300 * dt end
  end

  local press = btnp("a") or btnp("up") or btnp("start")
  if st ~= "dead" then off = off + SPEED * dt end

  if st == "ready" then
    by = H / 2 - 20 + sin(t * 5) * 3
    if press then st = "play"; flap() end
    return
  elseif st == "dead" then
    dead_t = dead_t + dt
    if by < GY - 6 then
      vy = min(VMAX, vy + GRAV * dt)
      by = min(GY - 6, by + vy * dt)
    end
    if dead_t > 0.7 and press then init() end
    return
  end

  if press then flap() end
  vy = min(VMAX, vy + GRAV * dt)
  by = by + vy * dt
  if by < 6 then by, vy = 6, 0 end

  for i = #pipes, 1, -1 do
    local p = pipes[i]
    p.x = p.x - SPEED * dt
    if p.x < -PW - 4 then table.remove(pipes, i) end
  end
  local last = pipes[#pipes]
  if last.x <= W + 24 - SP then add_pipe(last.x + SP, last.gy) end

  for _, p in ipairs(pipes) do
    if not p.done and p.x + PW + 2 < BX then
      p.done, score = true, score + 1
      goal = floor(score / 15) % 2                     -- đổi ngày/đêm mỗi 15 điểm
      play_sound("assets/score.wav")
    end
    if BX + 5 > p.x - 2 and BX - 5 < p.x + PW + 2 and (by - 5 < p.gy or by + 5 > p.gy + GAP) then
      return die()
    end
  end
  if by + 6 >= GY then by = GY - 6; die() end
end

-- ---------- giao diện ----------
local MEDALS = {{30, {250,196,40}, {255,236,120}}, {20, {190,196,210}, {235,238,245}}, {10, {205,127,50}, {235,170,90}}}

local function panel(y)
  rect(14, y, 116, 64, 84, 56, 71)
  rect(16, y + 2, 112, 60, 222, 216, 150)
  rect(16, y + 2, 112, 2, 242, 238, 196)
  local c1, c2 = {196,190,140}, {214,208,160}
  for _, m in ipairs(MEDALS) do
    if score >= m[1] then c1, c2 = m[2], m[3]; break end
  end
  circle(34, y + 32, 12, 84, 56, 71)
  circle(34, y + 32, 10, c1[1], c1[2], c1[3])
  circle(34, y + 32, 6, c2[1], c2[2], c2[3])
  if score >= 10 then rect(29, y + 26, 3, 3, 255, 255, 255) end

  local s, b = tostring(score), tostring(best)
  glyphs("SCORE", 56, y + 8, 1, 200, 100, 40)
  glyphs(s, 124 - gw(s, 3), y + 15, 3, 255, 255, 255, true)
  glyphs("BEST", 56, y + 36, 1, 200, 100, 40)
  glyphs(b, 124 - gw(b, 3), y + 43, 3, 255, 255, 255, true)
  if newbest then
    rect(84, y + 34, 19, 9, 230, 60, 50)
    glyphs("NEW", 86, y + 36, 1, 255, 255, 255)
  end
end

function draw()
  if flash > 0.7 then clear(255, 255, 255); return end
  sky()
  local k = th
  hills(off * 0.15, 26, 10, 0, mix3({150,214,160}, {112,70,128}, k))
  hills(off * 0.35 + 90, 14, 8, 2, mix3({96,190,110}, {70,44,96}, k))
  for _, p in ipairs(pipes) do
    local x = floor(p.x)
    pipe(x, -2, p.gy + 2, p.gy - 9)
    pipe(x, p.gy + GAP, GY - p.gy - GAP, p.gy + GAP)
  end
  ground()
  for _, p in ipairs(parts) do rect(p.x, p.y, 2, 2, p.r, p.g, p.b) end
  bird(BX, by, st == "dead")

  if st == "play" then
    local s = tostring(score)
    glyphs(s, floor((W - gw(s, 3)) / 2), 20, 3, 255, 255, 255, true)
  elseif st == "ready" then
    glyphs("FLAPPY", floor((W - gw("FLAPPY", 3)) / 2), 38, 3, 255, 255, 255, true)
    glyphs("BIRD", floor((W - gw("BIRD", 3)) / 2), 60, 3, 252, 208, 52, true)
    if floor(t * 2) % 2 == 0 then ctext("Nhấn Z để bay", 150, 255, 255, 255) end
    if best > 0 then ctext("Cao nhất: " .. best, 170, 255, 220, 100) end
  elseif dead_t > 0.35 then
    local p = min(1, (dead_t - 0.35) * 4)
    local e = (1 - p) * (1 - p)
    glyphs("GAME OVER", floor((W - gw("GAME OVER", 3)) / 2), 50 - floor(e * 40), 3, 252, 120, 50, true)
    panel(92 + floor(e * 160))
    if p >= 1 and dead_t > 0.7 and floor(t * 2) % 2 == 0 then ctext("Nhấn Z để chơi lại", 170, 255, 255, 255) end
  end
end
