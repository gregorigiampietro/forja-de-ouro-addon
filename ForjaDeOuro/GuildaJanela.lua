-- Forja de Ouro: a janela da guilda (/forja guilda). Quatro abas com os dados do site (Guilda.lua):
--   Profissões: busca "quem faz" pelo nome da receita; sem busca, quem tem cada profissão, da maior perícia.
--   Membros: todos, online primeiro (pelo roster do jogo), com nível, classe e profissões.
--   Encomendas: as abertas, com as suas primeiro. Eventos: os próximos, com os inscritos.
-- Cada linha com uma pessoa tem o botão Sussurrar (abre o chat com /w para ela; você escreve e envia) e, se ela
-- está online, Convidar (para o grupo). Os dois usam o nome completo com espaço, como o roster do jogo.
-- Não abre em luta. A janela é criada na primeira vez que você a abre.
local _, ns = ...
ns = type(ns) == "table" and ns or {}
local G = ns.Guilda
local PREFIX = ns.PREFIX or "|cffd4a24cForja de Ouro|r"

local J = {}
ns.GuildaJanela = J

local ROWS, ROW_H = 15, 22
local TABS = { { "profissoes", "Profissões" }, { "membros", "Membros" }, { "encomendas", "Encomendas" }, { "eventos", "Eventos" } }
local ROLE = { tanque = "tanque", cura = "cura", dano = "dano" }
local KIND = { raide = "Raide", masmorra = "Masmorra", evento = "Evento" }
local STATUS = { aberta = "aberta", aceita = "aceita", feita = "pronta" }

local frame, rows, tabButtons, search, hint, footer, title
local myFull -- (o seu nome completo: a sua própria linha fica sem Sussurrar e Convidar)
local tab, offset, items = "profissoes", 0, {}
local typing = false

local function ClassColor(classId)
  local c = classId and G.CLASSES[classId]
  local color = c and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c[1]]
  if color and color.colorStr then return "|c" .. color.colorStr end
  if color and color.r then return ("|cff%02x%02x%02x"):format(color.r * 255, color.g * 255, color.b * 255) end
  return "|cffffffff"
end

local function Ago(t)
  if type(t) ~= "number" then return nil end
  local s = time() - t
  if s < 3600 then return "agora há pouco" end
  if s < 86400 then return ("há %d h"):format(math.floor(s / 3600)) end
  return ("há %d d"):format(math.floor(s / 86400))
end

