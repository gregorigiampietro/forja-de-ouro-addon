-- Simulação mínima da API do WoW (cliente do Forever) para testar o addon fora do jogo.
-- O que importa imitar:
--   - valores "secretos": para o type() são números, mas comparar, fazer conta ou formatar dá erro;
--   - luta (InCombatLockdown) e restrições do jogo para addons;
--   - eventos só chegam a quem os registrou (e os de unidade, só da unidade pedida);
--   - C_Timer.After e o relógio (GetTime e time andam juntos);
--   - um erro que escapa do addon vira erro do teste (no jogo, seria a janela de erro de Lua);
--   - os seus leilões (C_AuctionHouse) e a caixa do correio (GetInbox*), com as duas formas possíveis
--     de o cliente contar o prazo de uma carta: descontando o tempo a cada pergunta, ou parado desde
--     a última vez que a caixa veio do servidor.
local W = {}

local function boom() error("valor secreto usado", 2) end
local SECRET_MT = {
  __index = boom, __newindex = boom, __call = boom, __concat = boom, __len = boom, __unm = boom,
  __add = boom, __sub = boom, __mul = boom, __div = boom, __mod = boom, __pow = boom,
  __lt = boom, __le = boom, __eq = boom,
}

local COOLDOWN_APIS = { "GetItemCooldown", "GetSpellCooldown", "ShouldSpellCooldownBeSecret", "GetItemCount" }
local AH_APIS = {
  "IsThrottledMessageSystemReady", "QueryOwnedAuctions", "GetNumOwnedAuctions", "GetOwnedAuctionInfo", "HasFullOwnedAuctionResults",
  "GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "GetInboxItem", "GetInboxItemLink",
}
local DAY = 86400

