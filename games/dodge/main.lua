-- Game mẫu "Dodge": chỉ dùng API do máy cung cấp (xem SPEC.md)

local player, blocks, score, best, spawn_timer, dead

function init()
  player = { x = SCREEN_W / 2 - 8, y = SCREEN_H - 20, w = 16, h = 10 }
  blocks = {}
  score = 0
  spawn_timer = 0
  dead = false
  best = tonumber(save_get("best")) or 0
end

local function hit(a, b)
  return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

function update(dt)
  if dead then
    if btnp("a") then init() end
    return
  end

  if btn("left")  then player.x = player.x - 140 * dt end
  if btn("right") then player.x = player.x + 140 * dt end
  player.x = math.max(0, math.min(SCREEN_W - player.w, player.x))

  score = score + dt
  spawn_timer = spawn_timer - dt
  if spawn_timer <= 0 then
    spawn_timer = math.max(0.2, 0.6 - score * 0.01)
    local w = math.random(10, 30)
    blocks[#blocks + 1] = { x = math.random(0, SCREEN_W - w), y = -12, w = w, h = 12,
                            speed = 60 + score * 2 + math.random(0, 40) }
  end

  for i = #blocks, 1, -1 do
    local b = blocks[i]
    b.y = b.y + b.speed * dt
    if b.y > SCREEN_H then
      table.remove(blocks, i)
    elseif hit(player, b) then
      dead = true
      if score > best then
        best = score
        save_set("best", best)
      end
    end
  end
end

function draw()
  clear(20, 20, 40)
  for _, b in ipairs(blocks) do rect(b.x, b.y, b.w, b.h, 230, 90, 90) end
  rect(player.x, player.y, player.w, player.h, 90, 200, 255)
  text(string.format("Điểm: %.1f   Cao nhất: %.1f", score, best), 4, 2)
  if dead then
    text("Thua rồi! Nhấn Z để chơi lại", 70, SCREEN_H / 2 - 8, 255, 220, 100)
  end
end
