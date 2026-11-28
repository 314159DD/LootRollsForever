local ADDON = ...

local DEFAULTS = { point = "LEFT", relative = "LEFT", x = 60, y = 120, scale = 1, quality = 3, bg = 0, fade = 0.6 }
local WHITE = "Interface\\Buttons\\WHITE8x8"
local HOLD = 4
local NAMES_LIMIT = 5
local GAP = 12
local HEIGHT_CHOOSING, HEIGHT_RESULT, HEIGHT_FOLDED = 34, 48, 36
local GOLD = { 1, 0.84, 0.42 }
local FALL_COLS, FALL_WIDTH, FALL_STEP = 3, 110, 12
local RANK = { need = 1, greed = 2, disenchant = 3 }

local ICONS = {
  need = "Interface\\Buttons\\UI-GroupLoot-Dice-Up",
  greed = "Interface\\Buttons\\UI-GroupLoot-Coin-Up",
  pass = "Interface\\Buttons\\UI-GroupLoot-Pass-Up",
  disenchant = "Interface\\Buttons\\UI-GroupLoot-DE-Up",
}
local WORDS = { need = NEED or "Need", greed = GREED or "Greed", pass = PASS or "Pass", disenchant = ROLL_DISENCHANT or "Disenchant" }
local QUALITY_BY_COLOR = { ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4, ["ff8000"] = 5 }
local HISTORY_STATE = { [0] = "need", [1] = "need", [2] = "greed", [3] = "greed", [5] = "pass" }

local db = DEFAULTS
local root, grip, panel
local setMoving, showPanel, reset
local moving = false
local previewSize = 5

local dismiss, release, colored, preview, toggle, keep, linger

local function hover(f)
  local entry = f.hit.entry
  local fold = entry ~= nil and entry.done == true and entry.foldable == true
  f.hit:EnableMouse(not moving or fold)
  if f.hit.SetMouseClickEnabled then f.hit:SetMouseClickEnabled(fold) end
  f.dismiss:EnableMouse(not moving)
  f.list:EnableMouse(not moving)
  if not moving and f.list.SetMouseClickEnabled then f.list:SetMouseClickEnabled(false) end
  local picking = not moving and f.pick.entry ~= nil and not f.pick.entry.done
  f.pick:EnableMouse(picking)
  if picking and f.pick.SetMouseClickEnabled then f.pick:SetMouseClickEnabled(false) end
end

