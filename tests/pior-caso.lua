-- Escreve na saída o maior ForjaDeOuroDB que o addon consegue gravar, no formato do arquivo do jogo:
-- a conta cheia de personagens, os dois tetos (leilões e cartas) no limite e cada campo no maior
-- tamanho. O teste do site (scripts/addon/addon.test.ts) confere que esse arquivo passa no envio do PC.
-- Os registros passam pelo addon de verdade (login, leilão e correio abertos) antes de serem escritos.
-- Uso: luajit addon/tests/pior-caso.lua
local here = arg[0]:gsub("[^/]+$", "")
package.path = here .. "?.lua;" .. package.path
local W = require("wow")
local ADDON_DIR = os.getenv("FORJA_ADDON_DIR") or (here .. "../ForjaDeOuro")

local function source(file)
  local f = assert(io.open(ADDON_DIR .. "/" .. file, "rb"))
  local s = f:read("*a")
  f:close()
  return s
end
local leiloes = source("Leiloes.lua")
local MAX_A, MAX_M = leiloes:match("local MAX_A, MAX_M = (%d+), (%d+)")
local MAX_WHO = leiloes:match("local MAX_WHO = (%d+)")
MAX_A, MAX_M, MAX_WHO = assert(tonumber(MAX_A)), assert(tonumber(MAX_M)), assert(tonumber(MAX_WHO))
local recargas = setfenv(assert(loadstring(source("Recargas.lua"))), {})
local catalog = {}
setfenv(recargas, catalog)()
catalog = catalog.ForjaDeOuro_Recargas

local w = W.new()
local now = w.env.time()
local GOLD = 99999999999 -- o teto de ouro do jogo moderno, em cobre (11 dígitos)
local ME = w.guid

-- A conta cheia: MAX_WHO personagens, todos com todas as recargas lidas; este é o último
local chars, who, side, perChar = {}, {}, {}, {}
for i = 1, MAX_WHO do
  local guid = i == MAX_WHO and ME or ("Player-6925-0%07X"):format(0x1000000 + i)
  local spells, items = {}, {}
  for _, id in ipairs(catalog.spells) do spells[id] = now + 3 * 86400 end
  for item in pairs(catalog.items) do
    local line = "item=4231929.9/255600.0 feitico=4231929.9/255600.0 agora=4231929.9"
    items[item] = { has = true, seen = now, ready = now + 3 * 86400, raw = { uso = line, forja = line, saida = line, entrada = line } }
  end
  chars[guid] = { name = ("é"):rep(12), addon = "1.2.0", at = now, spells = spells, items = items }
  who[i], side[i], perChar[i] = guid, "Alliance", now
end

local function line(fields) return table.concat(fields, ";") end
local a, m = {}, {}
for i = 1, MAX_A do
  -- w;item;qty0;qty;buy;bid;src;first;seen;left;st;sold;canc;gone;back
  a[4294960000 + i] = line({ MAX_WHO, 9999999, 99999, 99999, GOLD, GOLD, "l", now - i, now - i, 172800, 1, now - i, now - i, now - i, 999 })
end
for i = 1, MAX_M do
  -- w;kind;item;name;qty;money;bid;dep;cut;exp;first;seen
  m[i] = line({ MAX_WHO, "v", 9999999, ("é"):rep(40), 99999, GOLD, GOLD, GOLD, GOLD, now + 30 * 86400, now - i, now - i })
end
w.saved = {
  version = 2, addon = "1.2.0", chars = chars,
  erro = { msg = ("x"):rep(300), at = now, addon = "1.2.0" },
  repasseOff = true, repasseErr = { msg = ("x"):rep(300), at = now, addon = "1.4.0" },
  ah = {
    v = 1, who = who, side = side, a = a, m = m,
    list = perChar, listN = perChar, mail = perChar, mailN = perChar,
    raw = { keys = ("x"):rep(200), full = "incompleta", created = "number", canceled = "number", subj = ("x"):rep(60), types = ("x"):rep(120), item = "diferente" },
    err = { msg = ("x"):rep(300), at = now, addon = "1.2.0" },
  },
}

