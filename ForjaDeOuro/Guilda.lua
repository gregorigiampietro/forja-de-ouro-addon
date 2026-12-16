-- Forja de Ouro: dados da guilda no jogo. O site grava a pasta ForjaDeOuro_Guilda (pelo vigia do PC ou pelo
-- "Enviar do PC" dos amigos) com um único texto, ForjaDeOuro_GuildaDados: membros, profissões e receitas,
-- encomendas abertas e próximos eventos. Aqui esse texto é lido (nunca executado) e juntado ao roster do jogo,
-- que diz quem está online. A janela fica em GuildaJanela.lua e abre com /forja guilda.
--
-- Nada aqui roda sozinho: só quando você abre a janela, e nunca em luta nem sob as restrições do jogo.
--
-- Formato do texto, versão 1 (uma linha por registro, campos separados por tabulação; ver o site,
-- src/server/guild/addon-data.ts):
--   V 1 guildId nome geradoEm | M idx charId nome sobrenome classe nível posto usaSite últimoLogin profissões
--   R idx profissão feitiços | O encomenda | E evento | S inscrito
local _, ns = ...
ns = type(ns) == "table" and ns or {}
local Secret = ns.Secret or function() return false end

local G = {}
ns.Guilda = G

--- Teto do texto e das linhas lidas (o arquivo é pequeno; isso só protege de um arquivo estranho).
local MAX_TEXT, MAX_LINES = 600000, 20000

-- Profissões (id da API) com o nome em português
G.PROFESSIONS = {
  [164] = "Ferraria", [165] = "Couraria", [171] = "Alquimia", [197] = "Alfaiataria", [202] = "Engenharia",
  [333] = "Encantamento", [182] = "Herborismo", [186] = "Mineração", [393] = "Esfolamento", [185] = "Culinária",
  [129] = "Primeiros Socorros", [356] = "Pesca", [755] = "Joalheria", [773] = "Escrivania",
}
-- Classe (id) → nome do arquivo da classe no jogo (para a cor) e nome em português
G.CLASSES = {
  [1] = { "WARRIOR", "Guerreiro" }, [2] = { "PALADIN", "Paladino" }, [3] = { "HUNTER", "Caçador" }, [4] = { "ROGUE", "Ladino" },
  [5] = { "PRIEST", "Sacerdote" }, [7] = { "SHAMAN", "Xamã" }, [8] = { "MAGE", "Mago" }, [9] = { "WARLOCK", "Bruxo" }, [11] = { "DRUID", "Druida" },
}

