-- Forja de Ouro: guarda as recargas de profissão que o site precisa e que nenhum outro addon
-- registra (a do Salt Shaker, que é de item) e, de quebra, as das receitas com recarga.
-- Não envia nada: o WoW grava o ForjaDeOuroDB ao sair do jogo ou no /reload, e quem leva para o
-- site é o vigia da conta no PC.
--
-- Regra de ouro: em luta, ou sob qualquer restrição do jogo para addons, o addon não pergunta nada
-- ao jogo. Ele só lê as recargas:
--   - ao entrar no mundo (login, /reload, tela de carregamento);
--   - logo depois de você usar uma receita ou um item com recarga (Salt Shaker, transmutação...);
--   - ao sair da luta, se uma leitura ficou para depois;
--   - ao sair do jogo.
-- Qualquer erro dele é contido aqui dentro: fica guardado (o /forja e o site mostram) e, depois de
-- três na mesma sessão, ele para de ler até o próximo /reload. O jogo nunca vê o erro.
--
-- Os seus leilões e as cartas da casa de leilões ficam em outro arquivo (Leiloes.lua), que usa os
-- utilitários daqui (Secret, Busy) e tem a própria rede de segurança: um erro lá não desliga as recargas.
--
-- ForjaDeOuroDB = {
--   version = 2, addon = "1.2.0" (versão que gravou),
--   chars[GUID] = {
--     name, addon, at = time() da última leitura,
--     items  = { [item] = { has = true, ready = time() em que fica pronto (0 = pronto), seen = time(),
--                           raw = { [momento] = "o que o jogo respondeu nessa leitura" } } },
--     spells = { [feitiço] = time() em que fica pronto },  -- só as que estão correndo
--   },
--   erro = { msg, at, addon },  -- último erro do próprio addon
--   ah = { ... },               -- leilões e cartas (formato no Leiloes.lua)
-- }
local ADDON, ns = ...
ADDON = ADDON or "ForjaDeOuro"
ns = type(ns) == "table" and ns or {} -- (tabela privada do addon: a mesma para todos os arquivos do .toc)
local R = ForjaDeOuro_Recargas or { spells = {}, items = {} }
local PREFIX = "|cffd4a24cForja de Ouro|r"

local function Meta(field)
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if not get then return nil end
  local ok, value = pcall(get, ADDON, field)
  if ok and type(value) == "string" and value ~= "" then return value end
end
local VERSION = Meta("Version") or "?"

-- Feitiços que, lançados por você, começam uma recarga que o site acompanha (receitas e usos de item)
local WATCH = {}
for _, spell in ipairs(R.spells) do WATCH[spell] = true end
for _, spell in pairs(R.items) do WATCH[spell] = true end

-- Em luta e em masmorra o jogo devolve alguns valores como "secretos" (issecretvalue): para o
-- type() são números, mas compará-los ou fazer conta com eles é erro. Secreto = não sabemos.
local function Secret(v) return issecretvalue ~= nil and issecretvalue(v) == true end

