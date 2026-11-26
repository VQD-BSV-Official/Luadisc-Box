-- Rắn săn mồi 240x135 cho Hộp đĩa (cửa sổ 960x540 = scale 4 nguyên). Chỉ dùng API trong SPEC.md.
local W, H = SCREEN_W, SCREEN_H
local CS, COLS, ROWS, TOP = 8, 30, 15, 15          -- cỡ ô, số cột, số hàng, chiều cao thanh điểm
local STEP0, STEPMIN, STEPDEC = 0.15, 0.055, 0.003 -- thời gian mỗi bước: đầu, nhanh nhất, giảm mỗi con mồi
local BONUS_EVERY, BONUS_TIME = 5, 6               -- mồi vàng: cứ 5 mồi thường, tồn tại 6 giây
local floor, sin, cos, min, max, rnd = math.floor, math.sin, math.cos, math.min, math.max, math.random

local DIRS = { up = {0, -1}, down = {0, 1}, left = {-1, 0}, right = {1, 0} }
local NAMES = { "up", "down", "left", "right" }

-- Font pixel 3x5 (chuỗi 15 bit, đọc theo hàng)
local GL = {
  ["0"]="111101101101111", ["1"]="010110010010111", ["2"]="111001111100111", ["3"]="111001111001111",
  ["4"]="101101111001001", ["5"]="111100111001111", ["6"]="111100111101111", ["7"]="111001001001001",
  ["8"]="111101111101111", ["9"]="111101111001111",
  A="010101111101101", B="110101110101110", C="011100100100011", E="111100111100111",
  G="011100101101011", K="101101110101101", M="101111111101101", N="111101101101101",
  O="111101101101111", P="111101111100100", R="110101110101101", S="011100010001110",
  T="111010010010010", U="101101101101111", V="101101101101010", W="101101111111101",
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
    for _, o in ipairs(OFF8) do pass(o[1] * t, o[2] * t, 20, 30, 24) end
  end
  pass(0, 0, r, g, b)
end

local function cglyph(s, cx, y, sz, r, g, b, ol) glyphs(s, cx - floor(gw(s, sz) / 2), y, sz, r, g, b, ol) end

local function ulen(s) return select(2, s:gsub("[^\128-\191]", "")) end   -- đếm ký tự UTF-8
local function ctext(s, y, r, g, b)
  local x = floor((W - ulen(s) * 6) / 2)
  text(s, x + 1, y + 1, 20, 30, 24)
  text(s, x, y, r, g, b)
end

local function mix(a, b, f) return floor(a + (b - a) * f + 0.5) end

local snake, dir, q, food, bonus, parts
local st, score, eaten, best, acc, t, flash, dead_t, newbest, paused

-- ---------- logic ----------
local function spawn()
  local occ = {}
  for _, s in ipairs(snake) do occ[s.y * COLS + s.x] = true end
  if food then occ[food.y * COLS + food.x] = true end
  if bonus then occ[bonus.y * COLS + bonus.x] = true end
  local free = {}
  for y = 0, ROWS - 1 do
    for x = 0, COLS - 1 do
      if not occ[y * COLS + x] then free[#free + 1] = y * COLS + x end
    end
  end
  local c = free[rnd(#free)]
  return { x = c % COLS, y = floor(c / COLS) }
end

local function burst(cx, cy, n, r, g, b, sp)
  for _ = 1, n do
    local a, v = rnd() * 6.283, 10 + rnd() * sp
    parts[#parts + 1] = { x = cx, y = cy, vx = cos(a) * v, vy = sin(a) * v, l = 0.3 + rnd() * 0.4, r = r, g = g, b = b }
  end
end

local function cell_center(c) return c.x * CS + CS / 2, TOP + c.y * CS + CS / 2 end

function init()
  snake = { {x = 10, y = 7}, {x = 9, y = 7}, {x = 8, y = 7} }
  dir, q, parts, food, bonus = DIRS.right, {}, {}, nil, nil
  st, score, eaten, acc, flash, dead_t, newbest, paused = "ready", 0, 0, 0, 0, 0, false, false
  t = t or 0
  best = tonumber(save_get("best")) or 0
  food = spawn()
end

local function die()
  st, dead_t, flash = "dead", 0, 1
  play_sound("assets/die.wav")
  local cx, cy = cell_center(snake[1])
  burst(cx, cy, 20, 255, 90, 80, 70)
  if score > best then
    best, newbest = score, true
    save_set("best", best)
  end
end

local function step()
  if #q > 0 then dir = table.remove(q, 1) end
  local h = snake[1]
  local nx, ny = h.x + dir[1], h.y + dir[2]
  if nx < 0 or ny < 0 or nx >= COLS or ny >= ROWS then return die() end

  local eat = nx == food.x and ny == food.y
  local gold = bonus and nx == bonus.x and ny == bonus.y
  local grow = eat or gold
  for i = 1, grow and #snake or #snake - 1 do       -- đuôi sẽ rời đi nên không tính khi không lớn
    if snake[i].x == nx and snake[i].y == ny then return die() end
  end
  table.insert(snake, 1, { x = nx, y = ny })
  if not grow then table.remove(snake) end

  local cx, cy = cell_center({ x = nx, y = ny })
  if eat then
    score, eaten = score + 1, eaten + 1
    play_sound("assets/eat.wav")
    burst(cx, cy, 8, 255, 80, 70, 50)
    food = spawn()
    if eaten % BONUS_EVERY == 0 and not bonus then
      local c = spawn()
      bonus = { x = c.x, y = c.y, t = BONUS_TIME }
    end
  elseif gold then
    score, bonus = score + 5, nil
    play_sound("assets/bonus.wav")
    burst(cx, cy, 16, 255, 215, 60, 80)
  end
end

function update(dt)
  t = t + dt
  flash = max(0, flash - dt * 8)
  for i = #parts, 1, -1 do
    local p = parts[i]
    p.l = p.l - dt
    if p.l <= 0 then table.remove(parts, i)
    else p.x, p.y = p.x + p.vx * dt, p.y + p.vy * dt end
  end

  if st == "dead" then
    dead_t = dead_t + dt
    if dead_t > 0.6 and (btnp("a") or btnp("start")) then init() end
    return
  end

  local any = false
  for _, name in ipairs(NAMES) do                   -- hàng đợi tối đa 2 hướng, chặn quay đầu 180 độ
    if btnp(name) then any = true end
    if btnp(name) and #q < 2 then
      local d, last = DIRS[name], q[#q] or dir
      if not (d[1] == -last[1] and d[2] == -last[2]) and d ~= last then q[#q + 1] = d end
    end
  end

  if st == "ready" then
    if any or btnp("a") or btnp("start") then st = "play" end
    return
  end
  if btnp("start") then paused = not paused end
  if paused then return end

  if bonus then
    bonus.t = bonus.t - dt
    if bonus.t <= 0 then bonus = nil end
  end
  acc = acc + dt
  local iv = max(STEPMIN, STEP0 - STEPDEC * eaten)
  if btn("a") then iv = iv * 0.5 end                -- giữ Z để tăng tốc
  while acc >= iv do
    acc = acc - iv
    step()
    if st ~= "play" then break end
  end
end

-- ---------- vẽ ----------
local function field()
  rect(0, TOP, W, H - TOP, 62, 138, 72)
  for y = 0, ROWS - 1 do
    for x = y % 2, COLS - 1, 2 do rect(x * CS, TOP + y * CS, CS, CS, 70, 150, 80) end
  end
  rect(0, TOP, W, 1, 30, 80, 44)
  rect(0, H - 1, W, 1, 30, 80, 44)
  rect(0, TOP, 1, H - TOP, 30, 80, 44)
  rect(W - 1, TOP, 1, H - TOP, 30, 80, 44)
end

local function apple(c)
  local cx, cy = cell_center(c)
  circle(cx, cy + 1, 3, 40, 100, 56)
  circle(cx, cy, 3, 224, 52, 52)
  rect(cx - 2, cy - 2, 1, 1, 255, 170, 170)
  rect(cx, cy - 4, 1, 2, 110, 70, 30)
  rect(cx + 1, cy - 4, 2, 1, 96, 210, 72)
end

local function gold(c, left)
  if left < 2 and floor(t * 8) % 2 == 0 then return end   -- nhấp nháy khi sắp biến mất
  local cx, cy = cell_center(c)
  circle(cx, cy, 4, 255, 236, 140)
  circle(cx, cy, 3, 255, 196, 40)
  rect(cx - 1, cy - 2, 2, 2, 255, 255, 255)
end

local function draw_snake()
  local n = #snake
  local hurt = st == "dead" and floor(dead_t * 10) % 2 == 0
  for i = n, 1, -1 do
    local s = snake[i]
    local f = (i - 1) / max(1, n - 1)
    local r, g, b = mix(60, 30, f), mix(200, 120, f), mix(220, 180, f)
    if i % 2 == 0 then r, g, b = r - 14, g - 14, b - 10 end
    if hurt then r, g, b = 230, 80, 80 end
    local x, y = s.x * CS, TOP + s.y * CS
    rect(x, y, CS, CS, 14, 50, 70)
    rect(x + 1, y + 1, CS - 2, CS - 2, r, g, b)
    rect(x + 2, y + 2, 3, 2, min(255, r + 70), min(255, g + 50), min(255, b + 30))
  end
  local h = snake[1]
  local x, y = h.x * CS, TOP + h.y * CS
  local dx, dy = dir[1], dir[2]
  local e1x, e1y, e2x, e2y        -- hai mắt nằm về phía đang đi
  if dx ~= 0 then
    local ex = dx > 0 and 5 or 1
    e1x, e1y, e2x, e2y = x + ex, y + 1, x + ex, y + 5
  else
    local ey = dy > 0 and 5 or 1
    e1x, e1y, e2x, e2y = x + 1, y + ey, x + 5, y + ey
  end
  for _, e in ipairs({ {e1x, e1y}, {e2x, e2y} }) do
    rect(e[1], e[2], 2, 2, 255, 255, 255)
    rect(e[1] + (dx > 0 and 1 or 0), e[2] + (dy > 0 and 1 or 0), 1, 1, 20, 20, 30)
  end
  if st == "play" and floor(t * 3) % 3 == 0 then   -- lưỡi
    local tx, ty = x + 3 + dx * 5, y + 3 + dy * 5
    rect(min(tx, tx + dx), min(ty, ty + dy), dx ~= 0 and 3 or 1, dy ~= 0 and 3 or 1, 240, 60, 80)
  end
end

local function hud()
  rect(0, 0, W, TOP, 30, 34, 50)
  rect(0, TOP - 1, W, 1, 90, 100, 130)
  glyphs("SCORE", 4, 5, 1, 170, 182, 220)
  glyphs(tostring(score), 27, 2, 2, 255, 255, 255)
  local b = tostring(best)
  local bx = W - 4 - gw(b, 2)
  glyphs(b, bx, 2, 2, 255, 215, 80)
  glyphs("BEST", bx - 5 - gw("BEST", 1), 5, 1, 170, 182, 220)
  if bonus then
    circle(96, 7, 3, 255, 196, 40)
    rect(103, 4, 42, 7, 14, 18, 30)
    rect(104, 5, floor(40 * bonus.t / BONUS_TIME), 5, 255, 196, 40)
  end
end

local function box(x, y, w, h)
  rect(x, y, w, h, 20, 30, 24)
  rect(x + 1, y + 1, w - 2, h - 2, 30, 34, 50)
  rect(x + 2, y + 2, w - 4, h - 4, 40, 46, 72)
end

function draw()
  field()
  if bonus then gold(bonus, bonus.t) end
  apple(food)
  draw_snake()
  for _, p in ipairs(parts) do rect(p.x, p.y, 2, 2, p.r, p.g, p.b) end
  hud()

  if st == "ready" then
    box(40, 34, 160, 66)
    cglyph("SNAKE", W / 2, 42, 4, 120, 230, 120, true)
    if floor(t * 2) % 2 == 0 then ctext("Nhấn mũi tên để chơi", 72, 255, 255, 255) end
  elseif paused then
    box(45, 46, 150, 42)
    cglyph("PAUSE", W / 2, 54, 3, 255, 255, 255, true)
    ctext("Nhấn Enter để tiếp tục", 72, 200, 210, 240)
  elseif st == "dead" and dead_t > 0.4 then
    box(50, 26, 140, 86)
    cglyph("GAME OVER", W / 2, 32, 3, 252, 120, 50, true)
    cglyph("SCORE", 95, 56, 1, 170, 182, 220)
    cglyph(tostring(score), 95, 64, 2, 255, 255, 255, true)
    cglyph("BEST", 145, 56, 1, 170, 182, 220)
    cglyph(tostring(best), 145, 64, 2, 255, 215, 80, true)
    if newbest then
      rect(134, 80, 22, 9, 230, 60, 50)
      cglyph("NEW", 145, 82, 1, 255, 255, 255)
    end
    if dead_t > 0.6 and floor(t * 2) % 2 == 0 then ctext("Nhấn Z để chơi lại", 94, 255, 255, 255) end
  end
  if flash > 0.7 then rect(0, 0, W, H, 255, 255, 255) end
end