-- Banco da guilda cheio: todas as abas com um item diferente em cada espaço e os registros completos
local banco = source("Banco.lua")
local MAX_TABS, MAX_SLOTS, MAX_LOG = banco:match("local MAX_TABS, MAX_SLOTS, MAX_LOG = (%d+), (%d+), (%d+)")
MAX_TABS, MAX_SLOTS, MAX_LOG = assert(tonumber(MAX_TABS)), assert(tonumber(MAX_SLOTS)), assert(tonumber(MAX_LOG))
w.guildName = ("é"):rep(12)
w.bank.money = GOLD
for tab = 1, MAX_TABS do
  local slots, log = {}, {}
  for slot = 1, MAX_SLOTS do slots[slot] = { 9000000 + tab * 1000 + slot, 99999, ("é"):rep(30) } end
  for i = 1, MAX_LOG do log[i] = { "withdraw", ("é"):rep(30), 9999999, 99999, 9, 11, 30, 23 } end
  w.bank.tabs[tab] = { name = ("é"):rep(30), slots = slots }
  w.bank.log[tab] = log
end
for i = 1, MAX_LOG do w.bank.moneyLog[i] = { "withdraw", ("é"):rep(30), GOLD, 9, 11, 30, 23 } end

w.load(ADDON_DIR)
w.combat = true -- (a leitura do login fica para depois: as recargas guardadas continuam no maior tamanho)
w.fire("PLAYER_ENTERING_WORLD", true, false)
w.advance(3.1)
w.combat = false
w.fire("AUCTION_HOUSE_SHOW")
w.advance(1.6)
w.fire("AUCTION_HOUSE_CLOSED")
w.openMail()
w.fire("MAIL_CLOSED")
w.fire("GUILDBANKFRAME_OPENED")
for tab = 1, MAX_TABS do
  w.bank.tab = tab
  w.fire("GUILDBANKBAGSLOTS_CHANGED")
  w.advance(0.5)
  w.fire("GUILDBANKLOG_UPDATE")
end
w.fire("GUILDBANKFRAME_CLOSED")

local db = w.env.ForjaDeOuroDB
local countA, countM = 0, #db.ah.m
for _ in pairs(db.ah.a) do countA = countA + 1 end
assert(countA == MAX_A and countM == MAX_M, ("o addon não manteve os tetos cheios: %d leilões, %d cartas"):format(countA, countM))
assert(db.ah.err.msg == ("x"):rep(300) and #db.ah.who == MAX_WHO, "o addon mexeu no que não devia")
local spells = 0
for _ in pairs(db.chars[ME].spells) do spells = spells + 1 end
assert(spells == #catalog.spells, "as recargas deste personagem não ficaram no maior tamanho")
local tabsRead = 0
for _ in pairs(db.banco.tabs) do tabsRead = tabsRead + 1 end
assert(tabsRead == MAX_TABS and db.banco.logMoney, "o banco da guilda não ficou cheio")

-- O formato do arquivo do jogo: sem recuo, fim de linha CRLF, lista como `valor, -- [i]`
local out = {}
local function put(s) out[#out + 1] = s end
local function scalar(v)
  if type(v) == "string" then return ("%q"):format(v):gsub("\\\n", "\\n") end
  if type(v) == "number" then return v == math.floor(v) and ("%.0f"):format(v) or tostring(v) end
  return tostring(v)
end
local function write(v)
  local n = #v
  for i = 1, n do
    if type(v[i]) == "table" then put("{\r\n") write(v[i]) put("}, -- [" .. i .. "]\r\n") else put(scalar(v[i]) .. ", -- [" .. i .. "]\r\n") end
  end
  local keys = {}
  for k in pairs(v) do
    if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then keys[#keys + 1] = k end
  end
  table.sort(keys, function(x, y) return tostring(x) < tostring(y) end)
  for _, k in ipairs(keys) do
    local key = type(k) == "number" and ("[%.0f]"):format(k) or ("[%q]"):format(k)
    if type(v[k]) == "table" then put(key .. " = {\r\n") write(v[k]) put("},\r\n") else put(key .. " = " .. scalar(v[k]) .. ",\r\n") end
  end
end
put("\r\nForjaDeOuroDB = {\r\n")
write(db)
put("}\r\n")
io.write(table.concat(out))