-- Restrições do jogo para addons em que o addon fica quieto (luta, chefe, chave, PvP)
local RESTRICTIONS = {}
if Enum and Enum.AddOnRestrictionType then
  for _, kind in ipairs({ "Combat", "Encounter", "ChallengeMode", "PvPMatch" }) do
    if Enum.AddOnRestrictionType[kind] ~= nil then RESTRICTIONS[#RESTRICTIONS + 1] = Enum.AddOnRestrictionType[kind] end
  end
end

local function Busy()
  if InCombatLockdown and InCombatLockdown() then return true end
  local active = C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive
  if active then
    for _, kind in ipairs(RESTRICTIONS) do
      local ok, on = pcall(active, kind)
      if ok and not Secret(on) and on == true then return true end
    end
  end
  return false
end

-- GetTime conta desde que o PC ligou, em milissegundos de 32 bits: se a recarga começou antes de
-- reiniciar o PC, o jogo devolve o início "estourado", 2^32 ms depois do real (ou negativo).
local WRAP = 2 ^ 32 / 1000

-- Segundos que faltam (0 = pronto) a partir do início e da duração. Sem número, não sabemos: nil
-- (e true se veio secreto), nunca "pronto". A 1.1.0 respondia "pronto" e apagava a recarga guardada.
local function Left(start, duration)
  if Secret(start) or Secret(duration) then return nil, true end
  if type(start) ~= "number" or type(duration) ~= "number" then return nil, false end
  if start == 0 or duration <= 2 then return 0 end -- (até 2 s é só o tempo global de lançamento)
  local now = GetTime()
  if start - now > WRAP / 2 then start = start - WRAP end
  return math.max(0, start + duration - now)
end

-- O que o jogo respondeu na leitura em curso de um item: vai para o arquivo, para conferência
local trace
local function Show(v)
  if Secret(v) then return "secreto" end
  if type(v) == "number" then return string.format("%.1f", v) end
  return tostring(v)
end
local function Note(what, a, b)
  if trace then trace[#trace + 1] = what .. "=" .. Show(a) .. "/" .. Show(b) end
end

-- Recarga de receita: segundos que faltam; nil se o jogo não respondeu, e true se guardou segredo
local function SpellCooldownLeft(spell, note)
  local should = C_Secrets and C_Secrets.ShouldSpellCooldownBeSecret
  if should then
    local ok, secret = pcall(should, spell)
    if ok and (Secret(secret) or secret == true) then
      if note then Note("feitico", "segredo", nil) end
      return nil, true
    end
  end
  local ok, start, duration
  if C_Spell and C_Spell.GetSpellCooldown then
    local info
    ok, info = pcall(C_Spell.GetSpellCooldown, spell)
    if not ok or type(info) ~= "table" or (issecrettable and issecrettable(info)) then
      if note then Note("feitico", "sem resposta", nil) end
      return nil, false
    end
    start, duration = info.startTime, info.duration
  elseif GetSpellCooldown then
    ok, start, duration = pcall(GetSpellCooldown, spell)
    if not ok then return nil, false end
  else
    return nil, false
  end
  if note then Note("feitico", start, duration) end
  return Left(start, duration)
end

-- Recarga de item: segundos que faltam, pela pergunta do item e pela do feitiço que ele lança. Vale
-- a maior (uma das duas pode vir vazia ou zerada); nil se nenhuma respondeu, e true se foi segredo.
local function ItemCooldownLeft(item, spell)
  local left, secret
  local get = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
  if get then
    local ok, start, duration = pcall(get, item)
    if ok then
      Note("item", start, duration)
      left, secret = Left(start, duration)
    else
      Note("item", "erro", nil)
    end
  end
  local bySpell, spellSecret = SpellCooldownLeft(spell, true)
  if bySpell and (left == nil or bySpell > left) then left = bySpell end
  return left, left == nil and (secret or spellSecret) == true
end

local function HasItem(item)
  local count = (C_Item and C_Item.GetItemCount) or GetItemCount
  if not count then return false end
  local ok, n = pcall(count, item, true) -- (true: conta o banco, quando o jogo já o conhece)
  return ok and not Secret(n) and type(n) == "number" and n > 0
end

-- O que o Leiloes.lua usa daqui
ns.Secret, ns.Busy, ns.PREFIX, ns.VERSION = Secret, Busy, PREFIX, VERSION

local pending = false -- uma leitura ficou para depois (luta ou resposta secreta)

-- Lê as recargas deste personagem para o ForjaDeOuroDB. Em luta, só anota que ficou para depois.
-- `moment`: quando a leitura acontece (entrada, uso, depois, saida, forja).
local function Read(moment)
  if Busy() then pending = true return end
  if type(ForjaDeOuroDB) ~= "table" then return end
  local guid = UnitGUID("player")
  if Secret(guid) or type(guid) ~= "string" then pending = true return end
  local db = ForjaDeOuroDB
  db.chars = db.chars or {}
  local c = db.chars[guid] or {}
  db.chars[guid] = c
  local now = time()
  local name = UnitName("player")
  if not Secret(name) and type(name) == "string" then c.name = name end
  local missed = false

  c.items = c.items or {}
  for item, spell in pairs(R.items) do
    local e = c.items[item] or {}
    if HasItem(item) then e.has = true end -- (fica marcado: guardar no banco não tira de você)
    trace = {}
    local left, secret = ItemCooldownLeft(item, spell)
    e.raw = type(e.raw) == "table" and e.raw or {}
    e.raw[moment or "?"] = table.concat(trace, " ") .. " agora=" .. Show(GetTime())
    trace = nil
    if left == nil then
      if secret then missed = true end -- (sem resposta: fica a leitura anterior)
    elseif left > 0 then
      e.ready, e.seen = now + math.floor(left + 0.5), now
    elseif (e.ready or 0) <= now then
      -- "Pronto" só vale quando a recarga guardada já venceu: ela não acaba antes da hora, então
      -- um zero com a recarga ainda correndo é o jogo sem resposta (fica a leitura anterior)
      e.ready, e.seen = 0, now
    end
    -- Só guarda o item de quem tem ou já usou (recarga correndo)
    if e.has or (e.ready or 0) > now then c.items[item] = e else c.items[item] = nil end
  end

  -- Receitas: só as que estão correndo (sem recarga, o jogo não diz se você sabe a receita).
  -- Sem resposta, fica a última que ainda corre, para não apagar a recarga do site.
  local old, spells = c.spells or {}, {}
  for _, spell in ipairs(R.spells) do
    local left, secret = SpellCooldownLeft(spell)
    if left == nil then
      if secret then missed = true end
      if (old[spell] or 0) > now then spells[spell] = old[spell] end
    elseif left > 0 then
      spells[spell] = now + math.floor(left + 0.5)
    end
  end
  c.spells = spells
  c.at = now
  c.addon = VERSION
  db.addon = VERSION
  pending = missed
end

-- Rede de segurança: nenhum erro do addon chega ao jogo
local MAX_ERRORS = 3
local errors, off, warned = 0, false, false
local frame = CreateFrame("Frame")

local function Safe(fn, ...)
  if off then return end
  local ok, err = pcall(fn, ...)
  if ok then return end
  errors = errors + 1
  local msg = (not Secret(err) and type(err) == "string") and err or "erro sem mensagem"
  if type(ForjaDeOuroDB) == "table" then
    ForjaDeOuroDB.erro = { msg = msg:sub(1, 300), at = time(), addon = VERSION }
  end
  if errors >= MAX_ERRORS then
    off = true
    frame:UnregisterAllEvents()
  end
  if not warned then
    warned = true
    print(PREFIX .. ": não consegui ler as recargas agora (o jogo segue normal). Detalhes no /forja.")
  end
end

-- Uma leitura daqui a pouco (vários pedidos seguidos viram uma só)
local scheduled = false
local function Soon(delay, moment)
  if scheduled or off then return end
  scheduled = true
  C_Timer.After(delay, function()
    scheduled = false
    Safe(Read, moment)
  end)
end

-- Fora da luta, ouve os seus lançamentos; na luta, não ouve nada
local function WatchCasts(on)
  if on then
    pcall(frame.RegisterUnitEvent, frame, "UNIT_SPELLCAST_SUCCEEDED", "player")
  else
    pcall(frame.UnregisterEvent, frame, "UNIT_SPELLCAST_SUCCEEDED")
  end
end

local function OnEvent(_, event, ...)
  if event == "ADDON_LOADED" then
    if ... == ADDON then
      if type(ForjaDeOuroDB) ~= "table" then ForjaDeOuroDB = {} end
      ForjaDeOuroDB.version = 2
      frame:UnregisterEvent("ADDON_LOADED")
    end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    local _, _, spell = ...
    if not Secret(spell) and WATCH[spell] then Soon(1, "uso") end -- (a recarga começa junto com o lançamento)
  elseif event == "PLAYER_ENTERING_WORLD" then
    WatchCasts(not (InCombatLockdown and InCombatLockdown()))
    Soon(3, "entrada")
    -- Versão nova do addon (os dados da guilda dizem qual é): um aviso por sessão, depois que o chat assenta
    if ns.Guilda and ns.Guilda.UpdateNotice then
      C_Timer.After(20, function() pcall(ns.Guilda.UpdateNotice) end)
    end
  elseif event == "PLAYER_REGEN_DISABLED" then
    WatchCasts(false)
  elseif event == "PLAYER_REGEN_ENABLED" then
    WatchCasts(true)
    if pending then Soon(2, "depois") end
  elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
    if pending then Soon(2, "depois") end -- (o Read confere de novo se ainda há restrição)
  elseif event == "PLAYER_LOGOUT" then
    Read("saida") -- (na hora: o jogo grava o arquivo logo depois)
  end
end

frame:SetScript("OnEvent", function(self, event, ...) Safe(OnEvent, self, event, ...) end)
for _, event in ipairs({ "ADDON_LOADED", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_LOGOUT" }) do
  frame:RegisterEvent(event)
end
pcall(frame.RegisterEvent, frame, "ADDON_RESTRICTION_STATE_CHANGED") -- (só no cliente com restrições)

-- /forja: o que o addon leu deste personagem
local function Dur(s)
  local d, h, m = math.floor(s / 86400), math.floor(s % 86400 / 3600), math.floor(s % 3600 / 60)
  if d > 0 then return string.format("%d d %d h", d, h) end
  if h > 0 then return string.format("%d h %d min", h, m) end
  return string.format("%d min", math.max(1, m))
end

local function ItemName(item)
  local get = (C_Item and C_Item.GetItemNameByID) or GetItemInfo
  local ok, name = pcall(get or error, item)
  return (ok and not Secret(name) and type(name) == "string") and name or ("item " .. item)
end

local function SpellName(spell)
  local get = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
  local ok, name = pcall(get or error, spell)
  return (ok and not Secret(name) and type(name) == "string") and name or ("receita " .. spell)
end

local function Report()
  local busy = Busy()
  if not busy then Safe(Read, "forja") end
  local db = type(ForjaDeOuroDB) == "table" and ForjaDeOuroDB or {}
  local guid = UnitGUID("player")
  local c = (not Secret(guid) and type(guid) == "string" and db.chars) and db.chars[guid] or nil
  local now, lines = time(), {}
  for item, e in pairs(c and c.items or {}) do
    lines[#lines + 1] = ItemName(item) .. ": " .. (((e.ready or 0) > now) and ("pronto em " .. Dur(e.ready - now)) or "pronto")
  end
  for spell, ready in pairs(c and c.spells or {}) do
    if ready > now then lines[#lines + 1] = SpellName(spell) .. ": pronto em " .. Dur(ready - now) end
  end
  table.sort(lines)
  print(PREFIX .. " " .. VERSION .. ": " .. (#lines > 0 and "recargas deste personagem" or "nenhuma recarga correndo neste personagem"))
  for _, l in ipairs(lines) do print("  " .. l) end
  if busy then print("  (em luta: esta é a última leitura; leio de novo quando a luta acabar)") end
  if c and c.at then print("  Lido há " .. Dur(math.max(60, now - c.at)) .. ". O site recebe quando você sai do jogo ou dá /reload.") end
  if off then print("  Leitura desligada nesta sessão depois de " .. errors .. " erros. Dê /reload para tentar de novo.") end
  if type(db.erro) == "table" and type(db.erro.msg) == "string" then
    print("  Último erro (" .. Dur(math.max(60, now - (db.erro.at or now))) .. " atrás): " .. db.erro.msg)
  end
  -- Guilda (Guilda.lua): de quando são os dados do site e como abrir a janela
  if ns.Guilda then
    local ok, d = pcall(ns.Guilda.Data)
    if ok and d then
      print(("  Guilda %s: dados do site de %s (Brasília). /forja guilda abre a janela."):format(d.guild or "", ns.Guilda.When(d.at)))
    end
    local okNew, latest = pcall(ns.Guilda.UpdateAvailable)
    if okNew and latest then
      print(("  Versão nova do addon: %s. No WowUp (Forever no topo), atualize; se ele não aparece lá, instale por Obtenha Addons > Instalar pela URL > github.com/gregorigiampietro/forja-de-ouro-addon"):format(latest))
    end
  end
  -- Repasse entre os addons da guilda (Repasse.lua)
  if ns.RepasseReport and ns.Guilda then
    local ok, extra = pcall(ns.RepasseReport)
    if ok and type(extra) == "table" then
      for _, l in ipairs(extra) do print("  " .. l) end
    end
  end
  -- Banco da guilda (Banco.lua)
  if ns.BankReport then
    local ok, extra = pcall(ns.BankReport)
    if ok and type(extra) == "table" then
      for _, l in ipairs(extra) do print("  " .. l) end
    end
  end
  -- Leilões e cartas (Leiloes.lua): um erro lá não tira as linhas daqui
  if ns.AhReport then
    local ok, extra = pcall(ns.AhReport, busy)
    if ok and type(extra) == "table" then
      for _, l in ipairs(extra) do print("  " .. l) end
    end
  end
end
ns.Dur = Dur

-- /forja mostra o que foi lido; /forja leiloes liga, desliga ou mostra o registro de leilões e cartas;
-- /forja guilda abre a janela da guilda; /forja repasse liga, desliga ou mostra o repasse entre os addons da guilda.
-- Com a leitura desligada por erros o comando continua respondendo (o Safe ficaria mudo): o próprio
-- comando contém o erro que der.
SLASH_FORJADEOURO1 = "/forja"
SlashCmdList.FORJADEOURO = function(msg)
  if ns.AhCommand and type(msg) == "string" and not Secret(msg) and msg:lower():find("^%s*leil") then
    pcall(ns.AhCommand, msg)
    return
  end
  -- /forja repasse: a conversa com o addon dos colegas (Repasse.lua)
  if ns.RepasseCommand and type(msg) == "string" and not Secret(msg) and msg:lower():find("^%s*repasse") then
    local ok, err = pcall(ns.RepasseCommand, msg)
    if not ok then print(PREFIX .. ": não deu para mexer no repasse (" .. tostring(err):sub(1, 120) .. ").") end
    return
  end
  -- /forja guilda: a janela da guilda (GuildaJanela.lua); um erro nela não passa daqui
  if ns.GuildaJanela and type(msg) == "string" and not Secret(msg) and msg:lower():find("^%s*guild") then
    local ok, err = pcall(ns.GuildaJanela.Toggle)
    if not ok then print(PREFIX .. ": não deu para abrir a janela da guilda (" .. tostring(err):sub(1, 120) .. ").") end
    return
  end
  local ok, err = pcall(Report)
  if not ok and type(ForjaDeOuroDB) == "table" then
    ForjaDeOuroDB.erro = { msg = ((not Secret(err) and type(err) == "string") and err or "erro sem mensagem"):sub(1, 300), at = time(), addon = VERSION }
  end
end