function W.new(opts)
  opts = opts or {}
  local w = {
    clock = 1000.0, epoch = 1796000000,
    combat = false, restriction = {},
    timers = {}, calls = {}, printed = {}, frames = {},
    guid = "Player-6925-004CCFF5", name = "Tião", version = "1.1.0",
    itemCd = {}, spellCd = {}, spellSecret = {}, bag = {},
    saved = opts.saved,
    -- Leilões próprios: `owned` é a lista que o jogo entrega; `ownedFull` é a resposta de "veio completa"
    faction = "Alliance", owned = {}, ownedFull = true, ahReady = true, queries = {},
    -- Correio: cartas com `expires` (hora em que expiram); `mailTicks` = o cliente desconta o prazo sozinho
    inbox = {}, mailTicks = opts.mailTicks ~= false, mailFetched = nil, inboxShown = 50,
  }
  w.SECRET = setmetatable({}, SECRET_MT)
  local SECRET = w.SECRET

  local function count(name) w.calls[name] = (w.calls[name] or 0) + 1 end

  local env = setmetatable({}, { __index = _G })
  w.env = env

  env.type = function(v) if rawequal(v, SECRET) then return "number" end return type(v) end
  env.tostring = function(v) if rawequal(v, SECRET) then boom() end return tostring(v) end
  env.issecretvalue = function(v) return rawequal(v, SECRET) end
  env.issecrettable = function() return false end
  env.print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    w.printed[#w.printed + 1] = table.concat(parts, " ")
  end

  env.GetTime = function() return w.clock end
  env.time = function() return math.floor(w.epoch + (w.clock - 1000)) end
  env.InCombatLockdown = function() return w.combat end
  env.UnitGUID = function(unit) if unit == "player" then return w.guid end end
  env.UnitName = function(unit) if unit == "player" then return w.name end end
  -- No Forever o nome completo vem com espaço ("Tião Xamã"), como no roster e no remetente das mensagens
  w.fullName = "Tião Xamã"
  env.GetUnitName = function(unit, withServer) if unit == "player" then return withServer and w.fullName or w.name end end
  env.UnitFactionGroup = function(unit) if unit == "player" then return w.faction, w.faction end end

  -- Frases do jogo para os assuntos das cartas do leilão (cliente em inglês)
  env.AUCTION_SOLD_MAIL_SUBJECT = "Auction successful: %s"
  env.AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s"
  env.AUCTION_REMOVED_MAIL_SUBJECT = "Auction cancelled: %s"
  env.AUCTION_INVOICE_MAIL_SUBJECT = "Sale Pending: %s"
  env.ATTACHMENTS_MAX_RECEIVE = 16

  env.C_AuctionHouse = {
    IsThrottledMessageSystemReady = function() count("IsThrottledMessageSystemReady") return w.ahReady end,
    QueryOwnedAuctions = function(sorts)
      count("QueryOwnedAuctions")
      if type(sorts) ~= "table" then error("QueryOwnedAuctions: esperava a lista de ordenação") end
      w.queries[#w.queries + 1] = w.clock
    end,
    GetNumOwnedAuctions = function()
      count("GetNumOwnedAuctions")
      if w.ownedCount == "secret" then return SECRET end
      if w.ownedCount == "error" then error("falha na API") end
      return w.ownedCount or #w.owned
    end,
    GetOwnedAuctionInfo = function(i)
      count("GetOwnedAuctionInfo")
      local info = w.owned[i]
      if info == "error" then error("falha na API") end
      if info == "nil" then return nil end
      return info
    end,
    HasFullOwnedAuctionResults = function() count("HasFullOwnedAuctionResults") return w.ownedFull end,
  }
  if opts.noFullApi then env.C_AuctionHouse.HasFullOwnedAuctionResults = nil end

  local function daysLeft(letter)
    if letter.days ~= nil then return letter.days end -- (resposta forçada: "secret" ou um valor)
    local base = w.mailTicks and env.time() or (w.mailFetched or env.time())
    return (letter.expires - base) / DAY
  end
  env.GetInboxNumItems = function()
    count("GetInboxNumItems")
    if w.inboxCount == "secret" then return SECRET, SECRET end
    return math.min(#w.inbox, w.inboxShown), #w.inbox
  end
  env.GetInboxHeaderInfo = function(i)
    count("GetInboxHeaderInfo")
    local l = w.inbox[i]
    if not l then return end
    if l.header == "error" then error("falha na API") end
    local days = daysLeft(l)
    if days == "secret" then days = SECRET end
    local money = l.money or 0
    if l.moneySecret then money = SECRET end
    local subject = l.subject
    if l.subjectSecret then subject = SECRET end
    return "icone", "papel", l.sender or "Alliance Auction House", subject, money, 0, days, l.items and #l.items or 0, false, false, false, false, false
  end
  env.GetInboxInvoiceInfo = function(i)
    count("GetInboxInvoiceInfo")
    local v = w.inbox[i] and w.inbox[i].invoice
    if not v then return end
    if v == "error" then error("falha na API") end
    if v == "secret" then return SECRET, SECRET, SECRET, SECRET, SECRET, SECRET, SECRET, 0, 0, 0, SECRET end
    -- tipo, item, quem comprou, lance, compra, depósito, corte, atraso, hora, minuto, quantidade
    return v.type, v.name, v.buyer or "Comprador", v.bid, v.buyout or v.bid, v.deposit, v.cut, 0, 0, 0, v.count
  end
  env.GetInboxItem = function(i, j)
    count("GetInboxItem")
    local l = w.inbox[i]
    local it = l and l.items and l.items[j]
    if not it then return end
    if it == "secret" then return SECRET, SECRET, SECRET, SECRET end
    return it.name, it.id, "textura", it.count, 1, true
  end
  -- (`link` no anexo: "secret", "none" = ainda sem link, ou o número do item que o link traz)
  env.GetInboxItemLink = function(i, j)
    count("GetInboxItemLink")
    local l = w.inbox[i]
    local it = l and l.items and l.items[j]
    if not it or it == "secret" or it.link == "none" then return nil end
    if it.link == "secret" then return SECRET end
    return ("|cffffffff|Hitem:%d::::::::60:::::|h[%s]|h|r"):format(it.link or it.id, it.name)
  end

  env.Enum = {
    AddOnRestrictionType = { Combat = 0, Chat = 1, Map = 2, Encounter = 3, ChallengeMode = 4, PvPMatch = 5 },
    PlayerInteractionType = { Banker = 8, GuildBanker = 10, MailInfo = 17 },
    SendAddonMessageResult = { Success = 0, InvalidPrefix = 1, InvalidMessage = 2, AddonMessageThrottle = 3, ChannelThrottle = 8 },
  }
  env.C_RestrictedActions = {
    IsAddOnRestrictionActive = function(kind) return w.restriction[kind] == true end,
  }
  env.C_AddOns = {
    GetAddOnMetadata = function(name, field) if name == "ForjaDeOuro" and field == "Version" then return w.version end end,
  }
  env.C_Secrets = {
    ShouldSpellCooldownBeSecret = function(spell) count("ShouldSpellCooldownBeSecret") return w.spellSecret[spell] == true end,
  }
  env.C_Container = {
    GetItemCooldown = function(item)
      count("GetItemCooldown")
      local v = w.itemCd[item]
      if v == "error" then error("falha na API") end
      if v == "nil" then return end -- (o jogo não responde: nenhum valor, como pode acontecer ao sair)
      if v == "secret" then return SECRET, SECRET, 1 end
      if v then return v[1], v[2], 1 end
      return 0, 0, 1
    end,
  }
  env.C_Spell = {
    GetSpellCooldown = function(spell)
      count("GetSpellCooldown")
      local v = w.spellCd[spell]
      if v == "error" then error("falha na API") end
      if v == "nil" then return nil end
      if v == "secret" then return { startTime = SECRET, duration = SECRET, isEnabled = true, modRate = 1 } end
      if v then return { startTime = v[1], duration = v[2], isEnabled = true, modRate = 1 } end
      return { startTime = 0, duration = 0, isEnabled = true, modRate = 1 }
    end,
    GetSpellName = function(spell) return "Feitiço " .. spell end,
  }
  env.C_Item = {
    GetItemCount = function(item) count("GetItemCount") return w.bag[item] or 0 end,
    GetItemNameByID = function(item) return "Item " .. item end,
  }
  env.C_Timer = {
    After = function(delay, fn) w.timers[#w.timers + 1] = { at = w.clock + delay, fn = fn } end,
  }
  env.SlashCmdList = {}

  -- Quadros: eventos e scripts de verdade; o resto da interface (tamanho, posição, fontes...) aceita qualquer
  -- chamada sem efeito, guardando só o texto e se está visível (o que os testes da janela da guilda conferem)
  local UI = {}
  UI.__index = function(_, key)
    if UI[key] ~= nil then return UI[key] end
    return function() end
  end
  function UI:RegisterEvent(event) self.events[event] = true end
  function UI:RegisterUnitEvent(event, ...) self.events[event] = true self.units[event] = { ... } end
  function UI:UnregisterEvent(event) self.events[event] = nil self.units[event] = nil end
  function UI:UnregisterAllEvents() self.events, self.units = {}, {} end
  function UI:SetScript(name, fn)
    self.scripts[name] = fn
    if name == "OnEvent" then self.script = fn end
  end
  function UI:GetScript(name) return self.scripts[name] end
  function UI:SetText(text) self.text = text end
  function UI:GetText() return rawget(self, "text") or "" end
  function UI:Show()
    local was = self.shown
    self.shown = true
    if not was and self.scripts.OnShow then self.scripts.OnShow(self) end
  end
  function UI:Hide()
    local was = self.shown
    self.shown = false
    if was and self.scripts.OnHide then self.scripts.OnHide(self) end
  end
  function UI:IsShown() return self.shown end
  function UI:Click() if self.scripts.OnClick then self.scripts.OnClick(self, "LeftButton") end end
  local function newRegion() return setmetatable({ events = {}, units = {}, scripts = {}, shown = true }, UI) end
  function UI:CreateFontString() return newRegion() end
  function UI:CreateTexture() return newRegion() end
  env.CreateFrame = function(kind, name)
    local f = newRegion()
    f.kind = kind
    if name then env[name] = f end
    w.frames[#w.frames + 1] = f
    return f
  end
  env.UIParent = newRegion()
  env.UISpecialFrames = {}
  env.date = os.date
  env.RAID_CLASS_COLORS = { WARRIOR = { colorStr = "ffc69b6d" }, PRIEST = { r = 1, g = 1, b = 1 } }
  -- Guilda: roster do jogo (`w.roster` = { {nome, online, zona}, ... }) e o sussurro aberto
  w.roster, w.inGuild, w.tells = {}, true, {}
  env.IsInGuild = function() return w.inGuild end
  env.GetNumGuildMembers = function() return #w.roster, 0 end
  env.GetGuildRosterInfo = function(i)
    local r = w.roster[i]
    if r then return r[1], "Membro", 3, 60, "Guerreiro", r[3] or "", "", "", r[2] == true end
  end
  env.C_GuildInfo = { GuildRoster = function() count("GuildRoster") end }
  env.ChatFrame_SendTell = function(target) w.tells[#w.tells + 1] = target end
  w.invites = {}
  env.C_PartyInfo = { InviteUnit = function(target) w.invites[#w.invites + 1] = target end }
  -- Mensagens entre addons: as enviadas ficam em `w.sent` ({prefixo, texto, canal, hora}); `w.throttle` = quantas das
  -- próximas o jogo recusa por limite; `w.chatLock` = trava do chat. `w.hear` entrega uma mensagem de um colega.
  w.sent, w.prefixes, w.throttle, w.chatLock = {}, {}, 0, false
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix)
      if #prefix > 16 then error("prefixo longo demais") end
      w.prefixes[prefix] = true
      return 0
    end,
    SendAddonMessage = function(prefix, text, channel)
      if not w.prefixes[prefix] then return 1 end
      if type(text) ~= "string" or #text > 255 or text:find("%z") then error("mensagem inválida para o jogo") end
      if w.throttle > 0 then
        w.throttle = w.throttle - 1
        return 3
      end
      w.sent[#w.sent + 1] = { prefix = prefix, text = text, channel = channel, at = w.clock }
      return 0
    end,
    InChatMessagingLockdown = function() return w.chatLock end,
  }
  -- Banco da guilda: `w.bank` = { money, tab (aberta), tabs = { [aba] = { name, viewable, slots = { [slot] = { item, qtd } } } },
  -- log = { [aba] = { {tipo, quem, item, qtd, anos, meses, dias, horas}, ... } }, moneyLog = { {tipo, quem, cobre, a, m, d, h} } }
  w.guildName = "Special Grade"
  w.bank = { money = 0, tab = 1, tabs = {}, log = {}, moneyLog = {} }
  env.GetGuildInfo = function(unit) if unit == "player" and w.inGuild then return w.guildName, "Membro", 3 end end
  env.GetGuildBankMoney = function() return w.bank.money end
  env.GetCurrentGuildBankTab = function() return w.bank.tab end
  env.GetGuildBankTabInfo = function(tab)
    local t = w.bank.tabs[tab]
    if t then return t.name, 1, t.viewable ~= false, true, 0, 0 end
  end
  env.GetGuildBankItemLink = function(tab, slot)
    local s = w.bank.tabs[tab] and w.bank.tabs[tab].slots[slot]
    if s then return ("|cffffffff|Hitem:%d::::::::60:::::|h[%s]|h|r"):format(s[1], s[3] or ("Item " .. s[1])) end
  end
  env.GetGuildBankItemInfo = function(tab, slot)
    local s = w.bank.tabs[tab] and w.bank.tabs[tab].slots[slot]
    if s then return 1, s[2], false, false, 1 end
  end
  env.GetNumGuildBankTransactions = function(tab) return #(w.bank.log[tab] or {}) end
  env.GetGuildBankTransaction = function(tab, i)
    local e = w.bank.log[tab][i]
    local link = e[3] and ("|cffffffff|Hitem:%d|h[Item]|h|r"):format(e[3]) or nil
    return e[1], e[2], link, e[4], nil, nil, e[5], e[6], e[7], e[8]
  end
  env.GetNumGuildBankMoneyTransactions = function() return #w.bank.moneyLog end
  env.GetGuildBankMoneyTransaction = function(i) return unpack(w.bank.moneyLog[i]) end

  --- Uma mensagem de addon chega de um colega (no canal da guilda, por padrão).
  function w.hear(prefix, text, sender, channel)
    w.fire("CHAT_MSG_ADDON", prefix, text, channel or "GUILD", sender)
  end

  --- Dispara um evento do jogo para quem o registrou.
  function w.fire(event, ...)
    for _, f in ipairs(w.frames) do
      if f.events[event] and f.script then
        local units, go = f.units[event], true
        if units then
          go = false
          for _, u in ipairs(units) do if u == (...) then go = true end end
        end
        if go then f.script(f, event, ...) end
      end
    end
  end

  --- Avança o relógio, rodando os temporizadores que vencem no caminho.
  function w.advance(seconds)
    local stop = w.clock + seconds
    while true do
      local nextIndex
      for i, t in ipairs(w.timers) do
        if t.at <= stop and (not nextIndex or t.at < w.timers[nextIndex].at) then nextIndex = i end
      end
      if not nextIndex then break end
      local t = table.remove(w.timers, nextIndex)
      w.clock = math.max(w.clock, t.at)
      t.fn()
    end
    w.clock = stop
  end

  --- A caixa do correio veio do servidor agora (com o prazo parado, é daqui que ele conta).
  function w.fetchMail()
    w.mailFetched = env.time()
    w.fire("MAIL_INBOX_UPDATE")
  end

  --- Abre o correio: o jogo avisa e a caixa chega do servidor.
  function w.openMail()
    w.fire("MAIL_SHOW")
    w.fetchMail()
  end

  --- O jogo entrega a lista dos seus leilões.
  function w.deliverOwned() w.fire("OWNED_AUCTIONS_UPDATED") end

  --- Perguntas sobre leilões e correio feitas ao jogo (as que não podem acontecer em luta).
  function w.ahCalls()
    local n = 0
    for _, name in ipairs(AH_APIS) do n = n + (w.calls[name] or 0) end
    return n
  end

  --- Chamadas de recarga feitas ao jogo (as que não podem acontecer em luta).
  function w.cooldownCalls()
    local n = 0
    for _, name in ipairs(COOLDOWN_APIS) do n = n + (w.calls[name] or 0) end
    return n
  end

  function w.now() return env.time() end
  function w.db() return env.ForjaDeOuroDB end
  function w.char() return env.ForjaDeOuroDB and env.ForjaDeOuroDB.chars and env.ForjaDeOuroDB.chars[w.guid] end

  --- Carrega o addon como o jogo: os arquivos que o .toc lista, na ordem, todos com a mesma tabela
  --- privada; depois o SavedVariables e o ADDON_LOADED.
  function w.load(dir)
    local private = {}
    for line in io.lines(dir .. "/ForjaDeOuro.toc") do
      local file = line:gsub("\r", ""):match("^%s*([^#%s].-)%s*$")
      if file then
        local chunk = assert(loadfile(dir .. "/" .. file))
        setfenv(chunk, env)
        chunk("ForjaDeOuro", private)
      end
    end
    w.private = private
    env.ForjaDeOuroDB = w.saved
    env.ForjaDeOuroRepasse = opts.savedChar
    w.fire("ADDON_LOADED", "ForjaDeOuro")
    return w
  end

  return w
end

return W
