-- Testes da parte de leilões e cartas (Leiloes.lua, addon 1.2.0). Carregado pelo run.lua, que passa
-- o simulador e os utilitários. Todos têm de falhar contra a 1.1.1 (FORJA_ADDON_DIR aponta a cópia).
local T = ...
local W, ADDON_DIR, test, eq, near, truthy, has = T.W, T.ADDON_DIR, T.test, T.eq, T.near, T.truthy, T.has

local DAY, H = 86400, 3600
local SALT_ITEM, SALT_SPELL = 15846, 19566
local ME, OTHER = "Player-6925-004CCFF5", "Player-6925-05D78E9A"
local RUGGED, THORIUM, WICKED = 8170, 12359, 15083

local A_FIELDS = { "w", "item", "qty0", "qty", "buy", "bid", "src", "first", "seen", "left", "st", "sold", "canc", "gone", "back" }
local M_FIELDS = { "w", "kind", "item", "name", "qty", "money", "bid", "dep", "cut", "exp", "first", "seen" }
local TEXT = { src = true, kind = true, name = true }

local function decode(fields, s)
  if type(s) ~= "string" then error("registro que não é texto: " .. tostring(s), 2) end
  local r, i = {}, 1
  for part in (s .. ";"):gmatch("([^;]*);") do
    local k = fields[i]
    if k and part ~= "" then r[k] = TEXT[k] and part or tonumber(part) end
    i = i + 1
  end
  return r
end
local function encode(fields, r)
  local out = {}
  for i, k in ipairs(fields) do out[i] = r[k] == nil and "" or (TEXT[k] and r[k] or ("%.0f"):format(r[k])) end
  return table.concat(out, ";")
end

local function ah(w) return w.db() and w.db().ah end
local function auction(w, id)
  local s = ah(w) and ah(w).a and ah(w).a[id]
  return s and decode(A_FIELDS, s) or nil
end
local function auctionCount(w)
  local n = 0
  for _ in pairs(ah(w) and ah(w).a or {}) do n = n + 1 end
  return n
end
local function letters(w)
  local out = {}
  for i, s in ipairs(ah(w) and ah(w).m or {}) do out[i] = decode(M_FIELDS, s) end
  return out
end
local function count(list, fn)
  local n = 0
  for _, v in ipairs(list) do if fn(v) then n = n + 1 end end
  return n
end

--- Mundo com o addon carregado e o login feito.
local function world(opts)
  local w = W.new(opts)
  w.bag[SALT_ITEM] = 1
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  return w
end

--- Um leilão seu, como o jogo entrega na lista.
local function owned(id, item, qty, buy, left, status)
  return {
    auctionID = id, itemKey = { itemID = item, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 },
    itemLink = "|cffffffff|Hitem:" .. item .. "|h[Item]|h|r", status = status or 0, quantity = qty,
    buyoutAmount = buy, timeLeftSeconds = left or 48 * H,
  }
end

--- Abre o leilão; o addon pede a lista e o jogo a entrega.
local function openAH(w)
  w.fire("AUCTION_HOUSE_SHOW")
  w.advance(1.6)
  w.deliverOwned()
end

local function sale(w, name, qty, bid, deposit, cut)
  deposit, cut = deposit or 0, cut or math.floor(bid * 0.05)
  return {
    subject = "Auction successful: " .. name, money = bid + deposit - cut, expires = w.now() + 30 * DAY,
    invoice = { type = "seller", name = name, buyer = "Fulano", bid = bid, deposit = deposit, cut = cut, count = qty },
  }
end
local function returned(w, kind, name, item, qty)
  return {
    subject = (kind == "e" and "Auction expired: " or "Auction cancelled: ") .. name,
    expires = w.now() + 30 * DAY, items = { { name = name, id = item, count = qty } },
  }
end

print("ForjaDeOuro: leilões e cartas")

-- ── a lista dos seus leilões ─────────────────────────────────────────────────────────────────────

test("abrir o leilão pede a lista uma vez e registra cada leilão com item, quantidade, preço e prazo", function()
  local w = world()
  w.owned = { owned(306300591, RUGGED, 20, 1250, 47 * H), owned(306300592, WICKED, 1, 80000, 11 * H) }
  w.fire("AUCTION_HOUSE_SHOW")
  w.advance(1.4)
  eq(#w.queries, 0, "pedido antes de 1,5 s")
  w.advance(0.2)
  eq(#w.queries, 1, "pedido ao abrir")
  eq(auctionCount(w), 0, "nada registrado antes de o jogo entregar a lista")
  w.deliverOwned()
  local a = auction(w, 306300591)
  truthy(a, "leilão registrado")
  eq(a.w, 1, "personagem")
  eq(a.item, RUGGED, "item")
  eq(a.qty0, 20, "quantidade anunciada")
  eq(a.qty, 20, "quantidade vista")
  eq(a.buy, 1250, "preço")
  eq(a.src, "l", "soube pela lista")
  eq(a.first, w.now(), "quando soube")
  eq(a.seen, w.now(), "visto agora")
  eq(a.left, 47 * H, "prazo")
  eq(a.st, 0, "ativo")
  eq(a.sold, nil, "não vendido")
  eq(auction(w, 306300592).item, WICKED, "segundo leilão")
  eq(ah(w).who[1], ME, "personagem na lista")
  eq(ah(w).side[1], "Alliance", "facção")
  eq(ah(w).list[1], w.now(), "hora da lista completa")
  eq(ah(w).listN[1], 2, "leilões na lista")
  eq(ah(w).v, 1, "formato")
  w.advance(60)
  eq(#w.queries, 1, "não pede de novo sozinho")
end)

test("venda parcial e leilão vendido: a quantidade vista cai e a hora da venda fica gravada uma vez", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900), owned(1002, WICKED, 1, 80000) }
  openAH(w)
  w.advance(600)
  w.owned = { owned(1001, THORIUM, 12, 900), owned(1002, WICKED, 1, 80000, 0, 1) }
  w.deliverOwned()
  local sold = w.now()
  eq(auction(w, 1001).qty0, 20, "anunciado")
  eq(auction(w, 1001).qty, 12, "restante")
  eq(auction(w, 1002).st, 1, "estado vendido")
  eq(auction(w, 1002).sold, sold, "hora da venda")
  w.advance(300)
  w.deliverOwned()
  eq(auction(w, 1002).sold, sold, "hora da venda não anda")
  eq(auction(w, 1002).seen, w.now(), "mas continua sendo visto")
end)

test("leilão que saiu da lista só é marcado quando a lista veio completa", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900), owned(1002, WICKED, 1, 80000) }
  openAH(w)
  w.advance(600)
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.ownedFull = false -- o jogo diz que a lista ainda não veio inteira
  w.deliverOwned()
  eq(auction(w, 1002).gone, nil, "lista incompleta não marca saída")
  eq(ah(w).raw.full, "incompleta", "o que o jogo respondeu")
  w.advance(1)
  w.ownedFull = true
  w.deliverOwned()
  eq(auction(w, 1002).gone, w.now(), "saiu da lista completa")
  eq(auction(w, 1001).gone, nil, "o outro continua")
  eq(ah(w).raw.full, "api", "veio completa pela resposta do jogo")
  eq(ah(w).listN[1], 1, "leilões na lista")
