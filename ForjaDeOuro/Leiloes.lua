-- Forja de Ouro, leilões: registra os SEUS leilões e as cartas da casa de leilões, para conferir as
-- "vendas por dia" que o site deduz das fotos do leilão contra o que o jogo mostrou a você.
-- Só registra. Não anuncia, não cancela, não compra; no correio não abre, não coleta, não apaga e
-- não marca carta como lida. Não guarda o nome de quem comprou. Não envia nada: fica no
-- ForjaDeOuroDB, que o jogo grava ao sair ou no /reload.
--
-- O que ele ouve do jogo:
--   - a lista dos seus leilões, quando o jogo a entrega (OWNED_AUCTIONS_UPDATED), só com o leilão aberto;
--   - o aviso de leilão criado (AUCTION_HOUSE_AUCTION_CREATED) e de leilão cancelado (AUCTION_CANCELED);
--   - a caixa do correio, quando o jogo a entrega (MAIL_SHOW, MAIL_INBOX_UPDATE), só com ela aberta.
-- O único pedido que ele faz ao jogo é a lista dos seus leilões (o mesmo que o Auctionator faz): uma
-- vez ao abrir o leilão e uma depois de você anunciar, e só com o sistema de mensagens do leilão livre.
--
-- Regras (as mesmas das recargas): nada em luta nem sob restrição do jogo; todo valor do jogo passa
-- pelo teste de segredo antes de comparar; evento ou função que não exista neste cliente deixa a
-- parte quieta. Um erro aqui fica guardado em ah.err e, depois de três na sessão, desliga SÓ esta
-- parte: as recargas continuam.
--
-- Tamanho: o arquivo do addon também é o que o "Enviar do PC" manda ao site (limite de 320 KB e de
-- 20 mil valores). Por isso cada leilão e cada carta é UMA linha de texto, e há um teto por conta.
--
-- ForjaDeOuroDB.ah = {
--   v = 1,
--   off = true,                       -- só quando você desliga com /forja leiloes off
--   who  = { GUID, ... },             -- personagens; o número da posição é o "w" dos registros
--   side = { "Alliance", ... },       -- facção de cada um (o site só cobre a casa da Aliança)
--   a = { [número do leilão] = "w;item;qty0;qty;buy;bid;src;first;seen;left;st;sold;canc;gone;back" },
--     qty0 = quantidade quando o addon soube do leilão · qty = a última vista na lista
--     buy, bid = preço de compra e lance como o jogo informa (em cobre)
--     src = como soube: a (aviso de leilão criado), l (lista), c (aviso de cancelamento)
--     first, seen = quando soube e quando viu pela última vez na lista · left = prazo (s) nessa hora
--     st = estado na lista (0 ativo, 1 vendido) · sold = quando viu como vendido
--     canc = quando o jogo avisou do cancelamento · gone = quando saiu de uma lista completa
--     back = vezes em que voltou à lista depois de ter saído (sinal de lista incompleta)
--   m = { "w;kind;item;name;qty;money;bid;dep;cut;exp;first;seen", ... },
--     kind = v (vendido), p (venda pendente), e (expirado), c (cancelado)
--     money = ouro na carta · bid, dep, cut = venda, depósito e corte da fatura · exp = quando a carta expira
--   list = { [w] = hora da última lista completa }, listN = { [w] = leilões nela },
--   mail = { [w] = hora da última leitura do correio }, mailN = { [w] = cartas do leilão nela },
--   raw = { ... },                    -- o que este cliente respondeu (para conferência); raw.item diz
--                                     -- se o item do anexo bateu com o link dele (igual, diferente, sem link)
--   err = { msg, at, addon },         -- último erro desta parte
-- }
-- Horas em time() (UNIX, segundos). Campo vazio = o jogo não informou.
local _, ns = ...
if type(ns) ~= "table" or not ns.Secret or not ns.Busy then return end -- (sem a base, esta parte fica quieta)
local Secret, Busy = ns.Secret, ns.Busy
local PREFIX, VERSION = ns.PREFIX or "Forja de Ouro", ns.VERSION or "?"

