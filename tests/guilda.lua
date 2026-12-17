-- Testes da janela da guilda (Guilda.lua e GuildaJanela.lua, addon 1.3.0) com o jogo simulado.
local t = ...
local W, ADDON_DIR, test, eq, truthy, has = t.W, t.ADDON_DIR, t.test, t.eq, t.truthy, t.has

-- Texto como o site grava (src/server/guild/addon-data.ts); o horário é de 16/12/2026 16:00 de Brasília
local AT = 1797447600
local DADOS = table.concat({
  "V\t1\t3033003\tSpecial Grade\t" .. AT,
  "M\t1\t10\tTião\tGrandão\t1\t60\t3\t1\t1797400000\t165:300:300,185:150:300",
  "M\t2\t20\tSeuzu\tRegazza\t5\t60\t1\t0\t1797300000\t171:290:300",
  "M\t3\t30\tBank\tGojo\t5\t1\t0\t0\t\t",
  "R\t1\t165\t19097,10650",
  "R\t2\t171\t11479,19097",
  "O\t4\t19097\tDevilsaur Leggings\t1\taberta\tlevo\t22900\t1797437204\tSeuzu Regazza\tSeuzu-Regazza\t\t\t\t\tMando o couro \"hoje\"",
  "O\t5\t11479\tTransmute: Iron to Gold\t2\taceita\tcompra\t\t1797437204\tTião Grandão\tTião-Grandão\tSeuzu Regazza\tSeuzu-Regazza\tSeuzu Regazza\tSeuzu-Regazza\t",
  "E\t2\traide\t1797552000\t180\t20\t1\t1\t1\t0\t0\tZul'Gurub",
  "S\t2\tTião Grandão\tTião-Grandão\ttanque\tvou",
  "S\t2\tSeuzu Regazza\tSeuzu-Regazza\tcura\ttalvez",
}, "\n")

local function withData(text, version)
  local w = W.new()
  if version then w.version = version end
  w.guid = "Player-6925-0000000A" -- (Tião Grandão: id 10 da API, em hexadecimal no GUID)
  w.fullName = "Tião Grandão"
  w.env.ForjaDeOuro_GuildaDados = text
  w.epoch = AT + 3600 - 0 -- (uma hora depois dos dados)
  w.load(ADDON_DIR)
  return w
end


print("Guilda")