local function MainProfs(m)
  local parts = {}
  for _, p in ipairs(m.profs) do
    local name = G.PROFESSIONS[p.id]
    if name and p.id ~= 185 and p.id ~= 129 and p.id ~= 356 then parts[#parts + 1] = name .. " " .. (p.skill or "?") end
  end
  return table.concat(parts, ", ")
end

--- Uma pessoa numa linha: bolinha verde se está online, nome na cor da classe e os botões. Com o roster do jogo
--- lido, quem está offline fica sem Sussurrar (o jogo responderia "não encontrado"); sem roster, o botão fica.
--- Convidar só aparece para quem o roster diz que está online.
local function Person(m, online, extra)
  local on = G.OnlineOf(online, m)
  local isOn = on ~= nil and on.online == true
  local dot = isOn and "|cff3fd65f●|r " or "|cff666666●|r "
  local text = dot .. ClassColor(m.class) .. m.full .. "|r"
  if extra and extra ~= "" then text = text .. "  |cffaaaaaa" .. extra .. "|r" end
  local offline = next(online) ~= nil and not isOn
  if myFull and m.full == myFull then return { text = text, online = isOn } end
  return { text = text, whisper = (not offline) and m.full or nil, invite = isOn and m.full or nil, online = isOn }
end

-- ── Conteúdo de cada aba ────────────────────────────────────────────────────────────────────────

local build = {}

function build.profissoes(d, online, query)
  local out = {}
  if #(query or "") >= 2 then
    local found = G.Search(d, query, 40)
    if #found == 0 then
      out[#out + 1] = { text = "|cffaaaaaaNinguém na guilda sabe uma receita com esse nome.|r" }
    end
    for _, r in ipairs(found) do
      out[#out + 1] = { text = "|cffd4a24c" .. r.name .. "|r", header = true }
      local list = {}
      for _, idx in ipairs(r.members) do list[#list + 1] = d.byIdx[idx] end
      table.sort(list, function(a, b)
        local oa, ob = G.OnlineOf(online, a), G.OnlineOf(online, b)
        local x, y = oa and oa.online and 1 or 0, ob and ob.online and 1 or 0
        if x ~= y then return x > y end
        return a.full < b.full
      end)
      for _, m in ipairs(list) do out[#out + 1] = Person(m, online, m.site and "usa o site" or nil) end
    end
    return out
  end
  -- Sem busca: cada profissão principal com quem tem, da maior perícia
  local byProf = {}
  for _, m in ipairs(d.members) do
    for _, p in ipairs(m.profs) do
      byProf[p.id] = byProf[p.id] or {}
      table.insert(byProf[p.id], { m = m, skill = p.skill or 0, max = p.max })
    end
  end
  local ids = {}
  for id in pairs(byProf) do if G.PROFESSIONS[id] then ids[#ids + 1] = id end end
  table.sort(ids, function(a, b) return G.PROFESSIONS[a] < G.PROFESSIONS[b] end)
  for _, id in ipairs(ids) do
    out[#out + 1] = { text = "|cffd4a24c" .. G.PROFESSIONS[id] .. "|r  |cffaaaaaa(" .. #byProf[id] .. ")|r", header = true }
    table.sort(byProf[id], function(a, b) if a.skill ~= b.skill then return a.skill > b.skill end return a.m.full < b.m.full end)
    for _, e in ipairs(byProf[id]) do out[#out + 1] = Person(e.m, online, e.skill .. "/" .. (e.max or "?")) end
  end
  return out
end

function build.membros(d, online)
  local list = {}
  for _, m in ipairs(d.members) do list[#list + 1] = m end
  table.sort(list, function(a, b)
    local oa, ob = G.OnlineOf(online, a), G.OnlineOf(online, b)
    local x, y = oa and oa.online and 1 or 0, ob and ob.online and 1 or 0
    if x ~= y then return x > y end
    if (a.rank or 99) ~= (b.rank or 99) then return (a.rank or 99) < (b.rank or 99) end
    return a.full < b.full
  end)
  local out = {}
  for _, m in ipairs(list) do
    local on = G.OnlineOf(online, m)
    local bits = {}
    if m.level then bits[#bits + 1] = "nível " .. m.level end
    local profs = MainProfs(m)
    if profs ~= "" then bits[#bits + 1] = profs end
    if on and on.online and on.zone then bits[#bits + 1] = on.zone
    elseif not (on and on.online) then bits[#bits + 1] = Ago(m.login) end
    out[#out + 1] = Person(m, online, table.concat(bits, " · "))
  end
  return out
end

function build.encomendas(d, online)
  local me = G.Me(d)
  local mine, others = {}, {}
  for _, o in ipairs(d.orders) do
    if G.ForMe(d, me, o) then mine[#mine + 1] = o else others[#others + 1] = o end
  end
  local out = {}
  local function add(o)
    local who = o.crafter and ("para " .. o.crafter.name) or "quem souber"
    local tip = (o.tip and o.tip > 0) and (" · gorjeta " .. G.Coins(o.tip)) or ""
    local mats = o.materials == "levo" and " · leva o material" or " · artesão compra o material"
    out[#out + 1] = {
      text = ("%d× |cffd4a24c%s|r  |cffaaaaaa%s pede (%s) · %s%s%s|r"):format(o.qty, o.recipe, o.from.name, who, STATUS[o.status] or o.status, tip, mats),
      whisper = (o.from.name ~= "?" and o.from.name ~= myFull) and o.from.name or nil,
    }
    if o.note then out[#out + 1] = { text = "     |cff888888“" .. o.note .. "”|r" } end
  end
  if #mine > 0 then
    out[#out + 1] = { text = "|cffd4a24cPara você|r", header = true }
    for _, o in ipairs(mine) do add(o) end
  end
  if #others > 0 then
    out[#out + 1] = { text = "|cffd4a24cAbertas na guilda|r", header = true }
    for _, o in ipairs(others) do add(o) end
  end
  if #out == 0 then out[1] = { text = "|cffaaaaaaNenhuma encomenda aberta. Peça pelo site, em Guilda > Encomendas.|r" } end
  return out
end

function build.eventos(d, online)
  local out = {}
  for _, e in ipairs(d.events) do
    local slots = e.slots and (" de " .. e.slots) or ""
    out[#out + 1] = {
      text = ("|cffd4a24c%s|r  %s: %s  |cffaaaaaa%d vão%s (%d tanque, %d cura, %d dano)%s|r"):format(
        G.When(e.at), KIND[e.kind] or e.kind, e.title, e.going, slots, e.tanks, e.heals, e.dps, e.maybe > 0 and (" · " .. e.maybe .. " talvez") or ""),
      header = true,
    }
    for _, s in ipairs(e.signups) do
      local m = { full = s.name, name = s.name }
      local item = Person(m, online, (ROLE[s.role] or "") .. (s.rsvp == "talvez" and " · talvez" or ""))
      item.text = "   " .. item.text
      out[#out + 1] = item
    end
  end
  if #out == 0 then out[1] = { text = "|cffaaaaaaNenhum evento nos próximos 14 dias. Os admins marcam pelo site.|r" } end
  return out
end

-- ── Janela ──────────────────────────────────────────────────────────────────────────────────────

local function Whisper(target)
  if type(target) ~= "string" or target == "" then return end
  if ChatFrame_SendTell then
    ChatFrame_SendTell(target)
  elseif ChatFrameUtil and ChatFrameUtil.SendTell then
    ChatFrameUtil.SendTell(target)
  end
end
J.Whisper = Whisper

--- Convida para o grupo (o jogo responde no chat se não der).
local function Invite(target)
  if type(target) ~= "string" or target == "" or (ns.Busy and ns.Busy()) then return end
  local invite = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
  if invite then pcall(invite, target) end
end
J.Invite = Invite

local function Draw()
  for i = 1, ROWS do
    local r, item = rows[i], items[offset + i]
    if item then
      r.text:SetText(item.text)
      r.button.target = item.whisper
      if item.whisper then r.button:Show() else r.button:Hide() end
      r.invite.target = item.invite
      if item.invite then r.invite:Show() else r.invite:Hide() end
      r:Show()
    else
      r:Hide()
    end
  end
end

function J.Refresh()
  if not frame then return end
  local d, why = G.Data()
  for _, b in ipairs(tabButtons) do
    if b.key == tab then b:LockHighlight() else b:UnlockHighlight() end
  end
  if tab == "profissoes" then search:Show() hint:Show() else search:Hide() hint:Hide() end
  myFull = G.MyName()
  if not d then
    title:SetText("Guilda")
    items = { { text = "|cffaaaaaaSem os dados da guilda (" .. tostring(why) .. ").|r" },
      { text = "|cffaaaaaaEles chegam pelo site: com o \"Enviar do PC\" ligado, saia do jogo ou dê /reload.|r" } }
    footer:SetText("")
  else
    title:SetText("Guilda " .. (d.guild or ""))
    local online = G.Online()
    local ok, list = pcall(build[tab], d, online, search:GetText())
    items = ok and list or { { text = "|cffff6060Não deu para montar esta aba: " .. tostring(list) .. "|r" } }
    local age = d.at and (time() - d.at) or nil
    local stale = age and age > 2 * 86400 and "  |cffffd200(antigos: saia do jogo ou dê /reload com o \"Enviar do PC\" ligado)|r" or ""
    local via = (d.from == "repasse" and d.by) and (" · repassados por " .. d.by) or ""
    footer:SetText(("Dados do site de %s (Brasília)%s · %d membros, %d receitas%s"):format(G.When(d.at), via, #d.members, d.recipeCount, stale))
  end
  offset = math.max(0, math.min(offset, #items - ROWS))
  Draw()
end

function J.Scroll(delta)
  offset = math.max(0, math.min(offset + delta, #items - ROWS))
  Draw()
end

function J.Select(key)
  tab, offset = key, 0
  J.Refresh()
end

local function Build()
  local ok, f = pcall(CreateFrame, "Frame", "ForjaDeOuroGuilda", UIParent, "BasicFrameTemplateWithInset")
  if not ok or not f then
    -- Sem o modelo de janela deste cliente: moldura de diálogo simples e botão de fechar
    f = CreateFrame("Frame", "ForjaDeOuroGuilda", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    if f.SetBackdrop then
      f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32, insets = { left = 8, right = 8, top = 8, bottom = 8 } })
    end
    local okClose, close = pcall(CreateFrame, "Button", nil, f, "UIPanelCloseButton")
    if okClose and close then close:SetPoint("TOPRIGHT", -4, -4) end
  end
  f:SetSize(600, 480)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) self:StartMoving() end)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "ForjaDeOuroGuilda") end -- (Esc fecha)

  title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("TOP", 0, -6)

  tabButtons = {}
  for i, t in ipairs(TABS) do
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b.key = t[1]
    b:SetSize(132, 22)
    b:SetPoint("TOPLEFT", 14 + (i - 1) * 142, -32)
    b:SetText(t[2])
    b:SetScript("OnClick", function() J.Select(t[1]) end)
    tabButtons[i] = b
  end

  search = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
  search:SetSize(240, 20)
  search:SetPoint("TOPLEFT", 22, -62)
  search:SetAutoFocus(false)
  search:SetMaxLetters(40)
  -- Digitando: redesenha uma vez, um instante depois da última tecla
  search:SetScript("OnTextChanged", function()
    if typing then return end
    typing = true
    local redraw = function()
      typing = false
      offset = 0
      pcall(J.Refresh)
    end
    if C_Timer and C_Timer.After then C_Timer.After(0.2, redraw) else redraw() end
  end)
  search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("LEFT", search, "RIGHT", 10, 0)
  hint:SetText("Quem faz: digite o nome da receita")

  rows = {}
  for i = 1, ROWS do
    local r = CreateFrame("Frame", nil, f)
    r:SetSize(570, ROW_H)
    r:SetPoint("TOPLEFT", 14, -88 - (i - 1) * ROW_H)
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", 4, 0)
    r.text:SetPoint("RIGHT", -172, 0)
    r.text:SetJustifyH("LEFT")
    if r.text.SetWordWrap then r.text:SetWordWrap(false) end
    r.button = CreateFrame("Button", nil, r, "UIPanelButtonTemplate")
    r.button:SetSize(90, 20)
    r.button:SetPoint("RIGHT", -2, 0)
    r.button:SetText("Sussurrar")
    r.button:SetScript("OnClick", function(self) Whisper(self.target) end)
    r.invite = CreateFrame("Button", nil, r, "UIPanelButtonTemplate")
    r.invite:SetSize(70, 20)
    r.invite:SetPoint("RIGHT", r.button, "LEFT", -2, 0)
    r.invite:SetText("Convidar")
    r.invite:SetScript("OnClick", function(self) Invite(self.target) end)
    rows[i] = r
  end

  f:EnableMouseWheel(true)
  f:SetScript("OnMouseWheel", function(_, delta) J.Scroll(-delta * 3) end)
  footer = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  footer:SetPoint("BOTTOMLEFT", 16, 12)
  footer:SetPoint("BOTTOMRIGHT", -16, 12)
  footer:SetJustifyH("LEFT")

  -- Roster novo do jogo com a janela aberta: redesenha (só enquanto ela está aberta). Entrou em luta: fecha.
  f:SetScript("OnShow", function(self)
    pcall(self.RegisterEvent, self, "GUILD_ROSTER_UPDATE")
    pcall(self.RegisterEvent, self, "PLAYER_REGEN_DISABLED")
  end)
  f:SetScript("OnHide", function(self) self:UnregisterAllEvents() end)
  f:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_REGEN_DISABLED" then
      self:Hide()
    elseif not (ns.Busy and ns.Busy()) then
      pcall(J.Refresh)
    end
  end)
  f:Hide()
  frame = f
end

--- /forja guilda: abre ou fecha a janela.
function J.Toggle()
  if frame and frame:IsShown() then
    frame:Hide()
    return
  end
  if ns.Busy and ns.Busy() then
    print(PREFIX .. ": a janela da guilda não abre em luta. Tente quando a luta acabar.")
    return
  end
  if not frame then Build() end
  -- Pede ao jogo o roster atualizado (quem está online); a resposta redesenha a janela
  if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) elseif GuildRoster then pcall(GuildRoster) end
  frame:Show()
  J.Refresh()
end

function J.Shown() return frame ~= nil and frame:IsShown() end
function J.Items() return items end
