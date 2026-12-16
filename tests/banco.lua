-- Testes do banco da guilda (Banco.lua, addon 1.3.0) com o jogo simulado.
local t = ...
local W, ADDON_DIR, test, eq, truthy, has = t.W, t.ADDON_DIR, t.test, t.eq, t.truthy, t.has

local function loaded()
  local w = W.new()
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.bank.money = 1234567
  w.bank.tabs[1] = { name = "Couro; e ;peles", slots = { [1] = { 4234, 20 }, [2] = { 4234, 12 }, [5] = { 8170, 3 } } }
  w.bank.tabs[2] = { name = "Oficiais", viewable = false, slots = { [1] = { 2589, 1 } } }
  w.bank.log[1] = { { "deposit", "Seuzu", 4234, 20, 0, 0, 1, 2 }, { "withdraw", "Tião", 8170, 1, 0, 0, 0, 5 } }
  w.bank.moneyLog = { { "deposit", "Tião", 50000, 0, 0, 2, 0 } }
  return w
end

print("Banco da guilda")

test("ao abrir o banco: lê o ouro e a aba aberta, com os itens somados", function()
  local w = loaded()
  w.fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 10)
  w.advance(0.5)
  local b = w.db().banco
  eq(b.g, "Special Grade", "guilda")
  eq(b.money, 1234567, "ouro")
  local at, name, items = b.tabs[1]:match("^(%d+);([^;]*);(.*)$")
  truthy(at, "linha da aba")
  eq(name, "Couro  e  peles", "nome sem separadores")
  eq(items, "4234:32:Item 4234,8170:3:Item 8170", "itens somados por item, com o nome do jogo")
  eq(w.calls.QueryGuildBankTab, nil, "nenhum pedido ao jogo")
end)

test("troca de aba: lê a nova; aba que você não pode ver fica de fora", function()
  local w = loaded()
  w.fire("GUILDBANKFRAME_OPENED")
  w.advance(0.5)
  w.bank.tab = 2
  w.fire("GUILDBANKBAGSLOTS_CHANGED")
  w.fire("GUILDBANKBAGSLOTS_CHANGED")
  w.advance(0.5)
  eq(w.db().banco.tabs[2], nil, "sem permissão de ver")
  w.bank.tabs[2].viewable = true
  w.fire("GUILDBANKBAGSLOTS_CHANGED")
  w.advance(0.5)
  truthy(w.db().banco.tabs[2]:find(";2589:1:Item 2589$"), "aba 2 lida")
end)

test("nome do item curto, sem separadores e sem partir acento", function()
  local w = loaded()
  w.bank.tabs[1].slots = { [1] = { 4234, 1, "Poção: de; cura|maior, éééééééééééé" } }
  w.fire("GUILDBANKFRAME_OPENED")
  w.advance(0.5)
  local items = w.db().banco.tabs[1]:match(";([^;]*)$")
  local id, qty, name = items:match("^(%d+):(%d+):(.*)$")
  eq(id .. ":" .. qty, "4234:1", "item e quantidade")
  truthy(#name <= 24 and not name:find("[;,:|]"), "nome curto e limpo: " .. name)
  eq(name:sub(1, 11), "Poção  de", "começo do nome")
  truthy(not name:find("[\194-\244]$"), "não termina no meio de um acento")
end)

test("corte exato na fronteira de um acento mantém o último caractere", function()
  local w = loaded()
  w.bank.tabs[1].slots = { [1] = { 4234, 1, ("é"):rep(12) .. "xyz" }, [2] = { 8170, 1, "x" .. ("é"):rep(12) } }
  w.fire("GUILDBANKFRAME_OPENED")
  w.advance(0.5)
  local items = w.db().banco.tabs[1]:match(";([^;]*)$")
  eq(items, "4234:1:" .. ("é"):rep(12) .. ",8170:1:x" .. ("é"):rep(11), "12 acentos cabem em 24 bytes; com o x, só 11")
end)

test("registros de itens e de ouro, do mais novo para o mais velho", function()
  local w = loaded()
  w.fire("GUILDBANKFRAME_OPENED")
  w.fire("GUILDBANKLOG_UPDATE")
  local b = w.db().banco
  truthy(b.log[1]:find(";withdraw,Tião,8170,1,5;deposit,Seuzu,4234,20,26$"), "registro da aba: " .. tostring(b.log[1]))
  truthy(b.logMoney:find(";deposit,Tião,50000,48$"), "registro do ouro: " .. tostring(b.logMoney))
end)

test("banco fechado, em luta ou sem guilda: não lê", function()
  local w = loaded()
  w.fire("GUILDBANKBAGSLOTS_CHANGED")
  w.advance(0.5)
  eq(w.db().banco, nil, "banco fechado")
  w.fire("GUILDBANKFRAME_OPENED")
  w.combat = true
  w.fire("GUILDBANKBAGSLOTS_CHANGED")
  w.advance(0.5)
  eq(w.db().banco.tabs, nil, "em luta")
end)

test("outra guilda substitui os dados da anterior", function()
  local w = loaded()
  w.fire("GUILDBANKFRAME_OPENED")
  w.advance(0.5)
  truthy(w.db().banco.tabs[1], "lido")
  w.guildName = "Outra"
  w.fire("GUILDBANK_UPDATE_MONEY")
  eq(w.db().banco.g, "Outra", "guilda nova")
  eq(w.db().banco.tabs, nil, "itens da anterior apagados")
end)

test("erro do jogo fica guardado e, depois de três, só o banco desliga", function()
  local w = loaded()
  w.env.GetGuildBankMoney = function() error("quebrou") end
  for _ = 1, 4 do w.fire("GUILDBANKFRAME_OPENED") end
  truthy(w.db().banco.err.msg:find("quebrou"), "erro guardado")
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Banco: leitura desligada", "o /forja avisa")
  has(w.printed, "Leilões: 0 ativos", "o resto do /forja continua")
end)
