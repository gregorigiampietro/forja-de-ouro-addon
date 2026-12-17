-- Testes do repasse entre os addons da guilda (Repasse.lua, addon 1.4.0) com o jogo simulado.
local t = ...
local W, ADDON_DIR, test, eq, truthy, has = t.W, t.ADDON_DIR, t.test, t.eq, t.truthy, t.has

local PREFIX = "ForjaGuilda"
local AT = 1797447600 -- (16/12/2026 16:00 de Brasília)

local function dados(at, guild, extra)
  return table.concat({
    "V\t1\t3033003\t" .. (guild or "Special Grade") .. "\t" .. at,
    "M\t1\t10\tTião\tGrandão\t1\t60\t3\t1\t1797400000\t165:300:300",
    "M\t2\t20\tSeuzu\tRegazza\t5\t60\t1\t0\t1797300000\t171:290:300",
    "R\t1\t165\t19097,10650",
    "O\t4\t19097\tDevilsaur Leggings\t1\taberta\tlevo\t22900\t1797437204\tSeuzu Regazza\tSeuzu-Regazza\t\t\t\t\tMando o couro ~hoje~",
    extra,
  }, "\n")
end

--- Dados grandes (vários membros com nomes acentuados), para muitas partes e cortes no meio de um acento.
local function grandes(at)
  local lines = { "V\t1\t3033003\tSpecial Grade\t" .. at }
  for i = 1, 60 do
    lines[#lines + 1] = ("M\t%d\t%d\tJoão%d\tAçaí Pão Ação Côco\t1\t60\t3\t0\t1797400000\t165:300:300,171:290:300"):format(i, 1000 + i, i)
  end
  return table.concat(lines, "\n")
end

--- Um mundo com o addon carregado e já dentro do jogo. `file` = dados da pasta; `relay` = o já repassado antes.
local function world(opts)
  opts = opts or {}
  local w = W.new({ saved = opts.saved or {}, savedChar = opts.relay })
  w.epoch = AT + 3600
  w.fullName = opts.name or "Tião Grandão"
  w.env.ForjaDeOuro_GuildaDados = opts.file
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  return w
end

local function sentOf(w, kind)
  local out = {}
  for _, m in ipairs(w.sent) do
    if m.prefix == PREFIX and (not kind or m.text:sub(1, 1) == kind) then out[#out + 1] = m end
  end
  return out
end

--- Liga dois (ou mais) mundos pelo canal da guilda: o que um manda, os outros recebem, a cada 0,25 s.
--- `drop(de, para, mensagem)` devolvendo true perde a mensagem no caminho.
local function run(worlds, seconds, drop)
  local cursor = {}
  for i = 1, #worlds do cursor[i] = #worlds[i].sent end
  for _ = 1, seconds * 4 do
    for _, w in ipairs(worlds) do w.advance(0.25) end
    for i, w in ipairs(worlds) do
      while cursor[i] < #w.sent do
        cursor[i] = cursor[i] + 1
        local m = w.sent[cursor[i]]
        if os.getenv("TRACE_REPASSE") then print(("      %7.2f %s: %s"):format(w.clock - 1000, w.fullName, m.text:sub(1, 44))) end
        for j, other in ipairs(worlds) do
          if j ~= i and m.channel == "GUILD" and not (drop and drop(w, other, m)) then other.hear(m.prefix, m.text, w.fullName) end
        end
      end
    end
  end
end

print("Repasse entre os addons da guilda")

test("ao entrar, avisa no canal da guilda o que tem (hora, tamanho e soma), só uma vez", function()
  local text = dados(AT)
  local w = world({ file = text })
  eq(#sentOf(w), 0, "nada logo ao entrar")
  w.advance(30)
  local h = sentOf(w, "H")
  eq(#h, 1, "um aviso")
  eq(h[1].channel, "GUILD", "canal da guilda")
  eq(h[1].text, ("H 1 %d %d %d"):format(AT, #text, w.private.Repasse.Sum(text)), "conteúdo do aviso")
  w.advance(3600)
  eq(#sentOf(w, "H"), 1, "sem aviso periódico")
  eq(#w.timers, 0, "nenhum temporizador pendente")
end)

test("dois addons: quem não tem os dados recebe do colega, e a janela mostra de quem vieram", function()
  local text = grandes(AT)
  truthy(#text > 4000, "dados com muitas partes")
  local a = world({ file = text, name = "Seuzu Regazza" })
  local b = world({ name = "Tião Grandão" })
  run({ a, b }, 120)
  local r = b.env.ForjaDeOuroRepasse
  truthy(r, "guardou o repassado")
  eq(r.dados, text, "texto idêntico, acentos inteiros")
  eq(r.de, "Seuzu Regazza", "de quem veio")
  local G = b.private.Guilda
  local d = G.Data()
  eq(d.from, "repasse", "a janela usa o repassado")
  eq(#d.members, 60, "membros")
  local parts = sentOf(a, "P")
  truthy(#parts > 20, "mandou em partes")
  for _, p in ipairs(parts) do
    truthy(#p.text <= 255, "parte cabe numa mensagem")
    local chunk = p.text:match("^P 1 %d+ %d+ %d+ %d+ (.+)$")
    local first = chunk:byte(1)
    truthy(first < 128 or first >= 192, "parte não começa no meio de um acento")
  end
  -- Ritmo: no máximo 6 seguidas, depois 1 por segundo
  local first = parts[1].at
  for i, p in ipairs(parts) do truthy(p.at >= first + math.max(0, i - 6) - 0.01, "ritmo do envio na parte " .. i) end
  b.env.SlashCmdList.FORJADEOURO("guilda")
  truthy(b.env.ForjaDeOuroGuilda.shown, "janela aberta")
  eq(#sentOf(b, "P"), 0, "quem recebeu não manda de volta")
end)

test("três addons: no máximo dois pedidos, uma transmissão só, os dois que precisam recebem", function()
  local text = dados(AT)
  local a = world({ file = text, name = "Seuzu Regazza" })
  local b = world({ name = "Tião Grandão" })
  local c = world({ file = dados(AT - 86400), name = "Bank Gojo" })
  run({ a, b, c }, 120)
  eq(b.env.ForjaDeOuroRepasse.dados, text, "B recebeu")
  eq(c.env.ForjaDeOuroRepasse.dados, text, "C (com dados de ontem) recebeu")
  local wants = #sentOf(b, "Q") + #sentOf(c, "Q")
  truthy(wants >= 1 and wants <= 2, "no máximo dois pedidos (o segundo só se os dois sortearem quase a mesma hora)")
  local streams = {}
  for _, p in ipairs(sentOf(a, "P")) do streams[p.text:match("^P 1 %d+ %d+ (%d+)")] = (streams[p.text:match("^P 1 %d+ %d+ (%d+)")] or 0) + 1 end
  eq(streams["1"], 1, "a primeira parte saiu uma vez só")
end)

test("dados mais novos na pasta valem mais que o repassado; o repassado mais novo vale mais que a pasta", function()
  local old, new = dados(AT - 3600), dados(AT)
  local w = world({ file = new, relay = { v = 1, dados = old, de = "Seuzu Regazza" } })
  eq(w.private.Guilda.Data().from, "pasta", "pasta mais nova")
  local w2 = world({ file = old, relay = { v = 1, dados = new, de = "Seuzu Regazza" } })
  local d = w2.private.Guilda.Data()
  eq(d.from, "repasse", "repassado mais novo")
  eq(d.by, "Seuzu Regazza", "de quem")
end)

--- Manda a um addon, como um colega, as partes de um texto (com soma e hora à escolha).
local function feed(w, sender, text, at, sum)
  local R = w.private.Repasse
  local enc = text:gsub("[~\n\t]", { ["~"] = "~~", ["\n"] = "~n", ["\t"] = "~t" })
  local parts = {}
  for i = 1, #enc, 150 do parts[#parts + 1] = enc:sub(i, i + 149) end
  for i, chunk in ipairs(parts) do
    w.hear(PREFIX, ("P 1 %d %d %d %d %s"):format(at, sum or R.Sum(text), i, #parts, chunk), sender)
  end
end

test("recusa: soma errada, outra guilda, hora no futuro, mais velho que o seu, versão estranha", function()
  local w = world({ file = dados(AT) })
  w.advance(30)
  local before = #w.sent
  w.hear(PREFIX, ("H 1 %d 300 77"):format(w.now() + 300), "Mau Membro")
  w.advance(10)
  eq(#w.sent, before, "aviso 5 min no futuro nem é pedido")
  feed(w, "Seuzu Regazza", dados(AT + 60), AT + 60, 12345)
  eq(w.env.ForjaDeOuroRepasse, nil, "soma errada")
  feed(w, "Seuzu Regazza", dados(AT + 120, "Outra Guilda"), AT + 120)
  eq(w.env.ForjaDeOuroRepasse, nil, "outra guilda")
  local future = w.now() + 3600
  feed(w, "Seuzu Regazza", dados(future), future)
  eq(w.env.ForjaDeOuroRepasse, nil, "do futuro")
  feed(w, "Seuzu Regazza", dados(AT - 60), AT - 60)
  eq(w.env.ForjaDeOuroRepasse, nil, "mais velho que o da pasta")
  local bad = "V\t2\t1\tSpecial Grade\t" .. (AT + 180)
  feed(w, "Seuzu Regazza", bad, AT + 180)
  eq(w.env.ForjaDeOuroRepasse, nil, "versão estranha")
  feed(w, "Seuzu Regazza", dados(AT + 240), AT + 240)
  eq(w.env.ForjaDeOuroRepasse.dados, dados(AT + 240), "o certo passa")
end)

test("tetos: partes demais, pedaço grande, montagens de mais de três colegas, mensagens demais de um colega", function()
  local w = world({})
  w.hear(PREFIX, ("P 1 %d 1 1 201 x"):format(AT), "Seuzu Regazza")
  w.hear(PREFIX, ("P 1 %d 1 1 2 %s"):format(AT, ("x"):rep(201)), "Seuzu Regazza")
  for _, who in ipairs({ "A Um", "B Dois", "C Tres", "D Quatro" }) do w.hear(PREFIX, ("P 1 %d 1 1 2 abc"):format(AT), who) end
  -- O quarto colega não abriu montagem: mesmo mandando a última parte, nada é aceito dele
  local text = dados(AT)
  feed(w, "D Quatro", text, AT)
  eq(w.env.ForjaDeOuroRepasse, nil, "quarta montagem recusada")
  w.advance(200) -- (as montagens paradas expiram)
  for i = 1, 400 do w.hear(PREFIX, "H 1 0 0 0", "Chato Demais") end
  feed(w, "Chato Demais", text, AT)
  eq(w.env.ForjaDeOuroRepasse, nil, "colega acima do teto por minuto é ignorado")
  w.advance(61)
  feed(w, "Chato Demais", text, AT)
  eq(w.env.ForjaDeOuroRepasse.dados, text, "no minuto seguinte, volta a valer")
end)

test("em luta: não manda nem lê; ao sair da luta, continua", function()
  local text = grandes(AT)
  local w = world({ file = text })
  w.advance(30)
  local before = #w.sent
  w.combat = true
  w.hear(PREFIX, ("Q 1 %d"):format(AT), "Seuzu Regazza")
  w.advance(10)
  eq(#w.sent, before, "nada enviado em luta")
  eq(#w.timers, 0, "nenhum temporizador em luta")
  w.combat = false
  w.hear(PREFIX, ("Q 1 %d"):format(AT), "Seuzu Regazza")
  w.advance(3)
  truthy(#sentOf(w, "P") >= 1, "fora da luta, manda")
  local sentBefore = #w.sent
  w.combat = true
  w.advance(20)
  eq(#w.sent, sentBefore, "a transmissão para no meio da luta")
  w.combat = false
  w.fire("PLAYER_REGEN_ENABLED")
  w.advance(20)
  truthy(#w.sent > sentBefore, "e continua depois")
end)

test("limite do jogo: a mensagem recusada é tentada de novo, sem perder parte", function()
  local text = grandes(AT)
  local a = world({ file = text, name = "Seuzu Regazza" })
  local b = world({ name = "Tião Grandão" })
  a.throttle = 3
  run({ a, b }, 150)
  eq(b.env.ForjaDeOuroRepasse and b.env.ForjaDeOuroRepasse.dados, text, "chegou inteiro")
end)

test("/forja repasse off: não manda nem aceita; on: avisa de novo", function()
  local w = world({ file = dados(AT) })
  w.env.SlashCmdList.FORJADEOURO("repasse off")
  has(w.printed, "repasse da guilda desligado", "aviso")
  w.advance(60)
  eq(#sentOf(w), 0, "desligado não avisa")
  feed(w, "Seuzu Regazza", dados(AT + 60), AT + 60)
  eq(w.env.ForjaDeOuroRepasse, nil, "desligado não aceita")
  w.env.SlashCmdList.FORJADEOURO("repasse on")
  eq(#sentOf(w, "H"), 1, "ligado de novo, avisa")
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Repasse da guilda ligado", "linha do /forja")
end)

test("guilda ainda sem nome ao entrar: avisa quando o roster chega; as próprias mensagens são ignoradas", function()
  local w = world({ file = dados(AT) })
  local name = w.guildName
  w.guildName = nil
  w.advance(30)
  eq(#sentOf(w), 0, "sem o nome da guilda, espera")
  w.guildName = name
  w.fire("GUILD_ROSTER_UPDATE")
  eq(#sentOf(w, "H"), 1, "com o roster, avisa")
  w.hear(PREFIX, ("Q 1 %d"):format(AT), "Tião Grandão")
  w.advance(5)
  eq(#sentOf(w, "P"), 0, "o próprio pedido (que o jogo devolve) não conta")
end)

test("dados repassados de outra guilda saem ao entrar", function()
  local w = world({ relay = { v = 1, dados = dados(AT, "Outra Guilda"), de = "Alguém" } })
  w.advance(30)
  eq(w.env.ForjaDeOuroRepasse, nil, "apagados")
end)

test("a soma cabe em 31 bits (o \"%d\" do jogo não estoura) e muda com o texto", function()
  local w = world({})
  local R = w.private.Repasse
  local seen = {}
  for i = 1, 300 do
    local text = grandes(AT + i) .. ("é"):rep(i)
    local sum = R.Sum(text)
    truthy(sum > 0 and sum < 2 ^ 31, "soma em 31 bits")
    seen[sum] = true
  end
  local n = 0
  for _ in pairs(seen) do n = n + 1 end
  truthy(n > 290, "somas diferentes para textos diferentes")
end)

test("aviso falso (dados que nunca vêm) não trava ninguém: depois de conferir, pede ao colega de verdade", function()
  local text = dados(AT)
  local a = world({ file = text, name = "Seuzu Regazza" })
  local b = world({ name = "Tião Grandão" })
  b.advance(1)
  b.hear(PREFIX, ("H 1 %d 300 77"):format(b.now() + 100), "Mau Membro")
  run({ a, b }, 150)
  eq(b.env.ForjaDeOuroRepasse and b.env.ForjaDeOuroRepasse.dados, text, "recebeu do colega de verdade")
end)

test("texto com \"|\" (código do jogo) ou números estranhos é recusado, sem contar como erro do addon", function()
  local w = world({})
  w.advance(30)
  local pipe = dados(AT, nil, "E\t1\traide\t1797552000\t180\t\t0\t0\t0\t0\t0\t|TInterface\\Icons\\x:9999|t")
  feed(w, "Seuzu Regazza", pipe, AT)
  eq(w.env.ForjaDeOuroRepasse, nil, "com |")
  for k = 1, 4 do
    local nan = dados(AT + k, nil, "M\tnan\t1e30\tX\tY\t1\t1\t1\t0\t\t") .. "\nE\tinf\traide\t1e99\t1\t\t0\t0\t0\t0\t0\tZ"
    feed(w, "Seuzu Regazza", nan, AT + k)
  end
  eq(w.db().repasseErr, nil, "nenhum erro do addon")
  local d = w.private.Guilda.Data()
  truthy(d, "o texto com números estranhos é lido sem quebrar")
  eq(w.private.Guilda.When(1e30), "?", "data absurda vira ?")
  feed(w, "Seuzu Regazza", dados(AT + 10), AT + 10)
  eq(w.env.ForjaDeOuroRepasse.dados, dados(AT + 10), "o repasse continua ligado")
end)

test("o mesmo colega começando outra transmissão substitui a montagem dele (não ocupa as vagas)", function()
  local w = world({})
  for k = 1, 5 do w.hear(PREFIX, ("P 1 %d 1 1 200 abc"):format(AT + k), "Mau Membro") end
  local text = dados(AT)
  feed(w, "Seuzu Regazza", text, AT)
  eq(w.env.ForjaDeOuroRepasse and w.env.ForjaDeOuroRepasse.dados, text, "o colega de verdade monta")
end)

test("pedidos repetidos não fazem o addon transmitir sem parar", function()
  local text = grandes(AT)
  local w = world({ file = text })
  w.advance(30)
  for _ = 1, 40 do
    w.hear(PREFIX, ("Q 1 %d"):format(AT), "Mau Membro")
    w.advance(5)
  end
  local first = 0
  for _, p in ipairs(sentOf(w, "P")) do if p.text:match("^P 1 %d+ %d+ 1 ") then first = first + 1 end end
  truthy(first >= 1 and first <= 4, "no máximo uma transmissão a cada 2 s por parte (veio " .. first .. ")")
  local before = first
  for _ = 1, 60 do
    w.hear(PREFIX, ("Q 1 %d"):format(AT), "Mau Membro")
    w.advance(60)
  end
  first = 0
  for _, p in ipairs(sentOf(w, "P")) do if p.text:match("^P 1 %d+ %d+ 1 ") then first = first + 1 end end
  truthy(first - before <= 8, "no máximo 8 transmissões por hora (vieram " .. (first - before) .. ")")
end)

test("parte perdida no caminho: pede de novo e completa", function()
  local text = grandes(AT)
  local a = world({ file = text, name = "Seuzu Regazza" })
  local b = world({ name = "Tião Grandão" })
  local lost = false
  run({ a, b }, 300, function(from, to, m)
    if not lost and to == b and m.text:match("^P 1 %d+ %d+ 3 ") then
      lost = true
      return true
    end
  end)
  truthy(lost, "a parte 3 se perdeu")
  eq(b.env.ForjaDeOuroRepasse and b.env.ForjaDeOuroRepasse.dados, text, "completou depois")
end)

test("aviso falso e o aviso de verdade já velho: avisa de novo e recebe", function()
  local text = dados(AT)
  local a = world({ file = text, name = "Seuzu Regazza" })
  local b = world({ name = "Tião Grandão" })
  run({ a, b }, 1)
  -- B só ouve o aviso falso; o de A se perde (é como se A tivesse avisado há muito tempo)
  b.hear(PREFIX, ("H 1 %d 300 77"):format(b.now() + 100), "Mau Membro")
  run({ a, b }, 200, function(from, to, m) return from == a and m.text:sub(1, 1) == "H" and m.at < 1040 end)
  eq(b.env.ForjaDeOuroRepasse and b.env.ForjaDeOuroRepasse.dados, text, "recebeu depois de avisar de novo")
end)

test("luta logo depois do pedido: as partes perdidas não culpam quem mandou, e depois da luta recebe", function()
  local text = grandes(AT)
  local a = world({ file = text, name = "Seuzu Regazza" })
  local b = world({ name = "Tião Grandão" })
  run({ a, b }, 26)
  b.combat = true
  run({ a, b }, 70)
  eq(b.env.ForjaDeOuroRepasse, nil, "nada lido em luta")
  b.combat = false
  b.fire("PLAYER_REGEN_ENABLED")
  run({ a, b }, 150)
  eq(b.env.ForjaDeOuroRepasse and b.env.ForjaDeOuroRepasse.dados, text, "recebeu depois da luta")
end)
