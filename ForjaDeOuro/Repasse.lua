-- Forja de Ouro: repasse dos dados da guilda entre os addons dos colegas, pelo canal da guilda. São mensagens de
-- addon: só addons as veem, nada aparece no chat. Quem tem os dados do site (pela pasta ForjaDeOuro_Guilda ou de
-- um colega) avisa; quem tem dados mais velhos, ou nenhum, pede; quem tem manda em partes, e todo addon online que
-- precisa monta ao mesmo tempo. Assim quem não usa o "Enviar do PC" também vê a guilda na janela (/forja guilda).
--
-- Regras:
--   - nada em luta nem sob as restrições do jogo: não manda, não lê o que chega e os temporizadores esperam;
--   - só o canal da guilda; só dados da sua guilda, mais novos que os seus e nunca do futuro (pela hora do servidor
--     do jogo, não a do PC, com 2 min de folga);
--   - o texto que chega passa pelas mesmas regras do arquivo do site (sem "|", sem caracteres de controle além da
--     quebra de linha e da tabulação, só números de verdade) e só é lido (Guilda.Parse), nunca executado. Fica em
--     ForjaDeOuroRepasse, guardado por personagem, que não vai para o site;
--   - tetos: texto de até 32 KB, 200 partes, 1 montagem por colega e 3 no total (cada uma expira 2 min depois da
--     última parte), 300 mensagens por minuto de cada colega, 8 transmissões por hora;
--   - quem avisa dados e não manda quando pedem fica ignorado por 10 min (aviso sem dados não trava ninguém); um
--     pedido sem resposta é refeito, no máximo 3 vezes; em luta ninguém é culpado (as partes nem são lidas) e o
--     pedido volta depois dela;
--   - envio devagar: até 6 mensagens seguidas, depois 1 por segundo (o jogo limita as mensagens de addon);
--   - /forja repasse off desliga (vale para a conta toda); /forja repasse on liga de novo.
--
-- Protocolo, versão 1 (campos separados por espaço; cada mensagem com até 255 bytes; números sempre abaixo de 2^31,
-- que é o que o "%d" do jogo escreve sem estourar):
--   H 1 hora tamanho soma        tenho os dados do site gerados nessa hora (hora 0: não tenho nenhum)
--   Q 1 hora                     quero os dados dessa hora
--   P 1 hora soma i n pedaço     parte i de n do texto, com "~~", "~n" e "~t" no lugar de "~", quebra de linha e
--                                tabulação
-- "soma" é uma Adler-32 reduzida a 31 bits: confere que o texto chegou inteiro. Não é segurança (quem está na guilda
-- pode mandar o que quiser); por isso o que chega passa pelas regras acima.
local _, ns = ...
if type(ns) ~= "table" or not ns.Secret or not ns.Busy or not ns.Guilda then return end
local Secret, Busy, G = ns.Secret, ns.Busy, ns.Guilda
local VERSION = ns.VERSION or "?"

local PREFIX_TAG = "ForjaGuilda"
local PROTO = "1"
local MAX_TEXT = 32 * 1024
local MAX_PARTS, CHUNK = 200, 200
local MAX_ASSEMBLIES, ASSEMBLY_TTL = 3, 120
local SENDER_BUDGET, MAX_SENDERS = 300, 200
local FUTURE_SLACK = 120 -- (o site grava a hora em que gerou os dados: nunca no futuro; folga para relógios)
local BURST, RATE = 6, 1
local MAX_QUEUE = 260
local ANNOUNCE_GAP, OFFER_GAP = 30, 10
local HAVE_FRESH = 120 -- (um aviso vale por 2 min para decidir o que pedir)
local RECHECK, MAX_TRIES, DEAD_FOR = 45, 3, 600
local MAX_STREAMS, STREAM_WINDOW = 8, 3600 -- (no máximo 8 transmissões por hora)
local MAX_DEFERS = 8 -- (adiamentos do pedido por "as partes já estão chegando" antes de pedir assim mesmo)
local MAX_SEEN = 256

local R = { sent = 0, failed = 0, accepted = 0, refused = 0 }
ns.Repasse = R

