-- Forja de Ouro: dados da guilda no jogo. O site grava a pasta ForjaDeOuro_Guilda (pelo vigia do PC ou pelo
-- "Enviar do PC" dos amigos) com um único texto, ForjaDeOuro_GuildaDados: membros, profissões e receitas,
-- encomendas abertas e próximos eventos. Quem não tem a pasta recebe o mesmo texto do addon de um colega
-- (Repasse.lua, guardado em ForjaDeOuroRepasse); vale o mais novo dos dois. Aqui esse texto é lido (nunca
-- executado) e juntado ao roster do jogo, que diz quem está online. A janela fica em GuildaJanela.lua e abre com
-- /forja guilda.
--
-- Nomes no Forever (sonda de 16/12): o roster, o remetente das mensagens e o sussurro usam o nome completo com
-- espaço ("Tião Grandão"); o GUID traz o id do personagem na API em hexadecimal.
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
-- Número só de dígitos (até 12): "nan", "inf", "1e30" ou "0x10" de um texto estranho viram "sem valor"
local function N(v)
  if type(v) ~= "string" or #v > 12 or not v:match("^%d+$") then return nil end
  return tonumber(v)
end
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
      -- (6º campo, desde o site de 17/12: a versão mais nova do addon, para avisar quem está atrás)
      d.latest = (type(f[6]) == "string" and #f[6] <= 20 and f[6]:match("^%d+%.%d+%.%d+$")) and f[6] or nil
    elseif not d.version then
      return nil, "formato desconhecido"
    elseif k == "M" then
      local m = {
        idx = N(f[2]), id = N(f[3]), name = S(f[4]) or "?", surname = S(f[5]), class = N(f[6]), level = N(f[7]), rank = N(f[8]),
        site = f[9] == "1", login = N(f[10]), profs = {}, recipeCount = 0,
      }
      for id, skill, max in (f[11] or ""):gmatch("(%d+):(%d*):(%d*)") do
        if N(id) then m.profs[#m.profs + 1] = { id = N(id), skill = N(skill), max = N(max) } end
      end
      m.full = m.surname and (m.name .. " " .. m.surname) or m.name
      m.whisper = m.full
      if m.idx and not d.byIdx[m.idx] then
        d.byIdx[m.idx] = m
        d.members[#d.members + 1] = m
      end
    elseif k == "R" then
      local idx = N(f[2])
      local m = idx and d.byIdx[idx]
      if m then
        for digits in (f[4] or ""):gmatch("%d+") do
          local spell = N(digits)
          if spell then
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

--- A hora (do site) em que um texto de dados foi gerado, lida só da primeira linha. Nil se não for um texto válido.
function G.TextAt(text)
  if type(text) ~= "string" or Secret(text) then return nil end
  local version, at = text:match("^V\t(%d+)\t[^\t\n]*\t[^\t\n]*\t(%d+)")
  return version == "1" and tonumber(at) or nil
end

--- O texto dos dados mais novo e de onde veio: "pasta" (gravado pelo site) ou "repasse" (de um colega), e quem mandou.
function G.Text()
  local file = ForjaDeOuro_GuildaDados
  if type(file) ~= "string" or Secret(file) then file = nil end
  local r = ForjaDeOuroRepasse
  local relay = type(r) == "table" and type(r.dados) == "string" and not Secret(r.dados) and r.dados or nil
  if relay and (not file or (G.TextAt(relay) or 0) > (G.TextAt(file) or 0)) then return relay, "repasse", r.de end
  return file, file and "pasta" or nil
end

local cachedText, cachedData, cachedWhy
--- Os dados da guilda (lidos uma vez por texto). Nil e o motivo quando não há.
function G.Data()
  local text, from, by = G.Text()
  if text == nil then return nil, "sem dados" end
  if text ~= cachedText then
    cachedText = text
    cachedData, cachedWhy = G.Parse(text)
  end
  if cachedData then cachedData.from, cachedData.by = from, type(by) == "string" and by or nil end
  return cachedData, cachedWhy
end

--- "1.4.1" é mais nova que "1.4.0"? Só números separados por ponto; fora disso, nunca (não dá aviso falso).
function G.Newer(a, b)
  if type(a) ~= "string" or type(b) ~= "string" or #a > 20 or #b > 20 then return false end
  if not a:match("^%d+[%.%d]*$") or not b:match("^%d+[%.%d]*$") then return false end
  local pa, pb = {}, {}
  for n in a:gmatch("%d+") do pa[#pa + 1] = tonumber(n) end
  for n in b:gmatch("%d+") do pb[#pb + 1] = tonumber(n) end
  for i = 1, math.max(#pa, #pb) do
    local x, y = pa[i] or 0, pb[i] or 0
    if x ~= y then return x > y end
  end
  return false
end

--- A versão mais nova do addon que os dados do site trazem, se for mais nova que esta. Senão, nil.
function G.UpdateAvailable()
  local d = G.Data()
  if d and G.Newer(d.latest, ns.VERSION) then return d.latest end
end

local warned = false
--- Uma vez por sessão, fora de luta: se há versão nova do addon, avisa no chat.
function G.UpdateNotice()
  if warned or (ns.Busy and ns.Busy()) then return end
  local latest = G.UpdateAvailable()
  if not latest then return end
  warned = true
  print(("%s: há uma versão nova do addon (%s; a sua é %s). Atualize pelo WowUp; /forja diz como."):format(ns.PREFIX or "Forja de Ouro", latest, tostring(ns.VERSION)))
end

--- Quem está no roster do jogo agora (online e zona), pelo nome completo em minúsculas ("tião grandão").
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
      out[name:lower()] = info
    end
  end
  return out
end

--- O que o roster do jogo diz de um membro (ou nil).
function G.OnlineOf(online, m)
  if not m or type(m.full) ~= "string" then return nil end
  return online[m.full:lower()]
end

--- O id deste personagem na API, que o jogo põe no GUID em hexadecimal ("Player-6925-05D78E9A" → 98012826).
function G.MyCharId()
  local ok, guid = pcall(UnitGUID, "player")
  if not ok or type(guid) ~= "string" or Secret(guid) then return nil end
  local hex = guid:match("^Player%-%d+%-(%x+)$")
  return hex and tonumber(hex, 16) or nil
end

--- O nome completo deste personagem, como o roster e o chat mostram ("Tião Grandão"), ou nil.
function G.MyName()
  local ok, full = pcall(GetUnitName or error, "player", true)
  if ok and type(full) == "string" and not Secret(full) and full ~= "" then return full end
end

--- O membro que é este personagem: pelo id do GUID; sem ele, pelo nome completo. Nil se não estiver nos dados.
function G.Me(d)
  local id = G.MyCharId()
  if id then
    for _, m in ipairs(d.members) do
      if m.id == id then return m end
    end
  end
  local full = G.MyName()
  if not full then return nil end
  for _, m in ipairs(d.members) do
    if m.full == full then return m end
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
  if type(t) ~= "number" or t < 0 or t > 4102444800 then return "?" end -- (até 2100: o jogo no Windows não passa de 3000)
  local days = { "dom", "seg", "ter", "qua", "qui", "sex", "sáb" }
  local wday = tonumber(date("!%w", t - 3 * 3600)) or 0
  return days[wday + 1] .. " " .. date("!%d/%m %H:%M", t - 3 * 3600)
end