test("lê o texto do site: membros, receitas, encomendas e eventos", function()
  local w = withData(DADOS)
  local G = w.private.Guilda
  local d = G.Data()
  truthy(d, "dados lidos")
  eq(d.guild, "Special Grade", "guilda")
  eq(#d.members, 3, "membros")
  eq(d.byIdx[1].whisper, "Tião Grandão", "sussurro com o nome completo, com espaço (como o roster do Forever)")
  eq(#d.recipes[19097], 2, "dois sabem a receita")
  eq(d.recipeCount, 3, "receitas distintas")
  eq(d.orders[1].note, 'Mando o couro "hoje"', "recado com aspas")
  eq(d.orders[2].crafter.name, "Seuzu Regazza", "artesão")
  eq(#d.events[1].signups, 2, "inscritos")
end)

test("texto de outra versão ou estranho não é lido", function()
  local w = withData("V\t2\t1\tX\t1")
  local d, why = w.private.Guilda.Data()
  eq(d, nil, "sem dados")
  truthy(why:find("versão 2"), "motivo")
  w.env.ForjaDeOuro_GuildaDados = "lixo\nM\t1"
  eq(w.private.Guilda.Data(), nil, "lixo")
  w.env.ForjaDeOuro_GuildaDados = 42
  eq(w.private.Guilda.Data(), nil, "não é texto")
end)

test("/forja guilda abre a janela com os membros, online primeiro", function()
  local w = withData(DADOS)
  w.roster = { { "Seuzu Regazza", true, "Orgrimmar" }, { "Tião Grandão", false } }
  w.env.SlashCmdList.FORJADEOURO("guilda")
  local J = w.private.GuildaJanela
  truthy(J.Shown(), "janela aberta")
  eq(w.calls.GuildRoster, 1, "pediu o roster")
  J.Select("membros")
  local items = J.Items()
  truthy(items[1].text:find("Seuzu Regazza", 1, true), "online primeiro")
  truthy(items[1].text:find("Orgrimmar", 1, true), "zona de quem está online")
  eq(items[1].whisper, "Seuzu Regazza", "sussurro com o nome do roster")
  eq(items[1].invite, "Seuzu Regazza", "convidar quem está online")
  J.Invite(items[1].invite)
  eq(w.invites[1], "Seuzu Regazza", "convite com o nome do roster")
  eq(items[2].invite, nil, "offline: sem Convidar")
  eq(#items, 3, "todos os membros")
  eq(items[3].whisper, nil, "offline (no roster): sem o botão Sussurrar")
  truthy(items[2].text:find("Bank Gojo", 1, true), "depois os offline, pelo posto")
  truthy(items[3].text:find("há 14 h", 1, true), "último login de quem está offline")
  w.env.SlashCmdList.FORJADEOURO("guilda")
  eq(J.Shown(), false, "o mesmo comando fecha")
end)

test("busca quem faz pelo nome da receita (nome do jogo)", function()
  local w = withData(DADOS)
  w.env.SlashCmdList.FORJADEOURO("guilda")
  local J, G = w.private.GuildaJanela, w.private.Guilda
  local found = G.Search(G.Data(), "feitiço 1909")
  eq(#found, 1, "uma receita")
  eq(#found[1].members, 2, "dois sabem")
  eq(#G.Search(G.Data(), "x"), 0, "busca curta não procura")
  J.Select("profissoes")
  has((function() local l = {} for _, i in ipairs(J.Items()) do l[#l + 1] = i.text end return l end)(), "Couraria", "sem busca: profissões")
end)

test("encomendas: as suas primeiro; sussurrar abre o chat para quem pediu", function()
  local w = withData(DADOS)
  w.env.SlashCmdList.FORJADEOURO("guilda")
  local J = w.private.GuildaJanela
  J.Select("encomendas")
  local items = J.Items()
  eq(items[1].text, "|cffd4a24cPara você|r", "seção para você")
  truthy(items[2].text:find("Devilsaur Leggings", 1, true), "Tião sabe a receita da encomenda aberta")
  J.Whisper(items[2].whisper)
  eq(w.tells[1], "Seuzu Regazza", "sussurro para quem pediu")
  local all = {}
  for _, i in ipairs(items) do all[#all + 1] = i.text end
  has(all, "Abertas na guilda", "as outras")
  has(all, "gorjeta 2o 29p", "gorjeta em moedas")
end)

test("eventos com data de Brasília e inscritos", function()
  local w = withData(DADOS)
  w.env.SlashCmdList.FORJADEOURO("guilda")
  local J = w.private.GuildaJanela
  J.Select("eventos")
  local all = {}
  for _, i in ipairs(J.Items()) do all[#all + 1] = i.text end
  has(all, "qui 17/12 21:00", "dia e hora de Brasília")
  has(all, "Zul'Gurub", "nome")
  has(all, "· talvez", "quem talvez vá")
end)

test("não abre em luta, e sem dados explica como chegam", function()
  local w = withData(nil)
  w.combat = true
  w.env.SlashCmdList.FORJADEOURO("guilda")
  eq(w.private.GuildaJanela.Shown(), false, "fechada em luta")
  has(w.printed, "não abre em luta", "aviso")
  w.combat = false
  w.env.SlashCmdList.FORJADEOURO("guilda")
  local all = {}
  for _, i in ipairs(w.private.GuildaJanela.Items()) do all[#all + 1] = i.text end
  has(all, "Sem os dados da guilda", "explica")
end)

test("entrar em luta fecha a janela; a busca redesenha depois de digitar", function()
  local w = withData(DADOS)
  w.env.SlashCmdList.FORJADEOURO("guilda")
  local J = w.private.GuildaJanela
  local f = w.env.ForjaDeOuroGuilda
  local box
  for _, fr in ipairs(w.frames) do if fr.kind == "EditBox" then box = fr end end
  box:SetText("feitiço 1909")
  box.scripts.OnTextChanged(box)
  box.scripts.OnTextChanged(box)
  eq(J.Items()[1].text:find("Feitiço 19097", 1, true), nil, "ainda não redesenhou")
  w.advance(0.3)
  truthy(J.Items()[1].text:find("Feitiço 19097", 1, true), "resultado da busca")
  f.script(f, "PLAYER_REGEN_DISABLED")
  eq(J.Shown(), false, "fechou ao entrar em luta")
end)

test("roster que dá erro não impede a janela", function()
  local w = withData(DADOS)
  w.env.GetGuildRosterInfo = function() error("quebrou") end
  w.env.SlashCmdList.FORJADEOURO("guilda")
  truthy(w.private.GuildaJanela.Shown(), "abriu")
  truthy(#w.private.GuildaJanela.Items() > 0, "com linhas")
end)

test("/forja mostra de quando são os dados da guilda", function()
  local w = withData(DADOS)
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Guilda Special Grade: dados do site de qua 16/12 16:00", "linha da guilda")
end)

test("quem sou eu: pelo GUID; sem ele, pelo nome completo; nunca só pelo primeiro nome", function()
  local w = withData(DADOS)
  local G = w.private.Guilda
  eq(G.MyCharId(), 10, "id do GUID")
  eq(G.Me(G.Data()).full, "Tião Grandão", "pelo GUID")
  w.guid = "Player-6925-000000FF"
  eq(G.Me(G.Data()).full, "Tião Grandão", "GUID de fora dos dados: pelo nome completo")
  w.fullName = "Tião Xamã"
  eq(G.Me(G.Data()), nil, "outro Tião não é o Tião Grandão")
  w.guid = "Player-6925-00000014"
  eq(G.Me(G.Data()).full, "Seuzu Regazza", "GUID de outro membro")
end)

test("online pelo nome completo: dois membros com o mesmo primeiro nome não se confundem", function()
  local dados = DADOS .. "\nM\t4\t40\tTião\tBancão\t1\t20\t4\t0\t\t"
  local w = withData(dados)
  w.roster = { { "Tião Bancão", true, "Stormwind" }, { "Tião Grandão", false } }
  local G = w.private.Guilda
  local d, online = G.Data(), G.Online()
  eq(G.OnlineOf(online, d.byIdx[4]).online, true, "Tião Bancão online")
  eq(G.OnlineOf(online, d.byIdx[1]).online, false, "Tião Grandão offline")
  eq(G.OnlineOf(online, d.byIdx[2]), nil, "fora do roster")
end)

test("versão nova do addon nos dados do site: um aviso por sessão, fora de luta, e a linha no /forja", function()
  local com = DADOS:gsub("^V\t1\t3033003\tSpecial Grade\t" .. AT, "V\t1\t3033003\tSpecial Grade\t" .. AT .. "\t1.4.1")
  local w = withData(com, "1.4.0")
  w.combat = true
  w.fire("PLAYER_ENTERING_WORLD")
  w.advance(25)
  local function count()
    local n = 0
    for _, l in ipairs(w.printed) do if l:find("versão nova do addon (1.4.1; a sua é 1.4.0)", 1, true) then n = n + 1 end end
    return n
  end
  eq(count(), 0, "em luta não avisa")
  w.combat = false
  w.fire("PLAYER_ENTERING_WORLD")
  w.advance(25)
  w.fire("PLAYER_ENTERING_WORLD")
  w.advance(25)
  eq(count(), 1, "um aviso só")
  w.printed = {}
  w.env.SlashCmdList.FORJADEOURO("")
  local line
  for _, l in ipairs(w.printed) do if l:find("Versão nova do addon: 1.4.1", 1, true) then line = l end end
  truthy(line and line:find("Instalar pela URL", 1, true), "o /forja diz como atualizar")
  eq(w.errors and #w.errors or 0, 0, "sem erro")
end)

test("versão igual, mais velha, estranha ou ausente não avisa", function()
  for _, v in ipairs({ "1.4.0", "1.3.9", "9.9", "1.4.1-beta", "x", "" }) do
    local com = DADOS:gsub("^V\t1\t3033003\tSpecial Grade\t" .. AT, "V\t1\t3033003\tSpecial Grade\t" .. AT .. "\t" .. v)
    local w = withData(com, "1.4.0")
    w.fire("PLAYER_ENTERING_WORLD")
    w.advance(25)
    for _, l in ipairs(w.printed) do truthy(not l:find("versão nova", 1, true), "não avisa com " .. v) end
    eq(w.env.ForjaDeOuro_GuildaDados ~= nil, true)
  end
  local w = withData(DADOS:gsub("^V\t1\t3033003\tSpecial Grade\t" .. AT, "V\t1\t3033003\tSpecial Grade\t" .. AT .. "\t1.4.1"), "?")
  w.fire("PLAYER_ENTERING_WORLD")
  w.advance(25)
  for _, l in ipairs(w.printed) do truthy(not l:find("versão nova", 1, true), "versão desconhecida do addon não avisa") end
end)