local errors, off = 0, false
local registered = false
local queue, tokens, refillAt, pumping = {}, BURST, nil, false
local assemblies, assemblyCount = {}, 0 -- [remetente] = { at, sum, n, parts, count, last }
local budget, budgetAt, senders = {}, -1e9, 0
-- Marcas por hora de dados (todas com a hora do jogo, GetTime, e podadas depois de 10 min)
local seenHave, seenWant, seenStream = {}, {}, {}
local lastWant, lastSent, sendGap, dead, tries, defers = {}, {}, {}, {}, {}, {}
local lastAnnounce, lastOffer, lastExpire = -1e9, -1e9, -1e9
local wantTimer, recheckTimer, offerPending, streamPending = false, false, false, false
local wantRetry, loginPending = false, false -- (ficaram para depois da luta, da trava ou do nome da guilda)
local streamTimes = {} -- (quando começou cada transmissão da última hora)
local recheckAt = nil -- (a maior hora pedida que falta conferir)
local have = {} -- o que sei dos dados que tenho: { text, guild, ok, at, relay, sum, chunks }

-- ── Utilidades ──────────────────────────────────────────────────────────────────────────────────

local function Str(v) if type(v) == "string" and not Secret(v) then return v end end

local function Fail(err)
  errors = errors + 1
  if type(ForjaDeOuroDB) == "table" then
    ForjaDeOuroDB.repasseErr = { msg = (Str(err) or "erro sem mensagem"):sub(1, 300), at = time(), addon = VERSION }
  end
  if errors >= 3 then off = true end
end

local function Safe(fn, ...)
  if off then return end
  local ok, err = pcall(fn, ...)
  if not ok then Fail(err) end
end

local function After(seconds, fn)
  if C_Timer and C_Timer.After then C_Timer.After(seconds, function() Safe(fn) end) end
end

local function Rand(a, b) return a + math.random() * (b - a) end

--- Hora de agora pelo servidor do jogo (o relógio do PC pode estar errado); sem ela, a do PC.
local function Now()
  if GetServerTime then
    local ok, t = pcall(GetServerTime)
    if ok and type(t) == "number" and not Secret(t) and t > 0 then return t end
  end
  return time()
end

--- Desligado por você (/forja repasse off), pelos erros desta sessão ou por não haver o que o jogo precisa.
local function Disabled()
  return off or not registered or (type(ForjaDeOuroDB) == "table" and ForjaDeOuroDB.repasseOff == true)
end

local function Lockdown()
  local f = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
  if not f then return false end
  local ok, locked = pcall(f)
  return not ok or Secret(locked) or locked == true
end

local function MyGuild()
  if not (IsInGuild and IsInGuild()) or not GetGuildInfo then return nil end
  local ok, name = pcall(GetGuildInfo, "player")
  name = ok and Str(name) or nil
  return name ~= "" and name or nil
end

--- Pode conversar agora: ligado, fora de luta e sem trava do chat, na guilda (com o nome já conhecido).
local function Ready()
  return not Disabled() and not Busy() and not Lockdown() and MyGuild() ~= nil
end