end)

test("posição da lista sem resposta não deixa marcar quem saiu", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900), owned(1002, WICKED, 1, 80000) }
  openAH(w)
  w.advance(600)
  w.owned = { owned(1001, THORIUM, 20, 900), "nil" }
  w.deliverOwned()
  eq(auction(w, 1002).gone, nil, "sem resposta não é saída")
  w.advance(1)
  w.owned = { owned(1001, THORIUM, 20, 900), "error" }
  w.deliverOwned()
  eq(auction(w, 1002).gone, nil, "erro do jogo não é saída")
  eq(ah(w).err, nil, "erro do jogo contido, sem contar como erro do addon")
end)

test("leilão que volta à lista perde a marca de saída e conta a volta", function()
  local w = world({ noFullApi = true })
  w.owned = { owned(1001, THORIUM, 20, 900), owned(1002, WICKED, 1, 80000) }
  openAH(w)
  eq(ah(w).raw.full, "contagem", "sem a resposta de lista completa, vale a contagem")
  w.advance(600)
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.deliverOwned()
  truthy(auction(w, 1002).gone, "marcado como fora")
  w.advance(600)
  w.owned = { owned(1001, THORIUM, 20, 900), owned(1002, WICKED, 1, 80000) }
  w.deliverOwned()
  eq(auction(w, 1002).gone, nil, "voltou")
  eq(auction(w, 1002).back, 1, "volta contada")
end)

test("lista que chega com o leilão fechado é ignorada", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.deliverOwned()
  eq(w.ahCalls(), 0, "nenhuma pergunta fora do leilão")
  openAH(w)
  w.fire("AUCTION_HOUSE_CLOSED")
  w.owned = {}
  w.advance(5)
  w.deliverOwned() -- (um aviso de lista vazia depois de fechar não pode marcar tudo como fora)
  eq(auction(w, 1001).gone, nil, "não marcado depois de fechar")
end)

test("avisos de lista em rajada viram uma leitura na hora e uma no fim", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900) }
  openAH(w)
  local before = w.calls.GetNumOwnedAuctions
  w.advance(5)
  for _ = 1, 10 do w.deliverOwned() end
  eq(w.calls.GetNumOwnedAuctions - before, 1, "uma leitura na hora")
  w.advance(1)
  eq(w.calls.GetNumOwnedAuctions - before, 2, "e uma no fim")
end)

-- ── o pedido da lista ────────────────────────────────────────────────────────────────────────────