local DAY = 86400
local A_DAYS, M_DAYS = 30, 45 -- leilão fechado e carta mais velhos que isto saem
-- Teto por conta (ver "Tamanho" acima). Com os dois cheios, 40 personagens e todo campo no maior
-- tamanho, o arquivo fica perto de 190 KB (tests/pior-caso.lua mede; o teste do site confere).
local MAX_A, MAX_M = 500, 400
local MAX_WHO = 40
local MAIL_TOLERANCE = 120 -- a mesma carta, lida de novo, expira na mesma hora (com esta folga, em s)
local QUERY_GAP = 10 -- intervalo mínimo entre dois pedidos da lista (s)
-- Além disto a resposta do jogo não é lista: ignora. (MAX_INBOX fica bem abaixo de 0,9 × MAX_M de
-- propósito: as cartas da última leitura são sempre as mais novas e nunca saem numa poda, então a
-- leitura seguinte pode guardá-las na memória sem risco de apontar para um registro que já saiu.)
local MAX_OWNED, MAX_INBOX = 5000, 200

local A_FIELDS = { "w", "item", "qty0", "qty", "buy", "bid", "src", "first", "seen", "left", "st", "sold", "canc", "gone", "back" }
local M_FIELDS = { "w", "kind", "item", "name", "qty", "money", "bid", "dep", "cut", "exp", "first", "seen" }
local TEXT = { src = true, kind = true, name = true }

-- ── valores do jogo ──────────────────────────────────────────────────────────────────────────────
local function Finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
--- Número do jogo: nil se veio secreto, ausente ou de outro tipo.
local function N(v)
  if Secret(v) or not Finite(v) then return nil end
  return v
end
local function Int(v)
  local n = N(v)
  return n and math.floor(n + 0.5) or nil
end
local function Str(v)
  if Secret(v) or type(v) ~= "string" or v == "" then return nil end
  return v
end
local function PlainTable(v)
  return type(v) == "table" and not Secret(v) and not (issecrettable and issecrettable(v))
end