local function showChoices(self)
  local entry = self.entry
  if not entry or entry.gone or entry.done then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:SetText(entry.key)
  local function group(title, icon, wanted)
    local names = {}
    for _, name in ipairs(entry.players) do
      if entry.state[name].choice == wanted then names[#names + 1] = colored(entry, name) end
    end
    if #names == 0 then return end
    GameTooltip:AddLine((icon and ("|T" .. icon .. ":14|t ") or "") .. title .. " (" .. #names .. ")", GOLD[1], GOLD[2], GOLD[3])
    GameTooltip:AddLine(table.concat(names, ", "), 1, 1, 1, true)
  end
  for _, kind in ipairs({ "need", "greed", "disenchant", "pass" }) do group(WORDS[kind], ICONS[kind], kind) end
  group("Waiting", nil, nil)
  GameTooltip:Show()
end

local function showTip(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if self.link then
    GameTooltip:SetHyperlink(self.link)
  else
    GameTooltip:SetText(self.title or "")
  end
  GameTooltip:Show()
end

local function hideTip(self)
  if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
end
local entries, pool = {}, {}
local serial = 0
local patterns

local function secret(value)
  return issecretvalue ~= nil and issecretvalue(value)
end

local driver = CreateFrame("Frame")
local tweens = {}

local function ease(t)
  if t >= 1 then return 1 end
  return 1 - 2 ^ (-10 * t)
end

local function advance(_, elapsed)
  local finished
  for i = #tweens, 1, -1 do
    local tw = tweens[i]
    tw.time = tw.time + elapsed
    if tw.time >= 0 then
      local t = math.min(tw.time / tw.duration, 1)
      tw.apply(tw.from + (tw.to - tw.from) * ease(t))
      if t >= 1 then
        table.remove(tweens, i)
        if tw.done then
          finished = finished or {}
          finished[#finished + 1] = tw.done
        end
      end
    end
  end
  if finished then
    for _, done in ipairs(finished) do done() end
  end
  if #tweens == 0 then driver:SetScript("OnUpdate", nil) end
end

local function tween(key, from, to, duration, delay, apply, done)
  for i = #tweens, 1, -1 do
    if tweens[i].key == key then table.remove(tweens, i) end
  end
  tweens[#tweens + 1] = { key = key, from = from, to = to, duration = duration, time = -(delay or 0), apply = apply, done = done }
  if not delay or delay == 0 then apply(from) end
  driver:SetScript("OnUpdate", advance)
end

local function cancel(prefix)
  for i = #tweens, 1, -1 do
    if tweens[i].key:sub(1, #prefix) == prefix then table.remove(tweens, i) end
  end
end

local function fade(key, region, to, duration, delay, done)
  tween(key, region:GetAlpha(), to, duration, delay, function(value) region:SetAlpha(value) end, done)
end

local function text(parent, size)
  local fs = parent:CreateFontString(nil, "OVERLAY")
  fs:SetFont(STANDARD_TEXT_FONT, size, "OUTLINE")
  fs:SetShadowColor(0, 0, 0, 1)
  fs:SetShadowOffset(1, -1)
  fs:SetJustifyH("LEFT")
  return fs
end

local function savePosition()
  local point, _, relative, x, y = root:GetPoint()
  db.point, db.relative, db.x, db.y = point, relative, x, y
end

local function setScale(scale)
  scale = math.max(0.5, math.min(2.5, scale))
  local point, _, relative, x, y = root:GetPoint()
  local factor = root:GetScale() / scale
  root:SetScale(scale)
  root:ClearAllPoints()
  root:SetPoint(point, UIParent, relative, x * factor, y * factor)
  db.scale = scale
  savePosition()
end

local function ensureRoot()
  if root then return end
  root = CreateFrame("Frame", "LootRollsForeverAnchor", UIParent)
  root:SetSize(320, HEIGHT_RESULT)
  root:SetPoint(db.point, UIParent, db.relative or db.point, db.x, db.y)
  root:SetScale(db.scale)
  root:SetFrameStrata("MEDIUM")
  root:SetMovable(true)
  root:SetClampedToScreen(true)
  grip = CreateFrame("Frame", nil, root)
  grip:SetPoint("TOPLEFT", root, "TOPLEFT", -6, 5)
  grip:SetSize(332, 58)
  grip:SetFrameLevel(root:GetFrameLevel() + 50)
  grip:EnableMouse(false)
  grip:RegisterForDrag("LeftButton")
  grip:SetScript("OnDragStart", function() root:StartMoving() end)
  grip:SetScript("OnDragStop", function()
    root:StopMovingOrSizing()
    savePosition()
  end)
end

local function gradient(tex, alpha)
  if CreateColor and tex.SetGradient then
    tex:SetGradient("HORIZONTAL", CreateColor(0, 0, 0, alpha), CreateColor(0, 0, 0, 0))
  elseif tex.SetGradientAlpha then
    tex:SetGradientAlpha("HORIZONTAL", 0, 0, 0, alpha, 0, 0, 0, 0)
  end
end

local function backdrop(entry)
  local f = entry.frame
  local alpha = db.bg
  if alpha <= 0 then
    f.bgSolid:Hide()
    f.bgFade:Hide()
    return
  end
  local total = entry.width + 6
  local fadeWidth = total * db.fade
  local solidWidth = total - fadeWidth
  local height = entry.bgHeight
  f.bgSolid:SetHeight(height)
  f.bgFade:SetHeight(height)
  f.bgSolid:SetWidth(math.max(solidWidth, 0.01))
  f.bgFade:SetWidth(math.max(fadeWidth, 0.01))
  if solidWidth >= 0.5 then
    f.bgSolid:SetVertexColor(0, 0, 0, alpha)
    f.bgSolid:Show()
  else
    f.bgSolid:Hide()
  end
  if fadeWidth >= 0.5 then
    gradient(f.bgFade, alpha)
    f.bgFade:Show()
  else
    f.bgFade:Hide()
  end
end

local function backdrops()
  for _, entry in ipairs(entries) do backdrop(entry) end
end

local function measure(entry)
  local f = entry.frame
  local widest = 38 + f.name:GetStringWidth()
  if entry.done then
    widest = math.max(widest, 38 + 16 + 4 + f.winner:GetStringWidth() + 6 + 30 + (entry.foldable and not entry.open and 40 or 0), 38 + f.rest:GetStringWidth())
    widest = math.max(widest, 38 + (entry.open and entry.fallWidth or 0))
  else
    widest = math.max(widest, 38 + (entry.choosingWidth or 0))
  end
  entry.width = math.max(320, widest + 16)
end

local function acquire()
  local f = table.remove(pool)
  if not f then
    f = CreateFrame("Frame", nil, root)
    f:SetSize(320, HEIGHT_CHOOSING)
    f.bgSolid = f:CreateTexture(nil, "BACKGROUND", nil, -8)
    f.bgSolid:SetTexture(WHITE)
    f.bgSolid:SetPoint("TOPLEFT", f, "TOPLEFT", -6, 5)
    f.bgFade = f:CreateTexture(nil, "BACKGROUND", nil, -8)
    f.bgFade:SetTexture(WHITE)
    f.bgFade:SetPoint("TOPLEFT", f.bgSolid, "TOPRIGHT", 0, 0)
    f.border = f:CreateTexture(nil, "BACKGROUND")
    f.border:SetSize(30, 30)
    f.border:SetPoint("TOPLEFT", 0, 0)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(28, 28)
    f.icon:SetPoint("TOPLEFT", 1, -1)
    f.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    f.name = text(f, 14)
    f.name:SetPoint("TOPLEFT", 38, 0)
    f.hit = CreateFrame("Frame", nil, f)
    f.hit:SetPoint("TOPLEFT", 34, 0)
    f.hit:SetHeight(18)
    f.hit:SetFrameLevel(root:GetFrameLevel() + 60)
    f.hit:SetScript("OnEnter", function(self)
      keep()
      showTip(self)
    end)
    f.hit:SetScript("OnLeave", function(self)
      hideTip(self)
      linger(2)
    end)
    f.hit:SetScript("OnMouseUp", function(self, button)
      if button == "LeftButton" and self.entry then toggle(self.entry) end
    end)
    f.check = f:CreateTexture(nil, "OVERLAY")
    f.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    f.check:SetSize(30, 30)
    f.check:SetPoint("TOPLEFT", 0, 0)
    f.dismiss = CreateFrame("Button", nil, f)
    f.dismiss:SetSize(30, 30)
    f.dismiss:SetPoint("TOPLEFT", 0, 0)
    f.dismiss:SetScript("OnEnter", function(self)
      f.check:Show()
      f.icon:SetVertexColor(0.35, 0.35, 0.35)
      showTip(self)
    end)
    f.dismiss:SetScript("OnLeave", function(self)
      f.check:Hide()
      f.icon:SetVertexColor(1, 1, 1)
      hideTip(self)
    end)
    f.dismiss:SetScript("OnClick", function(self) dismiss(self.entry) end)
    f.choosing = CreateFrame("Frame", nil, f)
    f.choosing:SetSize(280, 14)
    f.pick = CreateFrame("Frame", nil, f.choosing)
    f.pick:SetAllPoints(f.choosing)
    f.pick:SetScript("OnEnter", showChoices)
    f.pick:SetScript("OnLeave", hideTip)
    f.counts = text(f.choosing, 11)
    f.counts:SetPoint("LEFT", 0, 0)
    f.slots = {}
    f.result = CreateFrame("Frame", nil, f)
    f.result:SetSize(280, 30)
    f.winIcon = f.result:CreateTexture(nil, "ARTWORK")
    f.winIcon:SetSize(16, 16)
    f.winIcon:SetPoint("TOPLEFT", 0, 0)
    f.winner = text(f.result, 15)
    f.winner:SetPoint("LEFT", f.winIcon, "RIGHT", 4, 0)
    f.roll = text(f.result, 15)
    f.roll:SetPoint("LEFT", f.winner, "RIGHT", 6, 0)
    f.roll:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    f.rest = text(f.result, 10)
    f.rest:SetPoint("TOPLEFT", 0, -19)
    f.rest:SetTextColor(0.8, 0.8, 0.8)
    f.more = text(f.result, 10)
    f.more:SetPoint("LEFT", f.roll, "RIGHT", 8, 0)
    f.more:SetTextColor(0.6, 0.6, 0.6)
    f.grid = CreateFrame("Frame", nil, f.result)
    f.grid:SetSize(1, 1)
    f.grid:SetPoint("TOPLEFT", 0, -20)
    f.cells = {}
    f.list = CreateFrame("Frame", nil, f.result)
    f.list:SetPoint("TOPLEFT", 0, 2)
    f.list:SetScript("OnEnter", function(self)
      local entry = self.entry
      if not entry or entry.gone then return end
      keep()
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(entry.key)
      local shown = {}
      local function line(name, r, g, b)
        shown[name] = true
        local state = entry.state[name]
        local icon = state.choice and ("|T%s:14|t "):format(ICONS[state.choice]) or ""
        local right = state.roll or (state.choice and WORDS[state.choice]) or "no choice"
        GameTooltip:AddDoubleLine(icon .. colored(entry, name), right, 1, 1, 1, r, g, b)
      end
      if entry.winner then line(entry.winner, GOLD[1], GOLD[2], GOLD[3]) end
      for _, name in ipairs(entry.ranked or {}) do line(name, 1, 1, 1) end
      for _, kind in ipairs({ "need", "greed", "disenchant", "pass" }) do
        for _, name in ipairs(entry.players) do
          if not shown[name] and entry.state[name].choice == kind then line(name, 0.75, 0.75, 0.75) end
        end
      end
      for _, name in ipairs(entry.players) do
        if not shown[name] then line(name, 0.5, 0.5, 0.5) end
      end
      GameTooltip:Show()
    end)
    f.list:SetScript("OnLeave", function(self)
      hideTip(self)
      linger(2)
    end)
  end
  f:SetAlpha(0)
  f.bgSolid:Hide()
  f.bgFade:Hide()
  f.choosing:SetAlpha(1)
  f.choosing:ClearAllPoints()
  f.choosing:SetPoint("TOPLEFT", f, "TOPLEFT", 38, -18)
  f.result:SetAlpha(0)
  f.result:ClearAllPoints()
  f.result:SetPoint("TOPLEFT", f, "TOPLEFT", 38, -24)
  f.rest:SetAlpha(0)
  f.rest:SetText("")
  f.check:Hide()
  f.icon:SetVertexColor(1, 1, 1)
  for _, c in ipairs(f.cells) do c:Hide() end
  f.grid:SetAlpha(1)
  f.more:SetText("")
  f.hit.entry = nil
  f.list:Hide()
  f.list.entry = nil
  f.roll:SetText("")
  f.counts:SetText("")
  for _, slot in ipairs(f.slots) do
    slot.icon:Hide()
    slot.label:Hide()
  end
  f:Show()
  return f
end

local function slot(f, i)
  local s = f.slots[i]
  if not s then
    s = { icon = f.choosing:CreateTexture(nil, "ARTWORK"), label = text(f.choosing, 11) }
    s.icon:SetSize(13, 13)
    f.slots[i] = s
  end
  return s
end

local function place(entry)
  entry.frame:SetPoint("TOPLEFT", root, "TOPLEFT", entry.x, entry.y)
end

local function restack()
  local y = 0
  for _, entry in ipairs(entries) do
    if entry.targetY ~= y then
      entry.targetY = y
      tween(entry.id .. "y", entry.y or y, y, 0.45, 0, function(value)
        entry.y = value
        place(entry)
      end)
    end
    y = y - (entry.height + GAP)
  end
  if grip then grip:SetHeight(math.max(58, -y - GAP)) end
end

local function held()
  for _, entry in ipairs(entries) do
    if entry.hold and not entry.gone then return true end
  end
  return false
end

function release(entry)
  for i, other in ipairs(entries) do
    if other == entry then
      table.remove(entries, i)
      break
    end
  end
  cancel(entry.id)
  entry.gone = true
  hideTip(entry.frame.hit)
  hideTip(entry.frame.dismiss)
  hideTip(entry.frame.list)
  hideTip(entry.frame.pick)
  entry.frame.pick.entry = nil
  entry.frame.hit.entry = nil
  entry.frame:Hide()
  pool[#pool + 1] = entry.frame
  restack()
  if moving and entry.hold and not held() then
    C_Timer.After(0.4, function()
      if moving and not held() then preview() end
    end)
  end
end

function setMoving(on)
  if on == moving then return end
  moving = on
  grip:EnableMouse(on)
  GameTooltip:Hide()
  for _, entry in ipairs(entries) do hover(entry.frame) end
  if on then
    showPanel()
    preview()
  else
    for _, entry in ipairs(entries) do
      if entry.preview then dismiss(entry) end
    end
    if panel then panel:Hide() end
  end
end

function colored(entry, name)
  local color = RAID_CLASS_COLORS and RAID_CLASS_COLORS[entry.class[name] or ""]
  if not color then return name end
  return ("|cff%02x%02x%02x%s|r"):format(color.r * 255, color.g * 255, color.b * 255, name)
end

local function drawChoosing(entry, changed)
  local f = entry.frame
  if #entry.players > 0 and #entry.players <= NAMES_LIMIT then
    f.counts:SetText("")
    local x = 0
    for i, name in ipairs(entry.players) do
      local s = slot(f, i)
      local choice = entry.state[name].choice
      s.label:SetText(colored(entry, name))
      s.icon:ClearAllPoints()
      s.icon:SetPoint("LEFT", f.choosing, "LEFT", x, 0)
      s.label:ClearAllPoints()
      s.label:SetPoint("LEFT", f.choosing, "LEFT", x + 15, 0)
      s.icon:Show()
      s.label:Show()
      if choice then s.icon:SetTexture(ICONS[choice]) end
      if name == changed then
        fade(entry.id .. "slot" .. i, s.label, 1, 0.35)
        fade(entry.id .. "pick" .. i, s.icon, 1, 0.35)
      elseif not choice then
        s.label:SetAlpha(0.3)
        s.icon:SetAlpha(0)
      end
      x = x + 15 + s.label:GetStringWidth() + 10
    end
    for i = #entry.players + 1, #f.slots do
      f.slots[i].icon:Hide()
      f.slots[i].label:Hide()
    end
    entry.choosingWidth = x - 10
    measure(entry)
    backdrop(entry)
    return
  end
  for _, s in ipairs(f.slots) do
    s.icon:Hide()
    s.label:Hide()
  end
  local count = { need = 0, greed = 0, pass = 0, disenchant = 0 }
  local waiting = 0
  for _, name in ipairs(entry.players) do
    local choice = entry.state[name].choice
    if choice then count[choice] = count[choice] + 1 else waiting = waiting + 1 end
  end
  local parts = {}
  for _, kind in ipairs({ "need", "greed", "disenchant", "pass" }) do
    if count[kind] > 0 then parts[#parts + 1] = ("|T%s:14|t %d"):format(ICONS[kind], count[kind]) end
  end
  if waiting > 0 then parts[#parts + 1] = ("|cff999999%d waiting|r"):format(waiting) end
  f.counts:SetText(table.concat(parts, "   "))
  entry.choosingWidth = f.counts:GetStringWidth()
  measure(entry)
  backdrop(entry)
end

local function roster()
  local list, class = {}, {}
  local function add(unit)
    local name = UnitName(unit)
    if not name or secret(name) or class[name] then return end
    local _, file = UnitClass(unit)
    list[#list + 1] = name
    class[name] = (not secret(file)) and file or ""
  end
  add("player")
  if IsInRaid and IsInRaid() then
    for i = 1, GetNumGroupMembers() do add("raid" .. i) end
  else
    for i = 1, 4 do add("party" .. i) end
  end
  return list, class
end

local function start(name, link, quality, texture, seconds, players, class, hold)
  ensureRoot()
  serial = serial + 1
  if not players then players, class = roster() end
  local entry = {
    id = "e" .. serial .. ":", key = name, link = link, players = players, class = class, state = {},
    frame = acquire(), x = -14, height = HEIGHT_CHOOSING, bgHeight = HEIGHT_CHOOSING + 10, width = 320, hold = hold,
  }
  if hold then entry.preview = true end
  for _, player in ipairs(players) do entry.state[player] = {} end
  local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality] or { r = 1, g = 1, b = 1 }
  local f = entry.frame
  f.border:SetColorTexture(color.r, color.g, color.b, 1)
  f.icon:SetTexture(texture or "Interface\\Icons\\INV_Misc_QuestionMark")
  f.name:SetText(name)
  f.name:SetTextColor(color.r, color.g, color.b)
  f.hit.link, f.hit.title, f.hit.entry = link, name, entry
  f.dismiss.link, f.dismiss.title, f.dismiss.entry = link, name, entry
  f.pick.entry = entry
  f.hit:SetWidth(8 + f.name:GetStringWidth())
  hover(f)
  entries[#entries + 1] = entry
  drawChoosing(entry)
  restack()
  fade(entry.id .. "in", f, 1, 0.5)
  tween(entry.id .. "x", -14, 0, 0.6, 0, function(value)
    entry.x = value
    place(entry)
  end)
  if not hold then
    tween(entry.id .. "expire", 0, 1, 0.6, (seconds or 60) + 20, function(value)
      f:SetAlpha(1 - value)
    end, function() release(entry) end)
  end
  return entry
end

local function resolve(entry, name)
  if entry.state[name] then return name end
  local lower = name:lower()
  for _, known in ipairs(entry.players) do
    if known:lower() == lower then return known end
  end
  for _, known in ipairs(entry.players) do
    if lower:find(known:lower(), 1, true) then return known end
  end
  return name
end

local function player(entry, name, class)
  name = resolve(entry, name)
  if not entry.state[name] then
    entry.state[name] = {}
    entry.players[#entry.players + 1] = name
    entry.class[name] = class or ""
  elseif class and entry.class[name] == "" then
    entry.class[name] = class
  end
  return entry.state[name]
end

local function choose(entry, name, choice, class)
  if entry.gone then return end
  name = resolve(entry, name)
  local state = player(entry, name, class)
  if state.choice == choice then return end
  state.choice = choice
  if not entry.done then
    drawChoosing(entry, name)
    if GameTooltip:GetOwner() == entry.frame.pick then showChoices(entry.frame.pick) end
  end
end

local function resize(entry)
  local h0, w0 = entry.bgHeight, entry.width
  measure(entry)
  local h1, w1 = entry.height + 10, entry.width
  tween(entry.id .. "bg", 0, 1, 0.45, 0, function(t)
    entry.bgHeight = h0 + (h1 - h0) * t
    entry.width = w0 + (w1 - w0) * t
    backdrop(entry)
  end)
  restack()
end

local function cell(f, i)
  local c = f.cells[i]
  if not c then
    c = CreateFrame("Frame", nil, f.grid)
    c:SetSize(FALL_WIDTH, FALL_STEP)
    c.icon = c:CreateTexture(nil, "ARTWORK")
    c.icon:SetSize(10, 10)
    c.icon:SetPoint("LEFT", 0, 0)
    c.roll = text(c, 10)
    c.roll:SetPoint("LEFT", 12, 0)
    c.roll:SetWidth(21)
    c.roll:SetJustifyH("RIGHT")
    c.name = text(c, 10)
    c.name:SetPoint("LEFT", 37, 0)
    c.name:SetWidth(FALL_WIDTH - 43)
    c.name:SetWordWrap(false)
    f.cells[i] = c
  end
  return c
end

local function fold(entry, open, delay)
  local f = entry.frame
  entry.open = open
  entry.height = open and (46 + entry.rows * FALL_STEP) or HEIGHT_FOLDED
  f.more:SetText(open and "" or ("+" .. entry.cells))
  f.list:SetSize(math.max(260, open and entry.fallWidth or 0), open and (entry.rows * FALL_STEP + 24) or 22)
  cancel(entry.id .. "grid")
  cancel(entry.id .. "fall")
  if open then
    f.grid:SetAlpha(1)
    for i = 1, entry.cells do
      local c = f.cells[i]
      c:SetAlpha(0)
      c:ClearAllPoints()
      c:SetPoint("TOPLEFT", f.grid, "TOPLEFT", c.x, c.y + 16)
      c:Show()
      tween(entry.id .. "fall" .. i, 0, 1, 0.5, delay + (c.line + 1) * 0.07, function(value)
        c:SetAlpha(value)
        c:SetPoint("TOPLEFT", f.grid, "TOPLEFT", c.x, c.y + 16 * (1 - value))
      end)
    end
  else
    fade(entry.id .. "grid", f.grid, 0, 0.25, 0, function()
      for i = 1, entry.cells do f.cells[i]:Hide() end
    end)
  end
end

function toggle(entry)
  if entry.gone or not entry.done or not entry.foldable then return end
  if not entry.open then
    for _, other in ipairs(entries) do
      if other ~= entry and other.open and not other.gone then
        fold(other, false, 0)
        resize(other)
      end
    end
  end
  fold(entry, not entry.open, 0)
  resize(entry)
end

function keep()
  for _, entry in ipairs(entries) do
    if entry.done and not entry.gone and not entry.hold then
      cancel(entry.id .. "out")
      entry.frame:SetAlpha(1)
    end
  end
end

function linger(delay)
  for _, entry in ipairs(entries) do
    if entry.done and not entry.gone and not entry.hold then
      fade(entry.id .. "out", entry.frame, 0, 0.6, delay, function() release(entry) end)
    end
  end
end

local function finish(entry, winner, roll, choice)
  if entry.done or entry.gone then return end
  entry.done = true
  local f = entry.frame
  hideTip(f.pick)
  f.pick:EnableMouse(false)
  cancel(entry.id .. "expire")
  local state = winner and player(entry, winner) or {}
  roll = roll or state.roll
  choice = choice or state.choice or "greed"
  if winner then
    f.winIcon:SetTexture(ICONS[choice])
    f.winIcon:Show()
    f.winner:SetText(colored(entry, winner))
  else
    f.winIcon:SetTexture(ICONS.pass)
    f.winner:SetText("|cffbbbbbbEveryone passed|r")
  end
  local others = {}
  for _, name in ipairs(entry.players) do
    local other = entry.state[name]
    if name ~= winner and other.roll then others[#others + 1] = name end
  end
  table.sort(others, function(a, b)
    local ra, rb = RANK[entry.state[a].choice] or 2, RANK[entry.state[b].choice] or 2
    if ra ~= rb then return ra < rb end
    return entry.state[a].roll > entry.state[b].roll
  end)
  local rows = 0
  if #entry.players > NAMES_LIMIT then
    rows = math.ceil(#others / FALL_COLS)
    for i, name in ipairs(others) do
      local c = cell(f, i)
      local other = entry.state[name]
      c.icon:SetTexture(ICONS[other.choice or "greed"])
      c.roll:SetText(other.roll)
      c.name:SetText(colored(entry, name))
      c.line = (i - 1) % rows
      c.x, c.y = math.floor((i - 1) / rows) * FALL_WIDTH, -c.line * FALL_STEP
      c:Hide()
    end
    entry.cells, entry.rows = #others, rows
    entry.fallWidth = rows > 0 and math.ceil(#others / rows) * FALL_WIDTH or 0
    entry.foldable = rows > 0
    f.rest:SetText("")
    entry.winner, entry.ranked = winner, others
    f.list.entry = entry
    f.list:SetSize(260, 22)
    f.list:Show()
    if rows > 0 then
      local open = true
      for _, other in ipairs(entries) do
        if other ~= entry and other.open and not other.gone then open = false end
      end
      fold(entry, open, 0.6)
    else
      entry.height = HEIGHT_FOLDED
    end
    hover(f)
  else
    local parts = {}
    for i = 1, math.min(#others, 4) do
      local other = entry.state[others[i]]
      local part = colored(entry, others[i]) .. " " .. other.roll
      if other.choice and other.choice ~= choice then part = part .. " " .. WORDS[other.choice]:lower() end
      parts[#parts + 1] = part
    end
    for _, kind in ipairs({ "need", "greed", "disenchant", "pass" }) do
      for _, name in ipairs(entry.players) do
        local other = entry.state[name]
        if #parts < 4 and name ~= winner and not other.roll and other.choice == kind then
          parts[#parts + 1] = colored(entry, name) .. " |cff999999" .. WORDS[kind]:lower() .. "|r"
        end
      end
    end
    f.rest:SetText(table.concat(parts, "   "))
    entry.height = HEIGHT_RESULT
    entry.winner, entry.ranked = winner, others
    f.list.entry = entry
    f.list:SetSize(260, 36)
    f.list:Show()
    hover(f)
  end
  resize(entry)
  fade(entry.id .. "choosing", f.choosing, 0, 0.3)
  tween(entry.id .. "result", 0, 1, 0.5, 0.25, function(value)
    f.result:SetAlpha(value)
    f.result:SetPoint("TOPLEFT", f, "TOPLEFT", 38, -24 + 6 * value)
  end)
  if winner and roll then
    tween(entry.id .. "roll", 1, roll, 0.9, 0.3, function(value)
      f.roll:SetText(math.floor(value + 0.5))
    end)
  end
  fade(entry.id .. "rest", f.rest, 1, 0.5, 1)
  if not entry.hold then
    fade(entry.id .. "out", f, 0, 0.6, HOLD + 1.2 + rows * 0.07, function() release(entry) end)
  end
end

local ignored = {}

function dismiss(entry)
  if entry.gone then return end
  entry.gone = true
  if not entry.done and not entry.preview then ignored[entry.key] = GetTime() + 300 end
  cancel(entry.id)
  fade(entry.id .. "out", entry.frame, 0, 0.25, 0, function() release(entry) end)
end

local function bare(message)
  return (message:gsub("^|H[^|]*|h%[.-%]|h:%s*", ""))
end

local function clean(name)
  name = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H[^|]*|h(.-)|h", "%1"):gsub("[%[%]]", "")
  return strtrim(name):match("^[^%s%-]+")
end

local function compile(format)
  format = bare(format)
  local order, n = {}, 0
  local pattern = format:gsub("%%(%d*)%$?([sd])", function(position, kind)
    n = n + 1
    order[n] = tonumber(position) or n
    return kind == "d" and "\1" or "\2"
  end)
  pattern = pattern:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
  pattern = pattern:gsub("\1", "(%%d+)"):gsub("\2", "(.+)")
  return "^" .. pattern .. "$", order
end

local MESSAGES = {
  { "LOOT_ROLL_ALL_PASSED", "passed", item = 1 },
  { "LOOT_ROLL_YOU_WON_NO_SPAM_NEED", "won", self = true, roll = 1, item = 2, choice = "need" },
  { "LOOT_ROLL_YOU_WON_NO_SPAM_GREED", "won", self = true, roll = 1, item = 2, choice = "greed" },
  { "LOOT_ROLL_YOU_WON_NO_SPAM_DE", "won", self = true, roll = 1, item = 2, choice = "disenchant" },
  { "LOOT_ROLL_WON_NO_SPAM_NEED", "won", name = 1, roll = 2, item = 3, choice = "need" },
  { "LOOT_ROLL_WON_NO_SPAM_GREED", "won", name = 1, roll = 2, item = 3, choice = "greed" },
  { "LOOT_ROLL_WON_NO_SPAM_DE", "won", name = 1, roll = 2, item = 3, choice = "disenchant" },
  { "LOOT_ROLL_ROLLED_NEED", "roll", roll = 1, item = 2, name = 3, choice = "need" },
  { "LOOT_ROLL_ROLLED_GREED", "roll", roll = 1, item = 2, name = 3, choice = "greed" },
  { "LOOT_ROLL_ROLLED_DE", "roll", roll = 1, item = 2, name = 3, choice = "disenchant" },
  { "LOOT_ROLL_NEED_SELF", "choice", self = true, item = 1, choice = "need" },
  { "LOOT_ROLL_GREED_SELF", "choice", self = true, item = 1, choice = "greed" },
  { "LOOT_ROLL_DISENCHANT_SELF", "choice", self = true, item = 1, choice = "disenchant" },
  { "LOOT_ROLL_PASSED_SELF_AUTO", "choice", self = true, item = 1, choice = "pass" },
  { "LOOT_ROLL_PASSED_SELF", "choice", self = true, item = 1, choice = "pass" },
  { "LOOT_ROLL_NEED", "choice", name = 1, item = 2, choice = "need" },
  { "LOOT_ROLL_GREED", "choice", name = 1, item = 2, choice = "greed" },
  { "LOOT_ROLL_DISENCHANT", "choice", name = 1, item = 2, choice = "disenchant" },
  { "LOOT_ROLL_PASSED_AUTO_FEMALE", "choice", name = 1, item = 2, choice = "pass" },
  { "LOOT_ROLL_PASSED_AUTO", "choice", name = 1, item = 2, choice = "pass" },
  { "LOOT_ROLL_PASSED", "choice", name = 1, item = 2, choice = "pass" },
  { "LOOT_ROLL_YOU_WON", "won", self = true, item = 1 },
  { "LOOT_ROLL_WON", "won", name = 1, item = 2 },
}

local function read(message)
  if not patterns then
    patterns = {}
    for _, spec in ipairs(MESSAGES) do
      local format = _G[spec[1]]
      if type(format) == "string" then
        local pattern, order = compile(format)
        patterns[#patterns + 1] = { pattern = pattern, order = order, spec = spec }
      end
    end
  end
  message = bare(message)
  for _, entry in ipairs(patterns) do
    local captures = { message:match(entry.pattern) }
    if captures[1] then
      local args = {}
      for i, value in ipairs(captures) do args[entry.order[i]] = value end
      local spec = entry.spec
      local name = spec.self and UnitName("player") or (spec.name and args[spec.name])
      return spec[2], name and clean(name), args[spec.item], spec.roll and tonumber(args[spec.roll]), spec.choice
    end
  end
end

local function find(item, name)
  local key = item:match("%[(.-)%]") or item
  local fallback
  for _, entry in ipairs(entries) do
    if entry.key == key and not entry.done then
      if not name or not (entry.state[name] and entry.state[name].choice) then return entry end
      fallback = fallback or entry
    end
  end
  if fallback then return fallback end
  if ignored[key] and GetTime() < ignored[key] then return end
  local _, link, quality, _, _, _, _, _, _, texture = GetItemInfo(item)
  if not quality then
    quality = tonumber(item:match("|cnIQ(%d+):"))
    local color = not quality and item:match("|c%x%x(%x%x%x%x%x%x)")
    if color then quality = QUALITY_BY_COLOR[color:lower()] end
  end
  if not quality or quality < db.quality then return end
  return start(key, link or item, quality, texture)
end

local function onChat(message)
  if type(message) ~= "string" or secret(message) then return end
  local kind, name, item, roll, choice = read(message)
  if not kind or not item then return end
  local entry = find(item, kind == "choice" and name or nil)
  if not entry then return end
  if kind == "choice" then
    choose(entry, name, choice)
  elseif kind == "roll" then
    local state = player(entry, name)
    state.roll = roll
    if not state.choice then choose(entry, name, choice) end
  elseif kind == "won" then
    finish(entry, name, roll, choice)
  else
    finish(entry)
  end
end

local function onHistory(encounterID, lootListID)
  if not (C_LootHistory and C_LootHistory.GetSortedInfoForDrop) then return end
  local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, encounterID, lootListID)
  if not ok or type(info) ~= "table" or type(info.itemHyperlink) ~= "string" or secret(info.itemHyperlink) then return end
  local entry = find(info.itemHyperlink)
  if not entry then return end
  local winner
  for _, rolled in ipairs(info.rollInfos or {}) do
    if type(rolled.playerName) == "string" and not secret(rolled.playerName) then
      local name = clean(rolled.playerName)
      local choice = HISTORY_STATE[rolled.state]
      local state = player(entry, name, rolled.playerClass)
      if type(rolled.roll) == "number" then state.roll = rolled.roll end
      if choice then choose(entry, name, choice, rolled.playerClass) end
      if rolled.isWinner then winner = name end
    end
  end
  if info.allPassed then
    finish(entry)
  elseif winner then
    finish(entry, winner)
  end
end

local function onRoll(rollID, rollTime)
  if not GetLootRollItemInfo then return end
  local texture, name, _, quality = GetLootRollItemInfo(rollID)
  if not name or secret(name) or not quality or quality < db.quality then return end
  ignored[name] = nil
  start(name, GetLootRollItemLink and GetLootRollItemLink(rollID), quality, texture, (rollTime or 60000) / 1000)
end

local TESTS = {
  { "Golemheart Girdle", 3, "Interface\\Icons\\INV_Belt_03",
    { { "Brakk", "WARRIOR", "need", 71 }, { "Tekkon", "ROGUE", "greed", 88 }, { "Odrik", "HUNTER", "need", 34 },
      { "Mirelle", "MAGE", "greed", 12 }, { "Sunna", "PRIEST", "pass" } }, "Brakk" },
  { "Runed Core of the Sentinel", 4, "Interface\\Icons\\INV_Misc_Gem_Pearl_04",
    { { "Mirelle", "MAGE", "need", 93 }, { "Brakk", "WARRIOR", "greed", 60 }, { "Sunna", "PRIEST", "need", 95 },
      { "Tekkon", "ROGUE", "need", 41 }, { "Odrik", "HUNTER", "pass" } }, "Sunna" },
}
local GREEN = {
  "Tunnelrunner Bracers", 2, "Interface\\Icons\\INV_Bracer_07",
  { { "Brakk", "WARRIOR", "need" }, { "Tekkon", "ROGUE", "greed" }, { "Sunna", "PRIEST", "greed" },
    { "Mirelle", "MAGE", "pass" }, { "Odrik", "HUNTER" } },
}
local function sample(spec, chosen, done, hold)
  local name, quality, texture, rolls, winner = unpack(spec)
  local players, class = {}, {}
  for i, roll in ipairs(rolls) do
    players[i] = roll[1]
    class[roll[1]] = roll[2]
  end
  local entry = start(name, nil, quality, texture, 60, players, class, hold)
  entry.preview = true
  for i = 1, chosen do
    C_Timer.After(0.7 + (i - 1) * 0.6, function() choose(entry, rolls[i][1], rolls[i][3]) end)
  end
  if done then
    C_Timer.After(0.7 + #rolls * 0.6 + 0.5, function()
      if entry.gone then return end
      for _, roll in ipairs(rolls) do
        if roll[4] then entry.state[roll[1]].roll = roll[4] end
      end
      finish(entry, winner)
    end)
  end
  return entry
end

local RAID_CLASSES = { "WARRIOR", "ROGUE", "MAGE", "PRIEST", "HUNTER", "WARLOCK", "DRUID", "SHAMAN", "PALADIN" }

local SPARE = { "Stonebound Legguards", 3, "Interface\\Icons\\INV_Pants_04" }

local function raid(spec, size, wait, hold)
  local index = 1
  local players, class, picks = {}, {}, {}
  for i = 1, size do
    players[i] = "Raider" .. i
    class[players[i]] = RAID_CLASSES[(i - 1) % #RAID_CLASSES + 1]
    local kind = (i + index) % 4 == 0 and "need" or "greed"
    picks[i] = { kind, math.random(100) }
  end
  local entry = start(spec[1], nil, spec[2], spec[3], 60, players, class, hold)
  entry.preview = true
  for i = 1, size do
    C_Timer.After(0.5 + i * 3.5 / size, function() choose(entry, players[i], picks[i][1]) end)
  end
  C_Timer.After(0.5 + 3.5 + 0.8 + wait, function()
    if entry.gone then return end
    local winner, best = nil, 0
    for i, pick in ipairs(picks) do
      entry.state[players[i]].roll = pick[2]
      if pick[1] == "need" and pick[2] > best then winner, best = players[i], pick[2] end
    end
    finish(entry, winner)
  end)
  return entry
end

function preview()
  local copy = {}
  for i, entry in ipairs(entries) do copy[i] = entry end
  for _, entry in ipairs(copy) do
    if entry.preview and not entry.gone then release(entry) end
  end
  if previewSize > NAMES_LIMIT then
    raid(TESTS[2], previewSize, 0, true)
    raid(TESTS[1], previewSize, 0.6, true)
    raid(db.quality <= 2 and GREEN or SPARE, previewSize, 1.2, true)
  else
    if db.quality <= 2 then sample(GREEN, 4, false, true) end
    sample(TESTS[1], 3, false, true)
    sample(TESTS[2], 5, true, true)
  end
end

local PANEL_W = 270
local LABEL = { 0.85, 0.85, 0.85 }

local function button(parent, label, width, height, size, onClick)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(width, height)
  b.fill = b:CreateTexture(nil, "BACKGROUND")
  b.fill:SetAllPoints(b)
  b.caption = text(b, size)
  b.caption:SetPoint("CENTER", 0, 0)
  b.caption:SetText(label)
  function b.paint()
    b.fill:SetColorTexture(1, 1, 1, b.over and 0.16 or 0.08)
    if b.over then
      b.caption:SetTextColor(1, 1, 1)
    elseif b.grey then
      b.caption:SetTextColor(0.6, 0.6, 0.6)
    else
      b.caption:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    end
  end
  b:SetScript("OnEnter", function()
    b.over = true
    b.paint()
  end)
  b:SetScript("OnLeave", function()
    b.over = false
    b.paint()
  end)
  b:SetScript("OnClick", onClick)
  b.paint()
  return b
end

local function sliderRow(parent, y, label, low, high, step, format, onChange, onRelease)
  local s = CreateFrame("Slider", nil, parent)
  s:SetSize(202, 16)
  s:SetPoint("TOPLEFT", 34, y - 16)
  s:SetOrientation("HORIZONTAL")
  s:SetMinMaxValues(low, high)
  s:SetValueStep(step)
  if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
  s:EnableMouse(true)
  local rail = s:CreateTexture(nil, "BACKGROUND")
  rail:SetPoint("LEFT", 0, 0)
  rail:SetPoint("RIGHT", 0, 0)
  rail:SetHeight(2)
  rail:SetColorTexture(1, 1, 1, 0.45)
  local thumb = s:CreateTexture(nil, "ARTWORK")
  thumb:SetSize(8, 16)
  thumb:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)
  s:SetThumbTexture(thumb)
  local name = text(parent, 11)
  name:SetPoint("TOPLEFT", 12, y)
  name:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
  name:SetText(label)
  local value = text(parent, 11)
  value:SetPoint("TOPRIGHT", -12, y)
  value:SetJustifyH("RIGHT")
  value:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
  local function snap(v)
    return math.max(low, math.min(high, math.floor(v / step + 0.5) * step))
  end
  function s.set(v)
    v = snap(v)
    s.silent = true
    s:SetValue(v)
    s.silent = false
    value:SetText(format:format(v))
  end
  s:SetScript("OnValueChanged", function(self, v)
    v = snap(v)
    value:SetText(format:format(v))
    if onChange and not self.silent then onChange(v) end
  end)
  if onRelease then s:SetScript("OnMouseUp", function(self) onRelease(snap(self:GetValue())) end) end
  return s
end

local function checkbox(parent, y, label, onToggle)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(PANEL_W - 24, 18)
  b:SetPoint("TOPLEFT", 12, y)
  b.box = b:CreateTexture(nil, "BACKGROUND")
  b.box:SetSize(14, 14)
  b.box:SetPoint("LEFT", 0, 0)
  b.box:SetColorTexture(1, 1, 1, 0.12)
  b.tick = b:CreateTexture(nil, "OVERLAY")
  b.tick:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
  b.tick:SetVertexColor(GOLD[1], GOLD[2], GOLD[3])
  b.tick:SetSize(24, 24)
  b.tick:SetPoint("CENTER", b.box, "CENTER", 0, 0)
  b.label = text(b, 11)
  b.label:SetPoint("LEFT", 22, 0)
  b.label:SetText(label)
  b.label:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
  function b.set(on)
    b.on = on
    b.tick:SetShown(on)
  end
  b:SetScript("OnEnter", function() b.label:SetTextColor(1, 1, 1) end)
  b:SetScript("OnLeave", function() b.label:SetTextColor(LABEL[1], LABEL[2], LABEL[3]) end)
  b:SetScript("OnClick", function()
    b.set(not b.on)
    onToggle(b.on)
  end)
  return b
end

local function buildPanel()
  panel = CreateFrame("Frame", "LootRollsForeverSettings", UIParent)
  panel:SetSize(PANEL_W, 272)
  panel:SetFrameStrata("DIALOG")
  panel:SetMovable(true)
  panel:SetClampedToScreen(true)
  panel:EnableMouse(true)
  panel:RegisterForDrag("LeftButton")
  panel:SetScript("OnDragStart", function(self) self:StartMoving() end)
  panel:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  local fill = panel:CreateTexture(nil, "BACKGROUND")
  fill:SetAllPoints(panel)
  fill:SetColorTexture(0, 0, 0, 0.8)
  local title = text(panel, 14)
  title:SetPoint("TOPLEFT", 12, -10)
  title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
  title:SetText("Loot Rolls Forever")
  local close = button(panel, "x", 20, 20, 13, function() panel:Hide() end)
  close:SetPoint("TOPRIGHT", -6, -6)
  local hint = text(panel, 10)
  hint:SetPoint("TOPLEFT", 12, -32)
  hint:SetTextColor(0.75, 0.75, 0.75)
  hint:SetText("Drag the preview to move it.")

  local size = sliderRow(panel, -54, "Size", 0.5, 2.5, 0.05, "%.2f", nil, setScale)
  local function nudge(label, x, amount)
    local b = button(panel, label, 20, 20, 15, function()
      local v = math.max(0.5, math.min(2.5, math.floor((db.scale + amount) * 20 + 0.5) / 20))
      setScale(v)
      size.set(v)
    end)
    b:SetPoint("TOPLEFT", x, -70)
  end
  nudge("-", 10, -0.05)
  nudge("+", 238, 0.05)
  local bg = sliderRow(panel, -94, "Background", 0, 100, 5, "%d%%", function(v)
    db.bg = v / 100
    backdrops()
  end)
  local edge = sliderRow(panel, -134, "Fade", 0, 100, 5, "%d%%", function(v)
    db.fade = v / 100
    backdrops()
  end)
  local green = checkbox(panel, -178, "Uncommon items", function(on)
    db.quality = on and 2 or 3
    preview()
  end)

  local label = text(panel, 11)
  label:SetPoint("TOPLEFT", 12, -211)
  label:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
  label:SetText("Preview")
  local modes = {}
  local function paintMode()
    for _, mode in ipairs(modes) do
      mode.grey = previewSize ~= mode.size
      mode.paint()
    end
  end
  local function mode(label, size, x, width)
    local b = button(panel, label, width, 20, 11, function()
      previewSize = size
      paintMode()
      preview()
    end)
    b.size = size
    b:SetPoint("TOPLEFT", x, -206)
    modes[#modes + 1] = b
  end
  mode("Party", 5, 64, 44)
  mode("10", 10, 112, 28)
  mode("20", 20, 144, 28)
  mode("40", 40, 176, 28)
  local play = button(panel, "Play", 46, 20, 11, function() preview() end)
  play:SetPoint("TOPLEFT", 212, -206)
  local again = button(panel, "Reset", 60, 20, 11, function() reset() end)
  again:SetPoint("TOPLEFT", 12, -242)

  function panel.sync()
    size.set(db.scale)
    bg.set(db.bg * 100)
    edge.set(db.fade * 100)
    green.set(db.quality <= 2)
    paintMode()
  end
  panel:SetScript("OnHide", function() setMoving(false) end)
  tinsert(UISpecialFrames, "LootRollsForeverSettings")
end

function showPanel()
  if not panel then buildPanel() end
  local ratio = root:GetEffectiveScale() / UIParent:GetEffectiveScale()
  local left, right, top = (root:GetLeft() or 0) * ratio, (root:GetRight() or 0) * ratio, (root:GetTop() or 0) * ratio
  local x = right + 16
  if x + PANEL_W > UIParent:GetWidth() then x = left - (PANEL_W + 16) end
  panel:ClearAllPoints()
  panel:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, top)
  panel.sync()
  panel:Show()
end

function reset()
  for _, option in ipairs({ "point", "relative", "x", "y", "scale", "quality", "bg", "fade" }) do
    db[option] = DEFAULTS[option]
  end
  root:ClearAllPoints()
  root:SetPoint(db.point, UIParent, db.relative, db.x, db.y)
  root:SetScale(db.scale)
  backdrops()
  if panel then panel.sync() end
  if moving then preview() end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, a, b)
  if event == "ADDON_LOADED" then
    if a ~= ADDON then return end
    LootRollsForeverDB = LootRollsForeverDB or {}
    db = LootRollsForeverDB
    for option, value in pairs(DEFAULTS) do
      if db[option] == nil then db[option] = value end
    end
  elseif event == "START_LOOT_ROLL" then
    onRoll(a, b)
  elseif event == "CHAT_MSG_LOOT" then
    onChat(a)
  elseif event == "LOOT_HISTORY_UPDATE_DROP" then
    onHistory(a, b)
  end
end)
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("START_LOOT_ROLL")
events:RegisterEvent("CHAT_MSG_LOOT")
pcall(events.RegisterEvent, events, "LOOT_HISTORY_UPDATE_DROP")

SLASH_LOOTROLLSFOREVER1 = "/rolls"
SLASH_LOOTROLLSFOREVER2 = "/lootrolls"
SLASH_LOOTROLLSFOREVER3 = "/lrf"
SlashCmdList.LOOTROLLSFOREVER = function()
  ensureRoot()
  setMoving(not moving)
end