test("com o sistema de mensagens ocupado o addon espera o aviso do jogo para pedir", function()
  local w = world()
  w.ahReady = false
  w.fire("AUCTION_HOUSE_SHOW")
  w.advance(30)
  eq(#w.queries, 0, "não pede com o sistema ocupado")
  w.ahReady = true
  w.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
  eq(#w.queries, 0, "nem no mesmo instante do aviso (a vez é de quem já esperava)")
  w.advance(0.6)
  eq(#w.queries, 1, "pede meio segundo depois")
  w.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
  w.advance(5)
  eq(#w.queries, 1, "avisos seguintes não geram pedido")
end)

test("anunciar vários leilões seguidos gera um pedido só, depois do último", function()
  local w = world()
  openAH(w)
  eq(#w.queries, 1, "pedido ao abrir")
  w.advance(20)
  for i = 1, 5 do
    w.fire("AUCTION_HOUSE_AUCTION_CREATED", 2000 + i)
    w.advance(2)
  end
  eq(#w.queries, 1, "ainda anunciando")
  w.advance(3.1)
  eq(#w.queries, 2, "um pedido 5 s depois do último anúncio")
  for i = 1, 5 do
    local a = auction(w, 2000 + i)
    truthy(a, "leilão anunciado registrado")
    eq(a.src, "a", "soube pelo aviso")
    eq(a.item, nil, "sem item até a lista chegar")
  end
  eq(ah(w).raw.created, "number", "o que o aviso de leilão criado trouxe")
  w.owned = { owned(2001, THORIUM, 20, 900) }
  w.deliverOwned()
  eq(auction(w, 2001).item, THORIUM, "a lista completa o registro")
  eq(auction(w, 2001).src, "a", "e a origem continua sendo o aviso")
  truthy(auction(w, 2002).gone, "o que não está na lista completa saiu")
end)

test("dois pedidos nunca saem com menos de 10 s de intervalo", function()
  local w = world()
  openAH(w)
  w.fire("AUCTION_HOUSE_AUCTION_CREATED", 2001)
  w.advance(5.1)
  eq(#w.queries, 1, "o segundo pedido espera")
  w.advance(5)
  eq(#w.queries, 2, "e sai quando o intervalo fecha")
  truthy(w.queries[2] - w.queries[1] >= 10, "intervalo entre os pedidos")
end)

test("fechar o leilão desiste do pedido", function()
  local w = world()
  w.fire("AUCTION_HOUSE_SHOW")
  w.advance(1)
  w.fire("AUCTION_HOUSE_CLOSED")
  w.advance(10)
  eq(#w.queries, 0, "nenhum pedido com o leilão fechado")
  w.fire("AUCTION_HOUSE_SHOW") -- (contraprova: aberto de novo, o pedido sai)
  w.advance(1.6)
  eq(#w.queries, 1, "pedido ao reabrir")
end)

test("cliente sem a função de sistema livre não pede a lista, mas lê quando o jogo entrega", function()
  local w = world()
  w.env.C_AuctionHouse.IsThrottledMessageSystemReady = nil
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.fire("AUCTION_HOUSE_SHOW")
  w.advance(30)
  eq(#w.queries, 0, "não pede")
  w.deliverOwned()
  eq(auction(w, 1001).item, THORIUM, "lê a lista que outro pediu")
end)

test("cancelamento avisado pelo jogo fica gravado, mesmo de leilão que o addon não conhecia", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900) }
  openAH(w)
  w.advance(60)
  w.fire("AUCTION_CANCELED", 1001)
  w.fire("AUCTION_CANCELED", 777)
  eq(auction(w, 1001).canc, w.now(), "cancelado")
  eq(auction(w, 1001).src, "l", "origem mantida")
  eq(auction(w, 777).canc, w.now(), "cancelamento de leilão desconhecido")
  eq(auction(w, 777).src, "c", "soube pelo cancelamento")
  w.fire("AUCTION_CANCELED", 0)
  w.fire("AUCTION_CANCELED", nil)
  w.fire("AUCTION_CANCELED", "texto")
  eq(auctionCount(w), 2, "número inválido não cria registro")
  eq(ah(w).err, nil, "sem erro")
end)

-- ── o correio ────────────────────────────────────────────────────────────────────────────────────

test("carta de venda vira um registro com os dados da fatura, sem o nome de quem comprou", function()
  local w = world()
  w.inbox = { sale(w, "Rugged Leather", 20, 25000, 300, 1250) }
  w.openMail()
  local m = letters(w)
  eq(#m, 1, "cartas")
  eq(m[1].w, 1, "personagem")
  eq(m[1].kind, "v", "tipo")
  eq(m[1].name, "Rugged Leather", "item")
  eq(m[1].qty, 20, "quantidade")
  eq(m[1].money, 25000 + 300 - 1250, "ouro na carta")
  eq(m[1].bid, 25000, "venda")
  eq(m[1].dep, 300, "depósito")
  eq(m[1].cut, 1250, "corte")
  eq(m[1].exp, w.now() + 30 * DAY, "quando expira")
  eq(m[1].first, w.now(), "vista pela primeira vez")
  eq(ah(w).mail[1], w.now(), "hora da leitura")
  eq(ah(w).mailN[1], 1, "cartas do leilão na caixa")
  eq(ah(w).raw.types, "seller", "tipos de fatura vistos")
  for _, s in ipairs(ah(w).m) do truthy(not s:find("Fulano", 1, true), "nome de quem comprou fora do registro") end
end)

test("cartas de expirado e de cancelado trazem o item devolvido e a quantidade", function()
  local w = world()
  w.inbox = { returned(w, "e", "Wicked Leather Gauntlets", WICKED, 1), returned(w, "c", "Thorium Bar", THORIUM, 20) }
  w.inbox[2].items = { { name = "Thorium Bar", id = THORIUM, count = 12 }, { name = "Thorium Bar", id = THORIUM, count = 8 } }
  w.openMail()
  local m = letters(w)
  eq(#m, 2, "cartas")
  eq(m[1].kind, "e", "expirado")
  eq(m[1].item, WICKED, "item devolvido")
  eq(m[1].qty, 1, "quantidade")
  eq(m[2].kind, "c", "cancelado")
  eq(m[2].item, THORIUM, "item devolvido")
  eq(m[2].qty, 20, "anexos do mesmo item somados")
  eq(m[2].name, "Thorium Bar", "nome")
  eq(ah(w).raw.item, "igual", "o item do anexo bateu com o link dele")
end)

test("anexo cujo link discorda do item lido deixa a carta de fora e fica anotado", function()
  local w = world()
  local wrong = returned(w, "e", "Thorium Bar", 134939, 3) -- (como viria se a ordem das respostas fosse outra: textura e qualidade)
  wrong.items[1].link = THORIUM
  local nolink = returned(w, "c", "Rugged Leather", RUGGED, 20)
  nolink.items[1].link = "none"
  local secret = returned(w, "c", "Wicked Leather Gauntlets", WICKED, 1)
  secret.items[1].link = "secret"
  w.inbox = { nolink, secret }
  w.openMail()
  local m = letters(w)
  eq(#m, 2, "sem link (ainda não chegou, ou secreto) vale o item lido")
  eq(m[1].item, RUGGED, "item")
  eq(ah(w).raw.item, "sem link", "anotado")
  w.inbox = { nolink, secret, wrong, returned(w, "e", "Thorium Bar", THORIUM, 20) }
  w.advance(5)
  w.fetchMail()
  m = letters(w)
  eq(#m, 3, "a carta do link que discorda fica de fora")
  eq(count(m, function(r) return r.item == 134939 end), 0, "nenhum registro com o item errado")
  eq(ah(w).raw.item, "diferente", "a discordância prevalece na anotação")
  eq(ah(w).err, nil, "sem erro")
end)

test("carta comum, carta de compra e carta esvaziada nunca viram registro", function()
  local w = world()
  local emptied = sale(w, "Rugged Leather", 20, 25000)
  emptied.money = 0 -- ouro já coletado
  local looted = returned(w, "e", "Thorium Bar", THORIUM, 20)
  looted.items = {} -- item já retirado
  w.inbox = {
    { subject = "Oi, tudo bem?", sender = "Amigo", expires = w.now() + 30 * DAY, money = 5000 },
    { subject = "Auction won: Thorium Bar", expires = w.now() + 30 * DAY, items = { { name = "Thorium Bar", id = THORIUM, count = 20 } },
      invoice = { type = "buyer", name = "Thorium Bar", bid = 18000, deposit = 0, cut = 0, count = 20 } },
    { subject = "Outbid on Thorium Bar", expires = w.now() + 30 * DAY, money = 18000 },
    emptied, looted,
    { subject = "Auction expired: Coisas", expires = w.now() + 30 * DAY, items = { { name = "A", id = 1, count = 1 }, { name = "B", id = 2, count = 1 } } },
  }
  w.openMail()
  eq(#letters(w), 0, "nenhuma carta registrada")
  eq(ah(w).mailN[1], 0, "cartas do leilão na caixa")
  eq(ah(w).raw.types, "buyer,seller", "tipos de fatura vistos (só o tipo)")
end)

test("venda pendente fica registrada à parte, sem ouro", function()
  local w = world()
  w.inbox = { {
    subject = "Sale Pending: Thorium Bar", expires = w.now() + 30 * DAY,
    invoice = { type = "seller_temp_invoice", name = "Thorium Bar", bid = 18000, deposit = 200, cut = 900, count = 20 },
  } }
  w.openMail()
  local m = letters(w)
  eq(#m, 1, "cartas")
  eq(m[1].kind, "p", "pendente")
  eq(m[1].money, nil, "sem ouro")
  eq(m[1].bid, 18000, "venda")
  eq(m[1].qty, 20, "quantidade")
end)

test("a mesma caixa lida de novo não cresce (com o cliente descontando o prazo)", function()
  local w = world()
  w.inbox = { sale(w, "Rugged Leather", 20, 25000), returned(w, "e", "Thorium Bar", THORIUM, 20) }
  w.openMail()
  local exp = letters(w)[1].exp
  for _ = 1, 5 do
    w.advance(200)
    w.fire("MAIL_INBOX_UPDATE")
  end
  w.fire("MAIL_CLOSED")
  w.advance(3 * H)
  w.openMail()
  local m = letters(w)
  eq(#m, 2, "cartas")
  eq(m[1].exp, exp, "a hora de expirar não muda")
  eq(m[1].seen, w.now(), "vista de novo agora")
  eq(m[1].first, w.now() - 3 * H - 1000, "primeira vez mantida")
end)

test("a mesma caixa lida de novo não cresce com o prazo parado no cliente (correio aberto por 20 min)", function()
  local w = world({ mailTicks = false })
  w.inbox = { sale(w, "Rugged Leather", 20, 25000), returned(w, "c", "Thorium Bar", THORIUM, 20) }
  w.openMail()
  local exp = letters(w)[1].exp
  for _ = 1, 6 do
    w.advance(200) -- passa da folga de 2 min: a hora calculada anda, a carta é a mesma
    w.fire("MAIL_INBOX_UPDATE")
  end
  eq(#letters(w), 2, "cartas sem atualização da caixa")
  eq(letters(w)[1].exp, exp, "a hora de expirar não anda junto")
  w.fetchMail() -- a caixa vem do servidor de novo: o prazo volta a bater
  eq(#letters(w), 2, "cartas depois da atualização")
  eq(letters(w)[1].exp, exp, "a hora de expirar continua a mesma")
  w.fire("MAIL_CLOSED")
  w.advance(30)
  w.fire("MAIL_SHOW") -- reabriu rápido: o cliente mostra a caixa que já tinha
  eq(#letters(w), 2, "cartas ao reabrir com a caixa guardada")
end)

test("duas cartas iguais na mesma leitura são dois registros, e continuam dois", function()
  local w = world()
  w.inbox = { sale(w, "Thorium Bar", 20, 18000), sale(w, "Thorium Bar", 20, 18000) }
  w.openMail()
  eq(#letters(w), 2, "duas cartas")
  w.advance(100)
  w.fetchMail()
  eq(#letters(w), 2, "relidas")
  table.remove(w.inbox, 1) -- você coletou uma
  w.advance(5)
  w.fetchMail()
  eq(#letters(w), 2, "coletar uma não cria nem apaga registro")
end)

test("carta igual que chega minutos depois de a primeira ser coletada é registro novo", function()
  local w = world()
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.openMail()
  w.inbox = {}
  w.advance(300)
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.fetchMail()
  local m = letters(w)
  eq(#m, 2, "duas vendas")
  eq(m[2].exp - m[1].exp, 300, "com 5 min entre elas")
end)

test("devolução de que você tirou parte dos anexos continua sendo a mesma carta", function()
  local w = world()
  local l = returned(w, "c", "Thorium Bar", THORIUM, 20)
  l.items = { { name = "Thorium Bar", id = THORIUM, count = 12 }, { name = "Thorium Bar", id = THORIUM, count = 8 } }
  w.inbox = { l }
  w.openMail()
  l.items = { nil, { name = "Thorium Bar", id = THORIUM, count = 8 } }
  w.advance(5)
  w.fetchMail()
  local m = letters(w)
  eq(#m, 1, "uma carta")
  eq(m[1].qty, 20, "quantidade devolvida mantida")
end)

test("devolução maior que a registrada não é a mesma carta, mesmo na mesma hora", function()
  local w = world()
  local small, big = returned(w, "c", "Thorium Bar", THORIUM, 5), returned(w, "c", "Thorium Bar", THORIUM, 20)
  w.inbox = { small }
  w.openMail()
  w.inbox = { big } -- a de 5 foi coletada e a de 20, que não cabia na caixa, apareceu
  w.advance(10)
  w.fetchMail()
  local m = letters(w)
  eq(#m, 2, "duas cartas")
  eq(m[1].qty, 5, "a primeira continua com 5")
  eq(m[2].qty, 20, "a segunda entra com 20")
end)

test("carta vista pela primeira vez com o prazo parado tem a hora de expirar corrigida na atualização", function()
  local w = world({ mailTicks = false })
  local l = sale(w, "Thorium Bar", 20, 18000)
  w.inbox = { l }
  w.env.SlashCmdList.FORJADEOURO("leiloes off")
  w.openMail() -- a caixa veio do servidor agora, com o registro desligado
  w.advance(60)
  w.env.SlashCmdList.FORJADEOURO("leiloes on")
  w.fire("MAIL_INBOX_UPDATE") -- primeira leitura, um minuto depois, com o prazo de um minuto atrás
  eq(letters(w)[1].exp, l.expires + 60, "hora calculada adiantada pelo prazo parado")
  w.advance(5)
  w.fetchMail()
  local m = letters(w)
  eq(#m, 1, "a mesma carta")
  eq(m[1].exp, l.expires, "hora de expirar corrigida")
end)

test("três cancelamentos do mesmo item na mesma hora são três registros, em qualquer ordem", function()
  local w = world()
  local a, b, c = returned(w, "c", "Thorium Bar", THORIUM, 20), returned(w, "c", "Thorium Bar", THORIUM, 20), returned(w, "c", "Thorium Bar", THORIUM, 5)
  w.inbox = { a, b, c }
  w.openMail()
  eq(#letters(w), 3, "três cartas")
  w.advance(10)
  w.inbox = { c, b, a }
  w.fetchMail()
  eq(#letters(w), 3, "ordem trocada")
  w.inbox = { c, a }
  w.advance(10)
  w.fetchMail()
  local m = letters(w)
  eq(#m, 3, "uma coletada")
  eq(count(m, function(r) return r.qty == 20 end), 2, "duas de 20")
  eq(count(m, function(r) return r.qty == 5 end), 1, "uma de 5")
end)

test("caixa com mais de 50 cartas: as que aparecem depois entram sem repetir as primeiras", function()
  local w = world()
  for i = 1, 60 do w.inbox[i] = sale(w, "Thorium Bar", i, 1000 * i) end
  w.openMail()
  eq(#letters(w), 50, "as 50 que o jogo mostra")
  for _ = 1, 10 do table.remove(w.inbox, 1) end
  w.advance(20)
  w.fetchMail()
  eq(#letters(w), 60, "as 60, uma vez cada")
end)

test("nome com ponto e vírgula ou muito longo não quebra o registro", function()
  local w = world()
  -- "€" tem 3 bytes: o corte em 80 cai depois do segundo, e os dois têm de sair
  w.inbox = { sale(w, "Poção; estranha", 1, 5000), sale(w, ("a"):rep(78) .. "€€", 2, 7000), sale(w, ("ção"):rep(40), 3, 9000) }
  w.openMail()
  local m = letters(w)
  eq(#m, 3, "cartas")
  eq(m[1].name, "Poção  estranha", "separador trocado por espaço")
  eq(m[1].bid, 5000, "campos seguintes no lugar")
  eq(m[2].name, ("a"):rep(78), "caractere cortado no meio sai inteiro")
  eq(m[2].bid, 7000, "campos seguintes no lugar (nome longo)")
  eq(m[3].name, ("ção"):rep(16), "corte entre dois caracteres mantém os 80 bytes")
  w.advance(10)
  w.fetchMail()
  eq(#letters(w), 3, "relidas sem duplicar")
end)

test("carta lida fora do correio aberto é ignorada", function()
  local w = world()
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.fire("MAIL_INBOX_UPDATE")
  eq(w.ahCalls(), 0, "nenhuma pergunta com o correio fechado")
  w.openMail()
  w.fire("MAIL_CLOSED")
  w.inbox[2] = sale(w, "Rugged Leather", 20, 25000)
  w.advance(5)
  w.fire("MAIL_INBOX_UPDATE")
  eq(#letters(w), 1, "só a lida com o correio aberto")
end)

-- ── regras de ouro ───────────────────────────────────────────────────────────────────────────────

test("em luta o addon não pergunta nada sobre leilões nem correio", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.combat = true
  w.fire("AUCTION_HOUSE_SHOW")
  w.fire("AUCTION_HOUSE_AUCTION_CREATED", 2001)
  w.fire("AUCTION_CANCELED", 2001)
  w.deliverOwned()
  w.openMail()
  w.advance(30)
  w.env.SlashCmdList.FORJADEOURO("")
  eq(w.ahCalls(), 0, "perguntas em luta")
  eq(#w.queries, 0, "pedidos em luta")
  eq(ah(w), nil, "nada gravado em luta")
  -- Contraprova: a luta acabou e os mesmos avisos passam a valer
  w.combat = false
  w.fire("MAIL_CLOSED")
  w.fire("AUCTION_HOUSE_CLOSED")
  w.advance(1)
  openAH(w)
  w.openMail()
  eq(#w.queries, 1, "pedido fora da luta")
  truthy(auction(w, 1001), "leilão lido fora da luta")
  eq(#letters(w), 1, "carta lida fora da luta")
end)

test("restrição do jogo (chefe) também segura leilões e correio", function()
  local w = world()
  w.restriction[3] = true
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  openAH(w)
  w.openMail()
  w.advance(30)
  eq(w.ahCalls(), 0, "perguntas sob restrição")
  w.restriction[3] = nil -- (contraprova: sem a restrição, lê)
  w.deliverOwned()
  w.fetchMail()
  truthy(auction(w, 1001), "leilão lido sem a restrição")
  eq(#letters(w), 1, "carta lida sem a restrição")
end)

test("valor secreto em qualquer resposta do jogo não estoura e não grava lixo", function()
  local w = world()
  local SECRET = w.SECRET
  -- lista: contagem secreta
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.ownedCount = "secret"
  openAH(w)
  eq(auctionCount(w), 0, "contagem secreta: nada lido")
  -- lista: número do leilão secreto, e campos secretos num leilão válido
  w.ownedCount = nil
  local hidden = owned(1002, WICKED, 1, 80000)
  hidden.auctionID = SECRET
  local partial = owned(1003, RUGGED, 20, 1250)
  partial.quantity, partial.buyoutAmount, partial.timeLeftSeconds, partial.status, partial.itemKey = SECRET, SECRET, SECRET, SECRET, SECRET
  w.owned = { owned(1001, THORIUM, 20, 900), hidden, partial }
  w.advance(1)
  w.deliverOwned()
  eq(auctionCount(w), 2, "o de número secreto fica de fora")
  local a = auction(w, 1003)
  eq(a.qty, nil, "quantidade secreta não gravada")
  eq(a.buy, nil, "preço secreto não gravado")
  eq(a.item, nil, "item secreto não gravado")
  eq(a.st, nil, "estado secreto não gravado")
  eq(ah(w).list[1], nil, "lista com posição secreta não vale como completa")
  -- avisos com número secreto
  w.fire("AUCTION_HOUSE_AUCTION_CREATED", SECRET)
  w.fire("AUCTION_CANCELED", SECRET)
  eq(auctionCount(w), 2, "aviso com número secreto não cria registro")
  eq(ah(w).raw.created, "secreto", "anotado que veio secreto")
  -- correio
  local s1 = sale(w, "Thorium Bar", 20, 18000)
  s1.days = "secret"
  local s2 = sale(w, "Thorium Bar", 21, 18000)
  s2.moneySecret = true
  local s3 = sale(w, "Thorium Bar", 22, 18000)
  s3.invoice = "secret"
  local r1 = returned(w, "e", "Thorium Bar", THORIUM, 20)
  r1.items = { "secret" }
  local r2 = returned(w, "e", "Thorium Bar", THORIUM, 20)
  r2.subjectSecret = true
  w.inbox = { s1, s2, s3, r1, r2 }
  w.openMail()
  eq(#letters(w), 0, "nenhuma carta com dado secreto registrada")
  w.inboxCount = "secret"
  w.advance(5)
  w.fetchMail()
  eq(#letters(w), 0, "contagem secreta da caixa: nada lido")
  eq(ah(w).err, nil, "nenhum erro")
  eq(w.db().erro, nil, "nenhum erro nas recargas")
end)

test("erro nos leilões fica guardado à parte, avisa uma vez, e três desligam só os leilões", function()
  local w = world()
  local poisoned = setmetatable({}, { __index = function() error("resposta inesperada do jogo") end })
  w.owned = { poisoned }
  w.fire("AUCTION_HOUSE_SHOW")
  for _ = 1, 3 do
    w.advance(2)
    w.deliverOwned()
  end
  local err = ah(w).err
  truthy(err and err.msg:find("resposta inesperada do jogo", 1, true), "erro guardado em ah.err")
  eq(err.addon, "1.1.0", "versão no erro")
  eq(w.db().erro, nil, "o erro das recargas fica intocado")
  eq(count(w.printed, function(l) return l:find("não consegui registrar os leilões", 1, true) ~= nil end), 1, "um aviso no chat")
  -- desligou só esta parte
  local before = w.ahCalls()
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.advance(2)
  w.deliverOwned()
  w.openMail()
  eq(w.ahCalls(), before, "leilões e correio desligados nesta sessão")
  -- as recargas continuam
  w.itemCd[SALT_ITEM] = { w.clock, 71 * H }
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", SALT_SPELL)
  w.advance(1.1)
  near(w.char().items[SALT_ITEM].ready, w.now() + 71 * H, "recarga do Salt Shaker lida depois do erro")
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Registro de leilões desligado nesta sessão depois de 3 erros", "/forja diz que desligou")
  has(w.printed, "Último erro dos leilões", "/forja mostra o erro")
end)

test("erro nas recargas não desliga os leilões, e o /forja continua respondendo", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900) }
  openAH(w) -- (o personagem já é conhecido desta parte)
  local guid = w.env.UnitGUID
  w.env.UnitGUID = function() error("falha inesperada") end
  for _ = 1, 3 do
    w.fire("PLAYER_ENTERING_WORLD", false, false)
    w.advance(3.1)
  end
  truthy(w.db().erro, "erro das recargas guardado")
  w.env.UnitGUID = guid
  w.advance(600)
  w.owned = { owned(1001, THORIUM, 12, 900) }
  w.deliverOwned()
  eq(auction(w, 1001).qty, 12, "a lista continua sendo lida")
  w.printed = {}
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Leitura desligada nesta sessão depois de 3 erros", "/forja responde com as recargas desligadas")
  has(w.printed, "Leilões: 1 ativo", "e mostra os leilões")
end)

test("cliente sem a casa de leilões moderna, sem correio ou sem facção fica quieto, sem erro", function()
  local w = W.new()
  w.env.C_AuctionHouse, w.env.GetInboxNumItems, w.env.GetInboxHeaderInfo, w.env.GetInboxInvoiceInfo, w.env.GetInboxItem = nil, nil, nil, nil, nil
  w.env.UnitFactionGroup, w.env.issecretvalue, w.env.issecrettable = nil, nil, nil
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.fire("AUCTION_HOUSE_SHOW")
  w.fire("OWNED_AUCTIONS_UPDATED")
  w.fire("AUCTION_HOUSE_AUCTION_CREATED", 2001)
  w.fire("MAIL_SHOW")
  w.fire("MAIL_INBOX_UPDATE")
  w.advance(30)
  w.env.SlashCmdList.FORJADEOURO("")
  eq(ah(w).err, nil, "nenhum erro")
  eq(w.db().erro, nil, "nenhum erro nas recargas")
  eq(#letters(w), 0, "nenhuma carta")
  truthy(auction(w, 2001), "o aviso de leilão criado ainda vale")
end)

test("fatura sem a quantidade (cliente antigo) e carta sem o assunto do jogo também se resolvem", function()
  local w = W.new()
  w.env.AUCTION_EXPIRED_MAIL_SUBJECT, w.env.AUCTION_REMOVED_MAIL_SUBJECT, w.env.AUCTION_INVOICE_MAIL_SUBJECT, w.env.ATTACHMENTS_MAX_RECEIVE = nil, nil, nil, nil
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  local s = sale(w, "Thorium Bar", nil, 18000)
  w.inbox = { s, returned(w, "e", "Thorium Bar", THORIUM, 20), returned(w, "c", "Thorium Bar", THORIUM, 5) }
  w.openMail()
  local m = letters(w)
  eq(#m, 3, "cartas")
  eq(m[1].qty, nil, "venda sem quantidade")
  eq(m[2].kind, "e", "expirado pela frase em inglês")
  eq(m[3].kind, "c", "cancelado pela frase em inglês")
  eq(ah(w).raw.subj, "sold=1 expired=0 removed=0 invoice=0", "frases que este cliente tem")
  w.advance(10)
  w.fetchMail()
  eq(#letters(w), 3, "relidas sem duplicar")
end)

-- ── arquivo salvo ────────────────────────────────────────────────────────────────────────────────

local function savedFile(ahSection)
  return {
    version = 2, addon = "1.1.1",
    chars = {
      [ME] = { name = "Tião", addon = "1.1.1", at = 1796318178, spells = { [17187] = 1796400000 }, items = { [SALT_ITEM] = { has = true, seen = 1796318114, ready = 1796568807 } } },
      [OTHER] = { name = "Tião", at = 1796409903, spells = {}, items = {} },
    },
    ah = ahSection,
  }
end

test("arquivo salvo pela 1.1.1 continua valendo e ganha a seção nova sem mexer nas recargas", function()
  local w = W.new({ saved = savedFile(nil) })
  w.combat = true -- (a leitura do login fica para depois: as recargas guardadas têm de continuar iguais)
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.combat = false
  w.owned = { owned(1001, THORIUM, 20, 900) }
  w.fire("AUCTION_HOUSE_SHOW")
  w.advance(1.6)
  w.deliverOwned()
  eq(auction(w, 1001).item, THORIUM, "leilão registrado")
  eq(w.db().version, 2, "formato")
  eq(w.db().chars[OTHER].at, 1796409903, "outro personagem preservado")
  eq(w.char().items[SALT_ITEM].ready, 1796568807, "recarga do Salt Shaker preservada")
end)

test("outro personagem da conta ganha a própria posição, e os registros dele não são tocados", function()
  local now = W.new().now()
  local saved = savedFile({
    v = 1, who = { OTHER }, side = { "Alliance" },
    a = { [900] = encode(A_FIELDS, { w = 1, item = THORIUM, qty0 = 20, qty = 20, buy = 900, src = "l", first = now - H, seen = now - H, left = 40 * H, st = 0 }) },
    m = { encode(M_FIELDS, { w = 1, kind = "v", name = "Thorium Bar", qty = 20, money = 17100, bid = 18000, dep = 0, cut = 900, exp = now + 30 * DAY, first = now - H, seen = now - H }) },
  })
  local w = W.new({ saved = saved })
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.owned = { owned(1001, WICKED, 1, 80000) }
  openAH(w)
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.inbox[1].expires = now + 30 * DAY -- idêntica à carta do outro personagem
  w.openMail()
  eq(ah(w).who[2], ME, "este personagem na segunda posição")
  eq(auction(w, 1001).w, 2, "leilão deste personagem")
  eq(auction(w, 900).gone, nil, "leilão do outro personagem não sai por não estar na minha lista")
  local m = letters(w)
  eq(#m, 2, "a carta igual do outro personagem não é a minha")
  eq(m[2].w, 2, "carta deste personagem")
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Leilões: 1 ativo", "/forja conta só os deste personagem")
  has(w.printed, "Cartas do leilão: 1 registrada", "/forja conta só as cartas deste personagem")
  -- O jogo reaproveitou o número de um leilão antigo do outro personagem: registro novo, sem herança
  w.advance(60)
  w.owned = { owned(1001, WICKED, 1, 80000), owned(900, RUGGED, 5, 300) }
  w.deliverOwned()
  local reused = auction(w, 900)
  eq(reused.w, 2, "o número agora é deste personagem")
  eq(reused.item, RUGGED, "item novo")
  eq(reused.qty0, 5, "quantidade anunciada nova, não a do registro antigo")
  eq(reused.first, w.now(), "registro novo")
  eq(auctionCount(w), 2, "sem registro a mais")
end)

test("poda por idade: leilão fechado há mais de 30 dias e carta com mais de 45 saem", function()
  local now = W.new().now()
  local function a(last, extra)
    local r = { w = 1, item = THORIUM, qty0 = 20, qty = 20, buy = 900, src = "l", first = last - H, seen = last }
    for k, v in pairs(extra or {}) do r[k] = v end
    return encode(A_FIELDS, r)
  end
  local function m(seen)
    return encode(M_FIELDS, { w = 1, kind = "e", item = THORIUM, name = "Thorium Bar", qty = 20, exp = seen + 30 * DAY, first = seen, seen = seen })
  end
  local saved = savedFile({
    v = 1, who = { ME }, side = { "Alliance" },
    a = { [1] = a(now - 31 * DAY, { gone = now - 31 * DAY }), [2] = a(now - 29 * DAY, { gone = now - 29 * DAY }), [3] = a(now - 40 * DAY, { sold = now - 2 * DAY }) },
    m = { m(now - 46 * DAY), m(now - 44 * DAY), m(now - 50 * DAY), m(now - DAY) },
  })
  local w = W.new({ saved = saved })
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.openMail()
  eq(auction(w, 1), nil, "leilão de 31 dias saiu")
  truthy(auction(w, 2), "leilão de 29 dias ficou")
  truthy(auction(w, 3), "leilão antigo com venda recente ficou")
  local left = letters(w)
  eq(#left, 2, "cartas que ficaram")
  eq(left[1].seen, now - 44 * DAY, "a de 44 dias")
  eq(left[2].seen, now - DAY, "a de ontem")
  eq(#ah(w).m, 2, "lista de cartas sem buraco")
end)

test("teto por conta: o mais antigo sai, e leilão fechado sai antes de leilão aberto", function()
  local now = W.new().now()
  local a, m = {}, {}
  for i = 1, 700 do
    -- registros do maior tamanho possível, todos dentro do prazo; os 100 primeiros ainda abertos
    -- (os abertos são os mais antigos de todos: só ficam se o teto tirar os fechados primeiro)
    local at = i > 100 and now - i * 60 or now - (700 + i) * 60
    local r = { w = 40, item = 288206, qty0 = 99999, qty = 99999, buy = 2147483647, bid = 2147483647, src = "l", first = at, seen = at, left = 172800, st = 1, sold = at, back = 99 }
    if i > 100 then r.canc, r.gone = at, at end
    a[306300000 + i] = encode(A_FIELDS, r)
    m[i] = encode(M_FIELDS, { w = 40, kind = "v", item = 288206, name = ("é"):rep(40), qty = 99999, money = 2147483647, bid = 2147483647, dep = 2147483647, cut = 2147483647, exp = now + 30 * DAY, first = now - i * 60, seen = now - i * 60 })
  end
  local w = W.new({ saved = savedFile({ v = 1, who = { ME }, side = { "Alliance" }, a = a, m = m }) })
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.openMail()
  eq(auctionCount(w), 450, "leilões depois da poda (90% do teto de 500)")
  for i = 1, 100 do truthy(auction(w, 306300000 + i), "leilão aberto " .. i .. " mantido") end
  truthy(auction(w, 306300101), "o fechado mais novo ficou")
  truthy(auction(w, 306300450), "o último fechado dentro do teto ficou")
  eq(auction(w, 306300451), nil, "o primeiro fechado além do teto saiu")
  eq(auction(w, 306300700), nil, "o fechado mais antigo saiu")
  local mails = letters(w)
  eq(#mails, 360, "cartas depois da poda (90% do teto de 400)")
  eq(mails[1].seen, now - 60, "a carta mais nova ficou")
  eq(mails[360].seen, now - 360 * 60, "a última dentro do teto ficou")
  -- (o tamanho do arquivo com os tetos cheios é medido por tests/pior-caso.lua e conferido no teste do site)
end)

test("linha estragada no arquivo salvo é descartada sem erro", function()
  local now = W.new().now()
  local good = encode(A_FIELDS, { w = 1, item = THORIUM, qty0 = 20, qty = 20, buy = 900, src = "l", first = now - H, seen = now - H })
  local saved = savedFile({
    v = 1, who = { ME }, side = "texto", list = 7,
    a = { [10] = good, [11] = 42, [12] = "lixo", [13] = ";;;", texto = good, [14] = { 1, 2 } },
    m = { "lixo", encode(M_FIELDS, { w = 1, kind = "e", item = THORIUM, name = "Thorium Bar", qty = 20, exp = now + 29 * DAY, first = now - H, seen = now - H }), 99, "1;;;" },
  })
  local w = W.new({ saved = saved })
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.openMail()
  eq(ah(w).err, nil, "nenhum erro")
  eq(auctionCount(w), 1, "só o leilão válido")
  truthy(auction(w, 10), "o leilão válido ficou")
  eq(#letters(w), 1, "só a carta válida")
  eq(#ah(w).m, 1, "lista de cartas reescrita")
  eq(type(ah(w).side), "table", "campo de tipo errado refeito")
  eq(type(ah(w).list), "table", "campo de tipo errado refeito")
end)

-- ── /forja ───────────────────────────────────────────────────────────────────────────────────────

test("/forja mostra os leilões ativos, as cartas registradas e quando leu", function()
  local w = world()
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "abra o leilão para eu ler a lista", "antes da primeira lista")
  has(w.printed, "abra o correio para eu ler", "antes da primeira leitura do correio")
  w.owned = { owned(1001, THORIUM, 20, 900), owned(1002, WICKED, 1, 80000), owned(1003, RUGGED, 5, 300, 0, 1) }
  openAH(w)
  w.inbox = { sale(w, "Rugged Leather", 5, 1500) }
  w.openMail()
  w.advance(10 * 60 + 30)
  w.printed = {}
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Leilões: 2 ativos (lista lida há 10 min).", "leilões")
  has(w.printed, "Cartas do leilão: 1 registrada (correio lido há 10 min).", "cartas")
end)

test("/forja leiloes off desliga o registro (nada é perguntado nem gravado) e on religa", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900) }
  openAH(w)
  w.env.SlashCmdList.FORJADEOURO("leiloes off")
  has(w.printed, "DESLIGADO", "confirmação")
  eq(ah(w).off, true, "guardado na conta")
  local before = w.ahCalls()
  w.advance(600)
  w.owned = {}
  w.deliverOwned()
  w.fire("AUCTION_HOUSE_AUCTION_CREATED", 2001)
  w.fire("AUCTION_CANCELED", 1001)
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.openMail()
  w.advance(30)
  eq(w.ahCalls(), before, "nenhuma pergunta com o registro desligado")
  eq(auction(w, 1001).gone, nil, "nada muda nos registros")
  eq(auction(w, 2001), nil, "nenhum registro novo")
  eq(#letters(w), 0, "nenhuma carta")
  w.printed = {}
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "registro desligado", "/forja avisa")
  w.env.SlashCmdList.FORJADEOURO("  Leilões ON ")
  has(w.printed, "LIGADO", "confirmação de religar")
  eq(ah(w).off, nil, "marca removida")
  w.fetchMail() -- (o correio seguia aberto: religado, volta a ler no aviso seguinte)
  eq(#letters(w), 1, "volta a registrar")
  w.printed = {}
  w.env.SlashCmdList.FORJADEOURO("leiloes")
  has(w.printed, "LIGADO", "sem argumento só mostra o estado")
end)

test("/forja leiloes apagar limpa os registros, mantém a escolha de ligado ou desligado e não toca nas recargas", function()
  local w = world()
  w.owned = { owned(1001, THORIUM, 20, 900) }
  openAH(w)
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.openMail()
  w.itemCd[SALT_ITEM] = { w.clock, 71 * H }
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", SALT_SPELL)
  w.advance(1.1)
  local ready = w.char().items[SALT_ITEM].ready
  truthy(ready and ready > w.now(), "recarga lida")
  w.env.SlashCmdList.FORJADEOURO("leiloes off")
  w.env.SlashCmdList.FORJADEOURO("leiloes apagar")
  has(w.printed, "apaguei do arquivo do addon os leilões e as cartas", "confirmação")
  eq(ah(w).off, true, "continua desligado")
  eq(ah(w).a, nil, "leilões apagados")
  eq(ah(w).m, nil, "cartas apagadas")
  eq(ah(w).who, nil, "personagens apagados")
  eq(w.char().items[SALT_ITEM].ready, ready, "recarga intocada")
  w.fetchMail()
  w.deliverOwned()
  eq(ah(w).a, nil, "desligado: nada volta sozinho")
  -- Ligado, apagar zera e o registro recomeça do que o jogo mostrar
  w.env.SlashCmdList.FORJADEOURO("leiloes on")
  w.advance(5)
  w.fetchMail()
  w.deliverOwned()
  eq(#letters(w), 1, "carta registrada de novo")
  w.env.SlashCmdList.FORJADEOURO("leiloes apagar")
  eq(ah(w).off, nil, "continua ligado")
  eq(ah(w).m, nil, "cartas apagadas")
  w.advance(5)
  w.fetchMail()
  w.deliverOwned()
  eq(#letters(w), 1, "a caixa aberta é registrada de novo, uma vez")
  eq(ah(w).raw.types, "seller", "as anotações de conferência também voltam")
  truthy(ah(w).raw.keys, "inclusive os campos da lista")
  eq(auction(w, 1001).item, THORIUM, "a lista também")
  eq(auction(w, 1001).first, w.now(), "como registro novo")
  eq(ah(w).who[1], ME, "personagem de volta")
  eq(ah(w).err, nil, "sem erro")
end)

test("arquivo de uma versão mais nova do addon não é lido nem regravado, e o /forja avisa", function()
  local future = { v = 2, formato = "novo", a = { [1] = "?" } }
  local w = W.new({ saved = savedFile(future) })
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.owned = { owned(1001, THORIUM, 20, 900) }
  openAH(w)
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.openMail()
  eq(ah(w), future, "a mesma tabela")
  eq(ah(w).v, 2, "formato intocado")
  eq(ah(w).a[1], "?", "registros intocados")
  eq(ah(w).a[1001], nil, "nada acrescentado")
  eq(ah(w).m, nil, "nada criado")
  eq(ah(w).err, nil, "sem erro")
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "versão mais nova do addon", "/forja avisa")
end)

test("conta com 40 personagens registrados: o 41º fica de fora, sem erro, e o /forja avisa", function()
  local who, side = {}, {}
  for i = 1, 40 do who[i], side[i] = ("Player-6925-0%07X"):format(0x1000000 + i), "Alliance" end
  local w = W.new({ saved = savedFile({ v = 1, who = who, side = side }) })
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.owned = { owned(1001, THORIUM, 20, 900) }
  openAH(w)
  w.inbox = { sale(w, "Thorium Bar", 20, 18000) }
  w.openMail()
  eq(#ah(w).who, 40, "nenhum personagem a mais")
  eq(auctionCount(w), 0, "nenhum leilão")
  eq(#letters(w), 0, "nenhuma carta")
  eq(ah(w).err, nil, "sem erro")
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "este personagem ficou de fora (o registro guarda até 40 personagens por conta", "/forja avisa")
  w.env.SlashCmdList.FORJADEOURO("leiloes apagar")
  w.advance(5)
  w.deliverOwned()
  eq(ah(w).who[1], ME, "depois de apagar, este personagem entra")
  truthy(auction(w, 1001), "e os leilões dele também")
end)