local function Split(s, sep)
  local out, i = {}, 1
  while true do
    local j = s:find(sep, i, true)
    if not j then out[#out + 1] = s:sub(i) return out end
    out[#out + 1] = s:sub(i, j - 1)
    i = j + #sep
  end
end
local function N(v) return tonumber(v) end
local function S(v) if v ~= nil and v ~= "" then return v end end

--- Lê o texto dos dados. Devolve a tabela, ou nil e o motivo.
function G.Parse(text)
  if type(text) ~= "string" or Secret(text) then return nil, "sem dados" end
  if #text > MAX_TEXT then return nil, "arquivo grande demais" end
  local d = { members = {}, byIdx = {}, recipes = {}, recipeCount = 0, orders = {}, events = {}, eventsById = {} }
  local count = 0
  for line in text:gmatch("[^\n]+") do
    count = count + 1
    if count > MAX_LINES then break end
    local f = Split(line, "\t")
    local k = f[1]
    if k == "V" then
      if f[2] ~= "1" then return nil, "versão " .. tostring(f[2]) .. " dos dados (atualize o addon)" end
      d.version, d.guildId, d.guild, d.at = 1, N(f[3]), S(f[4]), N(f[5])
    elseif not d.version then
      return nil, "formato desconhecido"
    elseif k == "M" then
      local m = {
        idx = N(f[2]), id = N(f[3]), name = S(f[4]) or "?", surname = S(f[5]), class = N(f[6]), level = N(f[7]), rank = N(f[8]),
        site = f[9] == "1", login = N(f[10]), profs = {}, recipeCount = 0,
      }
      for id, skill, max in (f[11] or ""):gmatch("(%d+):(%d*):(%d*)") do
        m.profs[#m.profs + 1] = { id = tonumber(id), skill = tonumber(skill), max = tonumber(max) }
      end
      m.full = m.surname and (m.name .. " " .. m.surname) or m.name
      m.whisper = m.surname and (m.name .. "-" .. m.surname) or m.name
      if m.idx and not d.byIdx[m.idx] then
        d.byIdx[m.idx] = m
        d.members[#d.members + 1] = m
      end
    elseif k == "R" then
      local idx = N(f[2])
      local m = idx and d.byIdx[idx]
      if m then
        for spell in (f[4] or ""):gmatch("%d+") do
          spell = tonumber(spell)
          local list = d.recipes[spell]
          if not list then
            list = {}
            d.recipes[spell] = list
            d.recipeCount = d.recipeCount + 1
          end
          list[#list + 1] = idx
          m.recipeCount = m.recipeCount + 1
        end
      end
    elseif k == "O" then
      d.orders[#d.orders + 1] = {
        id = N(f[2]), spell = N(f[3]), recipe = S(f[4]) or "?", qty = N(f[5]) or 1, status = S(f[6]) or "aberta", materials = S(f[7]),
        tip = N(f[8]), at = N(f[9]), from = { name = S(f[10]) or "?", whisper = S(f[11]) },
        crafter = S(f[12]) and { name = f[12], whisper = S(f[13]) } or nil,
        taker = S(f[14]) and { name = f[14], whisper = S(f[15]) } or nil, note = S(f[16]),
      }
    elseif k == "E" then
      local e = {
        id = N(f[2]), kind = S(f[3]) or "evento", at = N(f[4]), dur = N(f[5]), slots = N(f[6]), going = N(f[7]) or 0, maybe = N(f[8]) or 0,
        tanks = N(f[9]) or 0, heals = N(f[10]) or 0, dps = N(f[11]) or 0, title = S(f[12]) or "?", signups = {},
      }
      d.events[#d.events + 1] = e
      if e.id then d.eventsById[e.id] = e end
    elseif k == "S" then
      local e = d.eventsById[N(f[2]) or -1]
      if e then e.signups[#e.signups + 1] = { name = S(f[3]) or "?", whisper = S(f[4]), role = S(f[5]), rsvp = S(f[6]) } end
    end
  end
  if not d.version then return nil, "formato desconhecido" end
  return d
end

local cachedText, cachedData, cachedWhy
--- Os dados da pasta ForjaDeOuro_Guilda (lidos uma vez por texto). Nil e o motivo quando não há.
function G.Data()
  local text = ForjaDeOuro_GuildaDados
  if text == nil then return nil, "sem dados" end
  if text ~= cachedText then
    cachedText = text
    cachedData, cachedWhy = G.Parse(text)
  end
  return cachedData, cachedWhy
end

--- Quem está no roster do jogo agora (online e zona), pelo nome em minúsculas, com e sem o "-sobrenome".
--- Vazio fora de guilda, em luta ou se o jogo não responder.
function G.Online()
  local out = {}
  if ns.Busy and ns.Busy() then return out end
  if not (IsInGuild and IsInGuild()) or not GetNumGuildMembers or not GetGuildRosterInfo then return out end
  local ok, total = pcall(GetNumGuildMembers)
  if not ok or Secret(total) or type(total) ~= "number" then return out end
  for i = 1, math.min(total, 1000) do
    local okRow, name, _, _, _, _, zone, _, _, online = pcall(GetGuildRosterInfo, i)
    if okRow and type(name) == "string" and not Secret(name) then
      local info = {
        online = not Secret(online) and online == true,
        zone = (type(zone) == "string" and not Secret(zone) and zone ~= "") and zone or nil,
      }
      local key = name:lower()
      out[key] = info
      local short = key:match("^([^%-]+)%-")
      if short and out[short] == nil then out[short] = info end
    end
  end
  return out
end

--- O que o roster do jogo diz de um membro (ou nil).
function G.OnlineOf(online, m)
  if not m then return nil end
  return (m.whisper and online[m.whisper:lower()]) or (m.name and online[m.name:lower()]) or nil
end

--- O membro que é este personagem (pelo nome), ou nil.
function G.Me(d)
  local ok, me = pcall(UnitName, "player")
  if not ok or type(me) ~= "string" or Secret(me) then return nil end
  for _, m in ipairs(d.members) do
    if m.name == me then return m end
  end
end

local spellNames, spellLower = {}, {}
--- Nome da receita no idioma do seu jogo (o jogo já conhece todos os feitiços). Sem resposta, pergunta de novo
--- da próxima vez (o jogo pode ainda não ter carregado o nome).
function G.SpellName(spell)
  local name = spellNames[spell]
  if name == nil then
    local get = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
    local ok, value = pcall(get or error, spell)
    if ok and type(value) == "string" and not Secret(value) and value ~= "" then
      name = value
      spellNames[spell], spellLower[spell] = value, value:lower()
    end
  end
  return name
end

--- Receitas da guilda cujo nome contém o texto (sem diferenciar maiúsculas), com quem sabe.
function G.Search(d, query, limit)
  local q = ((query or ""):lower():gsub("^%s+", ""):gsub("%s+$", ""))
  local out = {}
  if #q < 2 then return out end
  for spell, idxs in pairs(d.recipes) do
    local name = G.SpellName(spell)
    if name and spellLower[spell]:find(q, 1, true) then out[#out + 1] = { spell = spell, name = name, members = idxs } end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  for i = #out, (limit or 60) + 1, -1 do out[i] = nil end
  return out
end

--- Encomendas que são suas para fazer: pedidas a você, ou abertas para quem sabe a receita (e você sabe).
function G.ForMe(d, me, order)
  if not me then return false end
  if order.crafter then return order.crafter.name == me.full end
  if order.status ~= "aberta" then return order.taker ~= nil and order.taker.name == me.full end
  for _, idx in ipairs(d.recipes[order.spell] or {}) do
    if idx == me.idx then return order.from.name ~= me.full end
  end
  return false
end

--- "2o 15p 30c" a partir de cobre.
function G.Coins(copper)
  copper = math.floor(tonumber(copper) or 0)
  local g, s, c = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = g .. "o" end
  if s > 0 then parts[#parts + 1] = s .. "p" end
  if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
  return table.concat(parts, " ")
end

--- Dia e hora de Brasília (−03:00, sem horário de verão) de uma hora do site.
function G.When(t)
  if type(t) ~= "number" then return "?" end
  local days = { "dom", "seg", "ter", "qua", "qui", "sex", "sáb" }
  local wday = tonumber(date("!%w", t - 3 * 3600)) or 0
  return days[wday + 1] .. " " .. date("!%d/%m %H:%M", t - 3 * 3600)
end