--- Adler-32 reduzida a 31 bits (só aritmética, sem a biblioteca de bits; cabe no "%d" do jogo).
local function Sum(text)
  local a, b = 1, 0
  for i = 1, #text do
    a = (a + text:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return (b % 32768) * 65536 + a
end
R.Sum = Sum

--- Texto que pode ser repassado e aceito: sem "|" (códigos de cor, ícone e link do jogo) e sem caracteres de controle
--- além da quebra de linha e da tabulação.
local function CleanText(text) return not text:find("[%z\1-\8\11-\31\127|]") end

local ESC = { ["~"] = "~~", ["\n"] = "~n", ["\t"] = "~t" }
local UNESC = { ["~"] = "~", n = "\n", t = "\t" }
local function Encode(text) return (text:gsub("[~\n\t]", ESC)) end
local function Decode(text)
  local bad = false
  local out = text:gsub("~(.?)", function(c)
    local v = UNESC[c]
    if not v then bad = true return "" end
    return v
  end)
  if bad then return nil end
  return out
end

--- Partes de até CHUNK bytes, sem partir um caractere acentuado.
local function Chunks(encoded)
  local out, i = {}, 1
  while i <= #encoded do
    local j = math.min(i + CHUNK - 1, #encoded)
    while j < #encoded and j > i do
      local nextByte = encoded:byte(j + 1)
      if nextByte < 128 or nextByte >= 192 then break end -- (o próximo começa um caractere: dá para cortar aqui)
      j = j - 1
    end
    out[#out + 1] = encoded:sub(i, j)
    i = j + 1
    if #out > MAX_PARTS then return nil end
  end
  return out
end

--- O que sei dos dados que tenho (da pasta ou repassados): só valem os da minha guilda, com a hora do cabeçalho igual
--- à lida. `relay` diz se dá para repassar (tamanho e regras do texto). Guarda a resposta por texto, boa ou ruim.
local function Have()
  local text = G.Text()
  if not text then return nil end
  local guild = MyGuild()
  if not guild then return nil end
  if have.text ~= text or have.guild ~= guild then
    have = { text = text, guild = guild }
    local at = G.TextAt(text)
    local ok, d = pcall(G.Parse, text)
    if at and ok and d and d.guild == guild and d.at == at then
      have.ok, have.at = true, at
      have.chunks = #text <= MAX_TEXT and CleanText(text) and Chunks(Encode(text)) or nil
      have.relay = have.chunks ~= nil
      if have.relay then have.sum = Sum(text) end
    end
  end
  return have.ok and have or nil
end
R.Have = Have

local function MyAt()
  local h = Have()
  return h and h.at or 0
end

local function Count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

local function Drop(sender)
  if assemblies[sender] then
    assemblies[sender] = nil
    assemblyCount = assemblyCount - 1
  end
end

--- Poda: montagens paradas, marcas com mais de 10 min e tabelas que cresceram demais (no máximo a cada 30 s).
local function Expire(force)
  local now = GetTime()
  if not force and now - lastExpire < 30 then return end
  lastExpire = now
  for sender, a in pairs(assemblies) do
    if now - a.last > ASSEMBLY_TTL then Drop(sender) end
  end
  for k, v in pairs(dead) do
    if now - v > DEAD_FOR then dead[k], tries[k] = nil, nil end -- (passados os 10 min, ganha novas tentativas)
  end
  for _, t in ipairs({ seenHave, seenWant, seenStream, lastWant, lastSent, dead }) do
    for k, v in pairs(t) do if now - v > DEAD_FOR then t[k] = nil end end
    if Count(t) > MAX_SEEN then for k in pairs(t) do t[k] = nil end end
  end
  for k in pairs(sendGap) do if not lastSent[k] then sendGap[k] = nil end end
  if Count(tries) > MAX_SEEN then tries = {} end
  if Count(defers) > MAX_SEEN then defers = {} end
end

-- ── Envio ───────────────────────────────────────────────────────────────────────────────────────

local function Throttled(result)
  local E = Enum and Enum.SendAddonMessageResult
  return E ~= nil and type(result) == "number" and not Secret(result) and (result == E.AddonMessageThrottle or result == E.ChannelThrottle)
end

local function Sent(result)
  if result == nil or result == true then return true end
  if type(result) ~= "number" or Secret(result) then return false end
  local E = Enum and Enum.SendAddonMessageResult
  return result == ((E and E.Success) or 0)
end

local Pump
Pump = function()
  if pumping then return end
  local now = GetTime()
  tokens = math.min(BURST, tokens + (now - (refillAt or now)) * RATE)
  refillAt = now
  local wait = nil
  while #queue > 0 do
    -- Saiu da guilda: o que faltava não serve mais (o nome da guilda sumir por um instante não conta)
    if Disabled() or not (IsInGuild and IsInGuild()) then queue = {} break end
    -- Em luta, espera o fim dela (PLAYER_REGEN_ENABLED chama de novo); nas outras travas, tenta a cada 30 s
    if InCombatLockdown and InCombatLockdown() then break end
    if Busy() or Lockdown() then wait = 30 break end
    if not MyGuild() then wait = 5 break end
    if tokens < 1 then wait = (1 - tokens) / RATE break end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, PREFIX_TAG, queue[1], "GUILD")
    if ok and Throttled(result) then
      tokens, wait = 0, 2
      break
    end
    table.remove(queue, 1)
    tokens = tokens - 1
    if ok and Sent(result) then R.sent = R.sent + 1 else R.failed = R.failed + 1 end
  end
  if #queue > 0 and wait then
    pumping = true
    After(math.max(0.2, wait), function()
      pumping = false
      Pump()
    end)
  end
end

local function Send(msg)
  if #queue >= MAX_QUEUE then return false end
  queue[#queue + 1] = msg
  Pump()
  return true
end

--- Avisa o que tenho (hora, tamanho e soma), ou que não tenho nada. Sem `force`, no máximo um aviso a cada 30 s.
--- Dados grandes demais para repassar também são avisados (com a soma 0): quem tem mais novos responde.
local function Announce(force)
  if not Ready() then return end
  local now = GetTime()
  if not force and now - lastAnnounce < ANNOUNCE_GAP then return end
  lastAnnounce = now
  local h = Have()
  if h then
    Send(("H %s %d %d %d"):format(PROTO, h.at, #h.text, h.sum or 0))
  else
    Send(("H %s 0 0 0"):format(PROTO))
  end
end
R.Announce = Announce

--- Alguém tem dados mais velhos que os meus: aviso os meus, a não ser que outro avise iguais ou mais novos antes.
--- (No máximo uma resposta dessas a cada 10 s.)
local function ScheduleOffer()
  if offerPending or GetTime() - lastOffer < OFFER_GAP then return end
  offerPending = true
  local t0 = GetTime()
  After(Rand(1, 4), function()
    offerPending = false
    if not Ready() then return end
    local h = Have()
    if not h or not h.relay then return end
    for at, seen in pairs(seenHave) do
      if at >= h.at and seen >= t0 then return end
    end
    lastOffer = GetTime()
    Announce(true)
  end)
end

--- Os dados mais novos que um colega avisou há pouco, mais novos que os meus e de quem não deixou de mandar.
local function BestOffer()
  local myAt, now, best = MyAt(), GetTime(), nil
  for at, seen in pairs(seenHave) do
    if at > myAt and now - seen < HAVE_FRESH and not dead[at] and (not best or at > best) then best = at end
  end
  return best
end

local ScheduleWant

--- Confere, um tempo depois do pedido, se os dados chegaram. Se ninguém mandou nem uma parte, quem avisou fica
--- ignorado por 10 min; se chegaram partes mas faltou alguma, pede de novo (até 3 vezes).
local function Recheck(at)
  recheckAt = math.max(recheckAt or 0, at)
  if recheckTimer then return end
  recheckTimer = true
  After(RECHECK, function()
    recheckTimer = false
    local target = recheckAt
    recheckAt = nil
    if not target or MyAt() >= target then return end
    if not Ready() then
      -- Em luta (ou desligado) as partes não são lidas: não dá para culpar quem avisou. Depois da luta, tenta de novo
      wantRetry = not Disabled()
      return
    end
    if not seenStream[target] then dead[target] = GetTime() end
    -- Sem outro aviso recente para pedir, aviso de novo o que tenho: quem tiver mais novo responde
    if not BestOffer() then Announce(true) end
    ScheduleWant(0.1)
  end)
end

--- Peço os dados mais novos avisados, a não ser que outro já tenha pedido (há até 10 s) ou que as partes já estejam
--- chegando; nesses casos, confiro depois.
ScheduleWant = function(delay, solicit)
  if wantTimer then return end
  wantTimer = true
  local t0 = GetTime()
  After(delay or Rand(1, 4), function()
    wantTimer = false
    if not Ready() then
      wantRetry = not Disabled()
      return
    end
    local at = BestOffer()
    if not at then
      -- (voltando da luta sem aviso recente: aviso o que tenho para quem tiver mais novo responder)
      if solicit then Announce(false) end
      return
    end
    local now = GetTime()
    local arriving = (seenWant[at] or -1e9) >= t0 - 10 or (seenStream[at] or -1e9) >= t0 - 10
    if (arriving and (defers[at] or 0) < MAX_DEFERS) or (lastWant[at] and now - lastWant[at] < 30) then
      if arriving then defers[at] = (defers[at] or 0) + 1 end
      Recheck(at)
      return
    end
    tries[at] = (tries[at] or 0) + 1
    if tries[at] > MAX_TRIES then
      dead[at] = now
      return
    end
    lastWant[at] = now
    Send(("Q %s %d"):format(PROTO, at))
    Recheck(at)
  end)
end

--- Transmissões da última hora (as mais velhas saem da conta).
local function StreamsThisHour()
  local now, keep = GetTime(), {}
  for _, t in ipairs(streamTimes) do if now - t < STREAM_WINDOW then keep[#keep + 1] = t end end
  streamTimes = keep
  return #keep
end

--- Pediram os dados que tenho: mando as partes, a não ser que outro já esteja mandando ou que eu tenha mandado há
--- pouco (o intervalo é o tempo da transmissão, 1 s por parte, mais 15 s; no mínimo 30 s).
local function ScheduleStream(at)
  if streamPending or StreamsThisHour() >= MAX_STREAMS then return end
  local h = Have()
  if not h or not h.relay or h.at ~= at then return end
  local now = GetTime()
  if lastSent[at] and now - lastSent[at] < (sendGap[at] or 60) then return end
  streamPending = true
  local t0 = now
  After(Rand(0.5, 2.5), function()
    streamPending = false
    if not Ready() then return end
    local m = Have()
    if not m or not m.relay or m.at ~= at or (seenStream[at] or -1e9) >= t0 or StreamsThisHour() >= MAX_STREAMS then return end
    local parts = m.chunks
    if #queue + #parts > MAX_QUEUE then return end
    lastSent[at], sendGap[at] = GetTime(), math.max(30, #parts + 15)
    streamTimes[#streamTimes + 1] = GetTime()
    for i, chunk in ipairs(parts) do
      queue[#queue + 1] = ("P %s %d %d %d %d %s"):format(PROTO, at, m.sum, i, #parts, chunk)
    end
    Pump()
  end)
end

-- ── Recepção ────────────────────────────────────────────────────────────────────────────────────

--- Cada colega tem um teto de mensagens por minuto (e há um teto de colegas contados).
local function Spend(sender)
  local now = GetTime()
  if now - budgetAt >= 60 then budget, budgetAt, senders = {}, now, 0 end
  local n = budget[sender]
  if not n then
    if senders >= MAX_SENDERS then return false end
    senders = senders + 1
    n = 0
  end
  n = n + 1
  budget[sender] = n
  return n <= SENDER_BUDGET
end

local function Refuse() R.refused = R.refused + 1 end

local function Accept(a, sender)
  local text = Decode(table.concat(a.parts))
  if not text or #text > MAX_TEXT or Sum(text) ~= a.sum or G.TextAt(text) ~= a.at or not CleanText(text) then return Refuse() end
  local guild = MyGuild()
  local ok, d = pcall(G.Parse, text) -- (texto de fora: um erro na leitura não conta como erro do addon)
  if not ok or not d or not guild or d.guild ~= guild or d.at ~= a.at then return Refuse() end
  if a.at > Now() + FUTURE_SLACK then return Refuse() end
  if MyAt() >= a.at then return end
  ForjaDeOuroRepasse = { v = 1, dados = text, de = (sender:gsub("[%c|]", "")):sub(1, 60), em = time() }
  R.accepted = R.accepted + 1
  tries[a.at], dead[a.at], defers[a.at] = nil, nil, nil
  if ns.GuildaJanela and ns.GuildaJanela.Shown and ns.GuildaJanela.Shown() then pcall(ns.GuildaJanela.Refresh) end
  pcall(G.UpdateNotice)
end

local function OnHave(at, size, sum)
  if at > Now() + FUTURE_SLACK then return end -- (hora absurda: nem conta)
  local now = GetTime()
  if at > 0 and size >= 1 and size <= MAX_TEXT and sum > 0 then seenHave[at] = now end
  local myAt = MyAt()
  if at < myAt then
    ScheduleOffer()
  elseif at > myAt and seenHave[at] == now then
    ScheduleWant()
  end
end

local function OnWant(at)
  if at > Now() + FUTURE_SLACK then return end
  local h = Have()
  if at > 0 then seenWant[at] = GetTime() end
  if not h then return end
  if at == h.at then ScheduleStream(at) elseif at < h.at then ScheduleOffer() end
end

local function OnPart(sender, at, sum, i, n, chunk)
  if at > Now() + FUTURE_SLACK or n < 1 or n > MAX_PARTS or i < 1 or i > n or #chunk == 0 or #chunk > CHUNK then return end
  local h = Have()
  if h and h.at >= at then
    -- Quem tem os dados só conta "alguém já está mandando" se a parte é dos mesmos dados (hora e soma)
    if h.at == at and h.sum == sum then seenStream[at] = GetTime() end
    return
  end
  local a = assemblies[sender]
  if a and (a.at ~= at or a.n ~= n or a.sum ~= sum) then
    Drop(sender) -- (o mesmo colega começou outra transmissão: vale a nova)
    a = nil
  end
  if not a then
    Expire(false)
    if assemblyCount >= MAX_ASSEMBLIES then
      -- Cheio: sai a montagem parada há mais tempo, se estiver parada há mais de 20 s; senão, a nova fica de fora
      local stalest, who = nil, nil
      for s, x in pairs(assemblies) do
        if not stalest or x.last < stalest.last then stalest, who = x, s end
      end
      if stalest and GetTime() - stalest.last > 20 then Drop(who) else return end
    end
    a = { at = at, sum = sum, n = n, parts = {}, count = 0, last = GetTime() }
    assemblies[sender] = a
    assemblyCount = assemblyCount + 1
  end
  a.last = GetTime()
  seenStream[at] = a.last
  if a.parts[i] == nil then
    a.parts[i] = chunk
    a.count = a.count + 1
  end
  if a.count == a.n then
    Drop(sender)
    Accept(a, sender)
  end
end

local function OnMessage(text, channel, sender)
  text, channel, sender = Str(text), Str(channel), Str(sender)
  if not text or channel ~= "GUILD" or not sender or sender == "" or #text > 255 then return end
  if Disabled() or Busy() then return end
  local me = G.MyName()
  if me and sender == me then return end -- (o jogo entrega de volta as suas próprias mensagens)
  if not Spend(sender) then return end
  Expire(false)
  local kind, proto, rest = text:match("^(%u) (%d+) (.*)$")
  if proto ~= PROTO then return end
  if kind == "H" then
    local at, size, sum = rest:match("^(%d%d?%d?%d?%d?%d?%d?%d?%d?%d?) (%d+) (%d+)$")
    if at and #size <= 9 and #sum <= 10 then OnHave(tonumber(at), tonumber(size), tonumber(sum)) end
  elseif kind == "Q" then
    local at = rest:match("^(%d%d?%d?%d?%d?%d?%d?%d?%d?%d?)$")
    if at then OnWant(tonumber(at)) end
  elseif kind == "P" then
    local at, sum, i, n, chunk = rest:match("^(%d%d?%d?%d?%d?%d?%d?%d?%d?%d?) (%d+) (%d+) (%d+) (.+)$")
    if at and #sum <= 10 and #i <= 3 and #n <= 3 then OnPart(sender, tonumber(at), tonumber(sum), tonumber(i), tonumber(n), chunk) end
  end
end

-- ── Eventos ─────────────────────────────────────────────────────────────────────────────────────

--- O aviso de entrada: o que tenho (ou que não tenho nada). Quem tem mais novo responde; quem tem mais velho pede.
--- Não há aviso periódico: cada addon avisa ao entrar, e a resposta a ele já leva os dados a todos os online.
local function LoginAnnounce()
  if Disabled() then return end
  if Busy() or Lockdown() or not MyGuild() then
    loginPending = true -- (sai da luta, ou o roster chega com o nome da guilda: tenta de novo)
    return
  end
  loginPending = false
  -- Dados repassados de outra guilda (você trocou de guilda) saem
  local r, guild = ForjaDeOuroRepasse, MyGuild()
  if type(r) == "table" and type(r.dados) == "string" then
    local ok, d = pcall(G.Parse, r.dados)
    if not ok or not d or d.guild ~= guild then ForjaDeOuroRepasse = nil end
  end
  Announce(true)
end

local started = false
local function Start()
  if started then return end
  started = true
  local register = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
  if not register or not C_ChatInfo.SendAddonMessage then return end
  local ok = pcall(register, PREFIX_TAG)
  registered = ok
  if not ok then return end
  After(Rand(15, 25), LoginAnnounce)
end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, a, b, c, d)
  if event == "CHAT_MSG_ADDON" then
    -- (o evento chega para as mensagens de todos os addons: sai logo; valor secreto nem se compara)
    if Secret(a) or a ~= PREFIX_TAG then return end
    Safe(OnMessage, b, c, d)
  elseif event == "PLAYER_ENTERING_WORLD" then
    Safe(Start)
  elseif event == "PLAYER_REGEN_ENABLED" or event == "GUILD_ROSTER_UPDATE" then
    if Busy() then return end
    if loginPending then Safe(LoginAnnounce) end
    if wantRetry then
      wantRetry = false
      Safe(ScheduleWant, nil, true)
    end
    if #queue > 0 and not pumping then Safe(Pump) end
  end
end)
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON", "PLAYER_REGEN_ENABLED", "GUILD_ROSTER_UPDATE" }) do
  pcall(frame.RegisterEvent, frame, event)
end

-- ── /forja ──────────────────────────────────────────────────────────────────────────────────────

--- /forja repasse on|off: liga ou desliga para a conta; sem nada, mostra a situação.
function ns.RepasseCommand(msg)
  local arg = (Str(msg) or ""):lower():match("^%s*repasse%s*(%a*)") or ""
  local P = ns.PREFIX or "Forja de Ouro"
  if type(ForjaDeOuroDB) ~= "table" then
    print(P .. ": o addon ainda não carregou os dados guardados. Tente de novo em instantes.")
    return
  end
  if arg == "off" or arg == "desligar" then
    ForjaDeOuroDB.repasseOff = true
    queue = {}
    print(P .. ": repasse da guilda desligado. Seu addon não conversa mais com o dos colegas (/forja repasse on liga).")
  elseif arg == "on" or arg == "ligar" then
    ForjaDeOuroDB.repasseOff = nil
    print(P .. ": repasse da guilda ligado. Seu addon troca os dados do site com o dos colegas no canal da guilda.")
    Safe(Announce, true)
  else
    for _, l in ipairs(ns.RepasseReport()) do print(P .. ": " .. l) end
  end
end

--- Linhas do /forja sobre o repasse.
function ns.RepasseReport()
  if type(ForjaDeOuroDB) == "table" and ForjaDeOuroDB.repasseOff == true then
    return { "Repasse da guilda desligado (/forja repasse on liga)." }
  end
  if off then return { "Repasse da guilda parado nesta sessão depois de 3 erros (/reload tenta de novo)." } end
  if not registered then return { "Repasse da guilda: o jogo não deixou registrar as mensagens de addon." } end
  local line = ("Repasse da guilda ligado: %d mensagens enviadas"):format(R.sent)
  if R.accepted > 0 then line = line .. (", dados recebidos de colegas %d vez%s"):format(R.accepted, R.accepted == 1 and "" or "es") end
  local lines = { line .. ". /forja repasse off desliga." }
  local h = Have()
  if h and not h.relay then
    lines[#lines + 1] = ("Os dados da guilda têm %d KB, acima do teto do repasse (%d KB): seu addon não os repassa."):format(math.ceil(#h.text / 1024), MAX_TEXT / 1024)
  end
  return lines
end