--- Texto que cabe numa linha do registro: sem separador nem controle, e sem cortar um caractere no meio.
local function Clip(s, max)
  s = s:gsub("[;%c]", " ")
  if #s <= max then return s end
  s = s:sub(1, max)
  while #s > 0 do
    local b = s:byte(#s)
    if b < 0x80 then break end -- (ASCII: inteiro)
    s = s:sub(1, #s - 1)
    if b >= 0xC0 then break end -- (era o primeiro byte de um caractere cortado)
  end
  return s
end

-- ── registros de uma linha ───────────────────────────────────────────────────────────────────────
local function Num(n)
  if not Finite(n) then return "" end
  return ("%.0f"):format(n)
end

local function Pack(fields, r)
  local out = {}
  for i, k in ipairs(fields) do
    local v = r[k]
    if TEXT[k] then out[i] = type(v) == "string" and v or "" else out[i] = Num(v) end
  end
  return table.concat(out, ";")
end

local function Unpack(fields, s)
  if type(s) ~= "string" then return nil end
  local r, from, i = {}, 1, 1
  while fields[i] do
    local at = s:find(";", from, true)
    local part = s:sub(from, at and at - 1 or #s)
    if part ~= "" then
      if TEXT[fields[i]] then r[fields[i]] = part else r[fields[i]] = tonumber(part) end
    end
    if not at then break end
    from, i = at + 1, i + 1
  end
  return r
end

--- O que não muda numa carta: na venda, os dados da fatura; na devolução, o item (a quantidade
--- pode cair se você tirar parte dos anexos, então fica de fora).
local function Sig(r)
  if r.kind == "v" or r.kind == "p" then
    return r.kind .. "|" .. (r.name or "") .. "|" .. Num(r.bid) .. "|" .. Num(r.dep) .. "|" .. Num(r.cut) .. "|" .. Num(r.qty)
  end
  return r.kind .. "|" .. Num(r.item)
end

-- ── estado ───────────────────────────────────────────────────────────────────────────────────────
local MAX_ERRORS = 3
local errors, off, warned = 0, false, false
local frame = CreateFrame("Frame")

local function Store()
  local db = ForjaDeOuroDB
  if type(db) ~= "table" then return nil end
  return type(db.ah) == "table" and db.ah or nil
end

local function Disabled()
  local ah = Store()
  return ah ~= nil and ah.off == true
end

local function Safe(fn, ...)
  if off then return end
  local ok, err = pcall(fn, ...)
  if ok then return end
  errors = errors + 1
  local msg = (not Secret(err) and type(err) == "string") and err or "erro sem mensagem"
  local ah = Store()
  if ah then ah.err = { msg = msg:sub(1, 300), at = time(), addon = VERSION } end
  if errors >= MAX_ERRORS then
    off = true
    frame:UnregisterAllEvents()
  end
  if not warned then
    warned = true
    print(PREFIX .. ": não consegui registrar os leilões agora (o jogo e as recargas seguem normais). Detalhes no /forja.")
  end
end

local function LastOf(r)
  return math.max(r.first or 0, r.seen or 0, r.sold or 0, r.canc or 0, r.gone or 0)
end

--- Tira o que venceu e, acima do teto, o mais antigo (leilão fechado antes de leilão aberto).
local function Prune(st, now)
  local list, n = {}, 0
  for id, r in pairs(st.A) do
    if LastOf(r) < now - A_DAYS * DAY then
      st.A[id], st.ah.a[id], st.open[id] = nil, nil, nil
    else
      n = n + 1
      list[n] = id
    end
  end
  if n > MAX_A then
    table.sort(list, function(x, y)
      local a, b = st.A[x], st.A[y]
      local ca, cb = (a.gone or a.canc) and 0 or 1, (b.gone or b.canc) and 0 or 1
      if ca ~= cb then return ca < cb end
      local la, lb = LastOf(a), LastOf(b)
      if la ~= lb then return la < lb end
      return x < y
    end)
    for i = 1, n - math.floor(MAX_A * 0.9) do
      local id = list[i]
      st.A[id], st.ah.a[id], st.open[id] = nil, nil, nil
    end
    n = math.floor(MAX_A * 0.9)
  end
  st.countA = n

  local keep = {}
  for _, r in ipairs(st.M) do
    if (r.seen or 0) >= now - M_DAYS * DAY then keep[#keep + 1] = r end
  end
  if #keep > MAX_M then
    table.sort(keep, function(x, y)
      if (x.seen or 0) ~= (y.seen or 0) then return (x.seen or 0) < (y.seen or 0) end
      return x.i < y.i
    end)
    local cut, rest = #keep - math.floor(MAX_M * 0.9), {}
    for i = cut + 1, #keep do rest[#rest + 1] = keep[i] end
    keep = rest
    table.sort(keep, function(x, y) return x.i < y.i end)
  end
  if #keep ~= #st.M then
    for i = #st.ah.m, 1, -1 do st.ah.m[i] = nil end
    for i, r in ipairs(keep) do
      r.i = i
      st.ah.m[i] = Pack(M_FIELDS, r)
    end
    st.M = keep
  end
end

local S -- estado da sessão, montado no primeiro uso (leilão ou correio aberto)
local skip -- por que este personagem fica sem registro: "novo" (arquivo de versão mais nova) ou "cheio"

--- Monta o estado: confere o formato guardado, acha este personagem e lê os registros.
--- nil enquanto o jogo não disser quem é o personagem.
local function State()
  if S then return S end
  local db = ForjaDeOuroDB
  if type(db) ~= "table" then return nil end
  local guid = UnitGUID("player")
  if Secret(guid) or type(guid) ~= "string" or guid == "" then return nil end
  if type(db.ah) ~= "table" then db.ah = {} end
  local ah = db.ah
  -- Formato de uma versão mais nova do addon: não mexe (esta versão não sabe ler nem deve regravar)
  if type(ah.v) == "number" and ah.v > 1 then
    skip = "novo"
    return nil
  end
  ah.v = 1
  for _, k in ipairs({ "who", "side", "a", "m", "list", "listN", "mail", "mailN", "raw" }) do
    if type(ah[k]) ~= "table" then ah[k] = {} end
  end

  local me
  for i, g in ipairs(ah.who) do
    if g == guid then me = i end
  end
  if not me then
    if #ah.who >= MAX_WHO then
      skip = "cheio"
      return nil
    end
    me = #ah.who + 1
    ah.who[me] = guid
  end
  local side = UnitFactionGroup and UnitFactionGroup("player")
  if Str(side) then ah.side[me] = Clip(side, 20) end
  for i = 1, #ah.who do -- (lista sem buraco: senão o jogo grava posições soltas)
    if ah.side[i] == nil then ah.side[i] = "" end
  end

  local st = { ah = ah, me = me, A = {}, M = {}, open = {}, last = {}, countA = 0 }
  for id, s in pairs(ah.a) do
    local r = type(id) == "number" and Unpack(A_FIELDS, s) or nil
    if r and r.w then
      st.A[id] = r
      if r.w == me and not r.gone then st.open[id] = true end
    else
      ah.a[id] = nil -- (linha que não é nossa: sai)
    end
  end
  local letters = {}
  for _, s in ipairs(ah.m) do
    local r = Unpack(M_FIELDS, s)
    if r and r.w and r.kind then
      r.i = #letters + 1
      r.sig = Sig(r)
      letters[r.i] = r
    end
  end
  st.M = letters
  if #letters ~= #ah.m then
    for i = #ah.m, 1, -1 do ah.m[i] = nil end
    for i, r in ipairs(letters) do ah.m[i] = Pack(M_FIELDS, r) end
  end
  for k in pairs(ah.m) do -- (posição solta, fora da sequência)
    if type(k) ~= "number" or k < 1 or k > #letters or k % 1 ~= 0 then ah.m[k] = nil end
  end

  Prune(st, time())
  S, skip = st, nil
  return st
end

local function SaveA(st, id) st.ah.a[id] = Pack(A_FIELDS, st.A[id]) end
local function SaveM(st, r) st.ah.m[r.i] = Pack(M_FIELDS, r) end

--- Registro do leilão, criado se for novo.
local function Auction(st, id, src, now)
  local r = st.A[id]
  if r and r.w ~= st.me then
    -- O mesmo número com outro personagem: o leilão dele já acabou e o jogo reaproveitou o número.
    -- Registro novo no lugar, sem herdar nada do antigo.
    r = { w = st.me, src = src, first = now }
    st.A[id] = r
  elseif not r then
    if st.countA >= MAX_A then Prune(st, now) end
    r = { w = st.me, src = src, first = now }
    st.A[id] = r
    st.countA = st.countA + 1
  end
  st.open[id] = true
  return r
end

--- Anota uma vez por sessão o que este cliente respondeu (vai para a conferência).
local function Note(st, key, value)
  if st.ah.raw[key] ~= value then st.ah.raw[key] = value end
end

-- ── leilões ──────────────────────────────────────────────────────────────────────────────────────
local ahOpen, wantList, askGen, lastQuery = false, false, 0, -math.huge
local keysNoted = false

local function ReadOwned()
  if Disabled() or Busy() or not ahOpen then return end
  local AH = C_AuctionHouse
  if not (AH and AH.GetNumOwnedAuctions and AH.GetOwnedAuctionInfo) then return end
  local st = State()
  if not st then return end
  local okN, count = pcall(AH.GetNumOwnedAuctions)
  local n = okN and Int(count) or nil
  if not n or n < 0 or n > MAX_OWNED then return end

  local now, seen, complete = time(), {}, true
  for i = 1, n do
    local ok, info = pcall(AH.GetOwnedAuctionInfo, i)
    local id = ok and PlainTable(info) and Int(info.auctionID) or nil
    if id and id > 0 then
      seen[id] = true
      local r = Auction(st, id, "l", now)
      local key = info.itemKey
      local item = PlainTable(key) and Int(key.itemID) or nil
      if item then r.item = item end
      local qty = Int(info.quantity)
      if qty then
        r.qty0 = r.qty0 or qty
        r.qty = qty
      end
      r.buy = Int(info.buyoutAmount) or r.buy
      r.bid = Int(info.bidAmount) or r.bid
      r.left = Int(info.timeLeftSeconds) or r.left
      local status = Int(info.status)
      if status then
        r.st = status
        if status == 1 and not r.sold then r.sold = now end
      end
      r.seen = now
      if r.gone then -- (voltou: a lista em que "saiu" não estava completa)
        r.gone = nil
        r.back = (r.back or 0) + 1
      end
      SaveA(st, id)
      if not keysNoted then
        keysNoted = true
        local keys = {}
        for k in pairs(info) do
          if type(k) == "string" then keys[#keys + 1] = k end
        end
        table.sort(keys)
        Note(st, "keys", Clip(table.concat(keys, ","), 300))
      end
    else
      complete = false -- (uma posição sem resposta: não dá para dizer quem saiu)
    end
  end

  -- "Saiu da lista" só vale com a lista completa
  local how = "contagem"
  if AH.HasFullOwnedAuctionResults then
    local ok, full = pcall(AH.HasFullOwnedAuctionResults)
    if ok and not Secret(full) and full == true then
      how = "api"
    else
      how = "incompleta"
      complete = false
    end
  end
  Note(st, "full", how)
  if not complete then return end
  for id in pairs(st.open) do
    if not seen[id] then
      local r = st.A[id]
      if r then
        r.gone = r.gone or now
        SaveA(st, id)
      end
      st.open[id] = nil
    end
  end
  st.ah.list[st.me], st.ah.listN[st.me] = now, n
  for i = 1, #st.ah.who do -- (listas sem buraco)
    if st.ah.list[i] == nil then st.ah.list[i] = 0 end
    if st.ah.listN[i] == nil then st.ah.listN[i] = 0 end
  end
end

--- Pede a lista ao jogo, se você pediu (abriu o leilão ou anunciou) e o sistema de mensagens está livre.
local function TryQuery()
  if not wantList or not ahOpen or Disabled() or Busy() then return end
  local AH = C_AuctionHouse
  if not (AH and AH.QueryOwnedAuctions and AH.IsThrottledMessageSystemReady) then
    wantList = false -- (sem saber se o sistema está livre, não pede: lê quando outro pedir)
    return
  end
  local ok, ready = pcall(AH.IsThrottledMessageSystemReady)
  if not ok or Secret(ready) or ready ~= true then return end -- (o aviso de "livre" chama de novo)
  local wait = QUERY_GAP - (GetTime() - lastQuery)
  if wait > 0 then
    askGen = askGen + 1
    local mine = askGen
    C_Timer.After(wait + 0.1, function()
      if mine == askGen then Safe(TryQuery) end
    end)
    return
  end
  wantList = false
  lastQuery = GetTime()
  AH.QueryOwnedAuctions({})
end

--- Quer a lista daqui a `delay` segundos (pedidos seguidos viram um só, contado do último).
local function Ask(delay)
  wantList = true
  askGen = askGen + 1
  local mine = askGen
  C_Timer.After(delay, function()
    if mine == askGen then Safe(TryQuery) end
  end)
end

local function Created(arg)
  if Busy() then return end
  local st = State()
  if not st then return end
  Note(st, "created", Secret(arg) and "secreto" or type(arg))
  local id = Int(arg)
  if not id or id <= 0 then return end
  Auction(st, id, "a", time())
  SaveA(st, id)
end

local function Canceled(arg)
  if Busy() then return end
  local st = State()
  if not st then return end
  Note(st, "canceled", Secret(arg) and "secreto" or type(arg))
  local id = Int(arg)
  if not id or id <= 0 then return end
  local now = time()
  local r = Auction(st, id, "c", now)
  r.canc = r.canc or now
  SaveA(st, id)
end

-- ── correio ──────────────────────────────────────────────────────────────────────────────────────
local mailOpen = false

local function Escape(s) return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) end
--- Padrão para reconhecer um assunto a partir da frase do próprio jogo ("Auction expired: %s").
local function SubjectPattern(global, fallback)
  local fmt = (type(global) == "string" and not Secret(global)) and global or fallback
  local a, b = fmt:find("%s", 1, true)
  if not a then return nil end
  return "^" .. Escape(fmt:sub(1, a - 1)) .. ".+" .. Escape(fmt:sub(b + 1)) .. "$"
end
local EXPIRED = SubjectPattern(AUCTION_EXPIRED_MAIL_SUBJECT, "Auction expired: %s")
local REMOVED = SubjectPattern(AUCTION_REMOVED_MAIL_SUBJECT, "Auction cancelled: %s")
local PENDING = SubjectPattern(AUCTION_INVOICE_MAIL_SUBJECT, "Sale Pending: %s")
local SUBJECTS = "sold=" .. (type(AUCTION_SOLD_MAIL_SUBJECT) == "string" and 1 or 0)
  .. " expired=" .. (type(AUCTION_EXPIRED_MAIL_SUBJECT) == "string" and 1 or 0)
  .. " removed=" .. (type(AUCTION_REMOVED_MAIL_SUBJECT) == "string" and 1 or 0)
  .. " invoice=" .. (type(AUCTION_INVOICE_MAIL_SUBJECT) == "string" and 1 or 0)

local invoiceTypes -- tipos de fatura já vistos neste cliente (conferência)
local function NoteInvoice(st, kind)
  if not invoiceTypes then
    invoiceTypes = {}
    local saved = st.ah.raw.types
    if type(saved) == "string" then
      for t in saved:gmatch("[^,]+") do invoiceTypes[t] = true end
    end
  end
  kind = Clip(kind, 30)
  if invoiceTypes[kind] then return end
  local list = {}
  for t in pairs(invoiceTypes) do list[#list + 1] = t end
  if #list >= 8 then return end
  invoiceTypes[kind] = true
  list[#list + 1] = kind
  table.sort(list)
  st.ah.raw.types = table.concat(list, ",")
end

--- O item do anexo pelo link dele, se o cliente tiver a função e o link já estiver disponível.
local function LinkedItem(i, j)
  if not GetInboxItemLink then return nil end
  local ok, link = pcall(GetInboxItemLink, i, j)
  link = ok and Str(link) or nil
  return link and tonumber(link:match("|Hitem:(%d+)")) or nil
end

--- Anota se o item lido do anexo bateu com o link dele (o pior resultado da conta prevalece).
local ITEM_RANK = { ["sem link"] = 1, igual = 2, diferente = 3 }
local function NoteItem(st, value)
  if (ITEM_RANK[st.ah.raw.item] or 0) < ITEM_RANK[value] then st.ah.raw.item = value end
end

--- A carta `i` da caixa, se for da casa de leilões e ainda tiver o que mostrar. nil = ignorar.
local function Letter(st, i, now)
  local ok, _, _, _, subject, money, _, daysLeft = pcall(GetInboxHeaderInfo, i)
  if not ok then return nil end
  local days = N(daysLeft)
  if not days then return nil end -- (sem o prazo não há como reconhecer a carta numa segunda leitura)
  local l = { exp = now + math.floor(days * DAY + 0.5), dkey = ("%.17g"):format(days) }

  local okI, invoiceType, itemName, _, bid, _, deposit, consignment, _, _, _, count
  if GetInboxInvoiceInfo then
    okI, invoiceType, itemName, _, bid, _, deposit, consignment, _, _, _, count = pcall(GetInboxInvoiceInfo, i)
  end
  local kind = okI and Str(invoiceType) or nil
  subject = Str(subject)
  if kind then
    NoteInvoice(st, kind)
    local name = Str(itemName)
    if not name then return nil end
    if kind == "seller" then
      local gold = Int(money)
      if not gold or gold <= 0 then return nil end -- (ouro já coletado: carta esvaziada)
      l.kind, l.money = "v", gold
    elseif kind == "seller_temp_invoice" or (kind ~= "buyer" and subject and PENDING and subject:find(PENDING)) then
      l.kind = "p"
    else
      return nil -- (compra e o que mais houver: fora desta entrega)
    end
    l.name, l.bid, l.dep, l.cut, l.qty = Clip(name, 80), Int(bid), Int(deposit), Int(consignment), Int(count)
  else
    if not subject then return nil end
    if EXPIRED and subject:find(EXPIRED) then
      l.kind = "e"
    elseif REMOVED and subject:find(REMOVED) then
      l.kind = "c"
    else
      return nil
    end
    -- O item devolvido: todos os anexos do mesmo item
    local slots = Int(ATTACHMENTS_MAX_RECEIVE) or 16
    if slots < 1 or slots > 64 then slots = 16 end
    local total = 0
    for j = 1, slots do
      local okA, name, itemID, _, itemCount = pcall(GetInboxItem, i, j)
      local id = okA and Int(itemID) or nil
      if id then
        -- A ordem das respostas do GetInboxItem já mudou entre clientes: o link do anexo confirma o
        -- item. Se discordar, a quantidade também não é de confiança: a carta fica de fora.
        local linked = LinkedItem(i, j)
        if linked and linked ~= id then
          NoteItem(st, "diferente")
          return nil
        end
        NoteItem(st, linked and "igual" or "sem link")
        if l.item and l.item ~= id then return nil end -- (itens diferentes: não é devolução do leilão)
        l.item = id
        l.name = l.name or (Str(name) and Clip(name, 80)) or nil
        total = total + (Int(itemCount) or 1)
      end
    end
    if not l.item or total <= 0 then return nil end -- (item já retirado: carta esvaziada)
    l.qty = total
  end
  l.sig = Sig(l)
  return l
end

--- A mesma carta vira um registro só. Não existe número de carta: a identidade é o que não muda
--- nela (Sig) mais a hora em que expira. Duas cartas iguais na mesma leitura são dois registros.
local function ReadMail()
  if Disabled() or Busy() or not mailOpen then return end
  if not (GetInboxNumItems and GetInboxHeaderInfo and GetInboxItem) then return end
  local st = State()
  if not st then return end
  local okN, count = pcall(GetInboxNumItems)
  local n = okN and Int(count) or nil
  if not n or n < 0 or n > MAX_INBOX then return end
  Note(st, "subj", SUBJECTS)

  local now, letters = time(), {}
  for i = 1, n do
    local l = Letter(st, i, now)
    if l then letters[#letters + 1] = l end
  end

  -- Registros deste personagem com a mesma assinatura das cartas desta leitura
  local want, bySig = {}, {}
  for _, l in ipairs(letters) do want[l.sig] = true end
  for _, r in ipairs(st.M) do
    if r.w == st.me and want[r.sig] then
      local list = bySig[r.sig]
      if not list then
        list = {}
        bySig[r.sig] = list
      end
      list[#list + 1] = r
    end
  end

  local used = {}
  local function take(l, r, byExpiry)
    used[r] = true
    l.rec = r
    r.seen = now
    if byExpiry and l.exp < (r.exp or math.huge) then r.exp = l.exp end
    SaveM(st, r)
  end
  local function fits(l, r) return not used[r] and (r.qty or 0) >= (l.qty or 0) end

  -- 1ª: o cliente pode não descontar o prazo entre uma atualização e outra da caixa. A carta da
  -- leitura anterior com o mesmo prazo, bit a bit, é a mesma carta (a hora calculada andou sozinha).
  for _, l in ipairs(letters) do
    local prev = st.last[l.sig .. "|" .. l.dkey]
    if prev then
      local best
      for _, r in ipairs(prev) do
        if fits(l, r) and (not best or ((r.qty or 0) == (l.qty or 0) and (best.qty or 0) ~= (l.qty or 0))) then best = r end
      end
      if best then take(l, best, false) end
    end
  end
  -- 2ª: mesma hora de expirar (com folga) e mesma quantidade; a mais próxima
  local function closest(l, exact)
    local best, bestGap, bestQty
    for _, r in ipairs(bySig[l.sig] or {}) do
      local gap = math.abs((r.exp or 0) - l.exp)
      if fits(l, r) and gap <= MAIL_TOLERANCE and (((r.qty or 0) == (l.qty or 0)) == exact) then
        local q = r.qty or 0
        if not best or (not exact and q < bestQty) or ((exact or q == bestQty) and gap < bestGap) then
          best, bestGap, bestQty = r, gap, q
        end
      end
    end
    return best
  end
  for _, l in ipairs(letters) do
    if not l.rec then
      local r = closest(l, true)
      if r then take(l, r, true) end
    end
  end
  -- 3ª: devolução de que você já tirou parte (a quantidade só cai): o registro com a menor que baste
  local partial = {}
  for _, l in ipairs(letters) do
    if not l.rec then partial[#partial + 1] = l end
  end
  table.sort(partial, function(x, y) return (x.qty or 0) > (y.qty or 0) end)
  for _, l in ipairs(partial) do
    local r = closest(l, false)
    if r then take(l, r, true) end
  end
  -- O resto é carta nova
  for _, l in ipairs(letters) do
    if not l.rec then
      if #st.M >= MAX_M then Prune(st, now) end
      local r = {
        w = st.me, kind = l.kind, item = l.item, name = l.name, qty = l.qty, money = l.money,
        bid = l.bid, dep = l.dep, cut = l.cut, exp = l.exp, first = now, seen = now, sig = l.sig,
      }
      r.i = #st.M + 1
      st.M[r.i] = r
      used[r] = true
      l.rec = r
      SaveM(st, r)
    end
  end

  -- O que a próxima leitura compara na 1ª passada
  local last = {}
  for _, l in ipairs(letters) do
    local key = l.sig .. "|" .. l.dkey
    local list = last[key]
    if not list then
      list = {}
      last[key] = list
    end
    list[#list + 1] = l.rec
  end
  st.last = last
  st.ah.mail[st.me], st.ah.mailN[st.me] = now, #letters
  for i = 1, #st.ah.who do -- (listas sem buraco)
    if st.ah.mail[i] == nil then st.ah.mail[i] = 0 end
    if st.ah.mailN[i] == nil then st.ah.mailN[i] = 0 end
  end
end

-- ── eventos ──────────────────────────────────────────────────────────────────────────────────────
-- Leitura na hora do aviso do jogo (para pegar as cartas antes de um "abrir tudo"); avisos em
-- rajada viram uma leitura a cada meio segundo, com uma no fim.
local lastRun, queued = {}, {}
local function Throttled(key, gap, fn)
  local now = GetTime()
  local since = now - (lastRun[key] or -math.huge)
  if since >= gap then
    lastRun[key] = now
    Safe(fn)
    return
  end
  if queued[key] then return end
  queued[key] = true
  C_Timer.After(gap - since + 0.01, function()
    queued[key] = false
    lastRun[key] = GetTime()
    Safe(fn)
  end)
end

local function OnEvent(_, event, ...)
  -- Aberto ou fechado vale mesmo com o registro desligado (não pergunta nada ao jogo)
  if event == "AUCTION_HOUSE_SHOW" then
    ahOpen = true
  elseif event == "AUCTION_HOUSE_CLOSED" then
    ahOpen, wantList = false, false
  elseif event == "MAIL_SHOW" then
    mailOpen = true
  elseif event == "MAIL_CLOSED" then
    mailOpen = false
  end
  if Disabled() then return end

  if event == "OWNED_AUCTIONS_UPDATED" then
    if ahOpen then Throttled("lista", 0.5, ReadOwned) end
  elseif event == "AUCTION_HOUSE_SHOW" then
    Ask(1.5)
  elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
    Created((...))
    if ahOpen then Ask(5) end
  elseif event == "AUCTION_CANCELED" then
    Canceled((...))
  elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
    if wantList and ahOpen then Ask(0.5) end
  elseif event == "MAIL_SHOW" or event == "MAIL_INBOX_UPDATE" then
    if mailOpen then Throttled("correio", 0.5, ReadMail) end
  end
end

frame:SetScript("OnEvent", function(self, event, ...) Safe(OnEvent, self, event, ...) end)
for _, event in ipairs({
  "OWNED_AUCTIONS_UPDATED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_AUCTION_CREATED",
  "AUCTION_CANCELED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED",
}) do
  pcall(frame.RegisterEvent, frame, event) -- (evento que não exista neste cliente não quebra nada)
end

-- ── /forja ───────────────────────────────────────────────────────────────────────────────────────
local function Ago(now, at)
  if not at or at <= 0 then return nil end
  local dur = ns.Dur
  return dur and ("há " .. dur(math.max(60, now - at))) or "agora há pouco"
end

--- Linhas do /forja sobre esta parte. Em luta (`busy`) só mostra o que já está na memória.
function ns.AhReport(busy)
  local lines = {}
  if Disabled() then
    lines[1] = "Leilões e cartas: registro desligado (/forja leiloes on para ligar; /forja leiloes apagar limpa o que ficou)."
    return lines
  end
  local st = S or (not busy and State()) or nil
  if st then
    local now, active, letters = time(), 0, 0
    for id in pairs(st.open) do
      local r = st.A[id]
      if r and r.seen and not r.sold and not r.canc then active = active + 1 end
    end
    for _, r in ipairs(st.M) do
      if r.w == st.me then letters = letters + 1 end
    end
    local list, mail = Ago(now, st.ah.list[st.me]), Ago(now, st.ah.mail[st.me])
    lines[#lines + 1] = ("Leilões: %d %s (%s)."):format(active, active == 1 and "ativo" or "ativos", list and ("lista lida " .. list) or "abra o leilão para eu ler a lista")
    lines[#lines + 1] = ("Cartas do leilão: %d %s (%s)."):format(letters, letters == 1 and "registrada" or "registradas", mail and ("correio lido " .. mail) or "abra o correio para eu ler")
  end
  if not st and skip == "novo" then
    lines[#lines + 1] = "Leilões e cartas: o arquivo foi gravado por uma versão mais nova do addon. Atualize o addon para voltar a registrar."
  elseif not st and skip == "cheio" then
    lines[#lines + 1] = ("Leilões e cartas: este personagem ficou de fora (o registro guarda até %d personagens por conta; /forja leiloes apagar recomeça do zero)."):format(MAX_WHO)
  end
  if off then lines[#lines + 1] = "Registro de leilões desligado nesta sessão depois de " .. errors .. " erros. Dê /reload para tentar de novo." end
  local ah = Store()
  if ah and type(ah.err) == "table" and type(ah.err.msg) == "string" then
    lines[#lines + 1] = "Último erro dos leilões: " .. ah.err.msg
  end
  return lines
end

--- /forja leiloes [on|off|apagar]: mostra, liga ou desliga o registro, ou apaga o que foi registrado
--- (vale para a conta toda).
function ns.AhCommand(msg)
  local db = ForjaDeOuroDB
  if type(db) ~= "table" then return end
  local arg = msg:lower():match("^%s*%S+%s+(%S+)")
  if arg == "off" or arg == "on" then
    if type(db.ah) ~= "table" then db.ah = { v = 1 } end
    if arg == "off" then
      db.ah.off = true
      wantList = false
    else
      db.ah.off = nil
    end
  elseif arg == "apagar" then
    -- Só a escolha de ligado ou desligado continua; o resto volta a ser montado na próxima leitura
    db.ah = { v = 1, off = Disabled() or nil }
    S, skip, keysNoted, invoiceTypes = nil, nil, false, nil
    print(PREFIX .. ": apaguei do arquivo do addon os leilões e as cartas registrados.")
  end
  if Disabled() then
    print(PREFIX .. ": registro de leilões e cartas DESLIGADO. O que já foi registrado fica guardado (/forja leiloes apagar limpa). /forja leiloes on para ligar.")
  else
    print(PREFIX .. ": registro de leilões e cartas LIGADO. /forja leiloes off desliga; /forja leiloes apagar limpa o que foi registrado.")
  end
end
