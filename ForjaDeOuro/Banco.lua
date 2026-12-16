-- Forja de Ouro, banco da guilda: guarda o que VOCÊ vê no banco da guilda, para a página Guilda > Banco do site.
-- Só olha. Não faz nenhum pedido ao jogo: lê a aba que você abriu (o próprio banco pede ao servidor), o ouro e os
-- registros que a janela do banco carregou. Não deposita, não saca, não move nada. Sem o banco aberto, fica quieto.
--
-- Regras (as mesmas das outras partes): nada em luta nem sob restrição do jogo; todo valor do jogo passa pelo teste
-- de segredo; evento ou função que não exista neste cliente deixa esta parte quieta. Um erro aqui fica guardado em
-- banco.err e, depois de três na sessão, desliga SÓ esta parte.
--
-- Tamanho (o arquivo vai inteiro no "Enviar do PC"): uma guilda por conta, cada aba e cada registro em UMA linha.
--
-- ForjaDeOuroDB.banco = {
--   v = 1,
--   g = "Special Grade",             -- guilda destes dados (outra guilda substitui tudo)
--   w = "Tião",                      -- quem viu por último
--   money = cobre, moneyAt = hora,   -- ouro do banco e quando foi lido
--   tabs = { [aba] = "hora;nome;item:qtd,item:qtd,..." },   -- itens somados por item (sem posição)
--   log = { [aba] = "hora;tipo,quem,item,qtd,horasAtrás;..." },  -- registro de itens de cada aba
--   logMoney = "hora;tipo,quem,cobre,horasAtrás;...",              -- registro do ouro
--   err = { msg, at, addon },
-- }
local _, ns = ...
if type(ns) ~= "table" or not ns.Secret or not ns.Busy then return end
local Secret, Busy = ns.Secret, ns.Busy
local VERSION = ns.VERSION or "?"

local MAX_TABS, MAX_SLOTS, MAX_LOG = 8, 98, 25
local MAX_NAME = 24 -- bytes do nome de um item guardado
local MONEY_LOG_TAB = MAX_TABS + 1 -- (a aba "Ouro" do registro no jogo)

local open, errors, off = false, 0, false

local function DB()
  if type(ForjaDeOuroDB) ~= "table" then return nil end
  local b = ForjaDeOuroDB.banco
  if type(b) ~= "table" or b.v ~= 1 then
    b = { v = 1 }
    ForjaDeOuroDB.banco = b
  end
  return b
end

local function Str(v) if type(v) == "string" and not Secret(v) then return v end end
local function Num(v) if type(v) == "number" and not Secret(v) and v == v then return v end end
-- Campo de texto dentro de uma linha: sem os separadores e com no máximo `max` bytes (cortado sem partir um acento)
local function Field(s, max)
  max = max or 40
  local text = (Str(s) or ""):gsub("[;,:\n\r|]", " ")
  if #text <= max then return text end
  -- Volta até o começo do último caractere; se ele não coube inteiro, sai também
  local cut = text:sub(1, max)
  local i = #cut
  while i > 0 and cut:byte(i) >= 128 and cut:byte(i) < 192 do i = i - 1 end
  local lead = i > 0 and cut:byte(i) or 0
  local need = lead >= 240 and 4 or lead >= 224 and 3 or lead >= 192 and 2 or 1
  if #cut - i + 1 < need then cut = cut:sub(1, i - 1) end
  return cut
end

local function Fail(err)
  errors = errors + 1
  local b = DB()
  if b then b.err = { msg = (Str(err) or "erro sem mensagem"):sub(1, 300), at = time(), addon = VERSION } end
  if errors >= 3 then off = true end
end

local function Safe(fn, ...)
  if off then return end
  local ok, err = pcall(fn, ...)
  if not ok then Fail(err) end
end

--- A guilda deste personagem; troca de guilda apaga os dados da anterior.
local function Guild()
  if not (IsInGuild and IsInGuild()) then return nil end
  local name = Str((GetGuildInfo("player")))
  if not name or name == "" then return nil end
  local b = DB()
  if not b then return nil end
  if b.g ~= name then
    ForjaDeOuroDB.banco = { v = 1, g = name }
    b = ForjaDeOuroDB.banco
  end
  b.w = Str((UnitName("player"))) or b.w
  return b
end

local function ReadMoney()
  local b = Guild()
  local money = b and GetGuildBankMoney and Num(GetGuildBankMoney())
  if money then b.money, b.moneyAt = math.floor(money), time() end
end

--- Itens da aba aberta no banco, somados por item.
local function ReadTab()
  local b = Guild()
  if not b or not GetCurrentGuildBankTab or not GetGuildBankItemLink or not GetGuildBankItemInfo or not GetGuildBankTabInfo then return end
  local tab = Num(GetCurrentGuildBankTab())
  if not tab or tab < 1 or tab > MAX_TABS then return end
  local name, _, viewable = GetGuildBankTabInfo(tab)
  if Secret(viewable) or not viewable then return end
  -- Itens somados por item, com o nome curto que o jogo mostra (o site só conhece os itens de profissão)
  local count, names, order = {}, {}, {}
  for slot = 1, MAX_SLOTS do
    local link = Str(GetGuildBankItemLink(tab, slot))
    local item = link and tonumber(link:match("item:(%d+)"))
    if item then
      local _, qty = GetGuildBankItemInfo(tab, slot)
      qty = Num(qty) or 1
      if not count[item] then
        order[#order + 1] = item
        names[item] = Field(link:match("|h%[(.-)%]|h"), MAX_NAME)
      end
      count[item] = (count[item] or 0) + qty
    end
  end
  local parts = {}
  for _, item in ipairs(order) do parts[#parts + 1] = item .. ":" .. math.floor(count[item]) .. ":" .. names[item] end
  b.tabs = b.tabs or {}
  b.tabs[tab] = time() .. ";" .. Field(name) .. ";" .. table.concat(parts, ",")
end

-- Horas atrás a partir do que o registro do jogo informa (anos, meses, dias e horas)
local function HoursAgo(y, m, d, h)
  return (Num(y) or 0) * 8760 + (Num(m) or 0) * 720 + (Num(d) or 0) * 24 + (Num(h) or 0)
end

--- Registros que a janela do banco carregou: o de itens da aba aberta e o do ouro.
local function ReadLog()
  local b = Guild()
  if not b then return end
  local now = time()
  local tab = GetCurrentGuildBankTab and Num(GetCurrentGuildBankTab())
  if tab and tab >= 1 and tab <= MAX_TABS and GetNumGuildBankTransactions and GetGuildBankTransaction then
    local n = Num(GetNumGuildBankTransactions(tab)) or 0
    if n > 0 then
      local lines = {}
      for i = n, math.max(1, n - MAX_LOG + 1), -1 do -- (do mais novo para o mais velho)
        local kind, who, link, qty, _, _, y, m, d, h = GetGuildBankTransaction(tab, i)
        local item = Str(link) and tonumber(Str(link):match("item:(%d+)")) or ""
        lines[#lines + 1] = table.concat({ Field(kind), Field(who), item, math.floor(Num(qty) or 0), HoursAgo(y, m, d, h) }, ",")
      end
      b.log = b.log or {}
      b.log[tab] = now .. ";" .. table.concat(lines, ";")
    end
  end
  if GetNumGuildBankMoneyTransactions and GetGuildBankMoneyTransaction then
    local n = Num(GetNumGuildBankMoneyTransactions()) or 0
    if n > 0 then
      local lines = {}
      for i = n, math.max(1, n - MAX_LOG + 1), -1 do
        local kind, who, amount, y, m, d, h = GetGuildBankMoneyTransaction(i)
        lines[#lines + 1] = table.concat({ Field(kind), Field(who), math.floor(Num(amount) or 0), HoursAgo(y, m, d, h) }, ",")
      end
      b.logMoney = now .. ";" .. table.concat(lines, ";")
    end
  end
end

local pending = false
--- O jogo manda várias atualizações seguidas ao trocar de aba: lê uma vez, um instante depois.
local function Soon(fn)
  if pending then return end
  pending = true
  local run = function()
    pending = false
    if open and not Busy() then Safe(fn) end
  end
  if C_Timer and C_Timer.After then C_Timer.After(0.3, run) else run() end
end

local function IsBank(kind)
  return Enum and Enum.PlayerInteractionType and kind ~= nil and not Secret(kind) and kind == Enum.PlayerInteractionType.GuildBanker
end

local function OnEvent(_, event, a)
  if event == "GUILDBANKFRAME_OPENED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" and IsBank(a)) then
    open = true
    if not Busy() then ReadMoney() end
    Soon(ReadTab)
  elseif event == "GUILDBANKFRAME_CLOSED" or (event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" and IsBank(a)) then
    open = false
  elseif not open or Busy() then
    return
  elseif event == "GUILDBANKBAGSLOTS_CHANGED" then
    Soon(ReadTab)
  elseif event == "GUILDBANK_UPDATE_MONEY" then
    ReadMoney()
  elseif event == "GUILDBANKLOG_UPDATE" then
    ReadLog()
  end
end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(self, event, ...) Safe(OnEvent, self, event, ...) end)
for _, event in ipairs({ "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
  "GUILDBANKBAGSLOTS_CHANGED", "GUILDBANK_UPDATE_MONEY", "GUILDBANKLOG_UPDATE" }) do
  pcall(frame.RegisterEvent, frame, event) -- (evento que não existe neste cliente fica de fora)
end

--- Linhas do /forja sobre o banco.
function ns.BankReport()
  local b = type(ForjaDeOuroDB) == "table" and ForjaDeOuroDB.banco
  if type(b) ~= "table" or not b.g then return {} end
  local n = 0
  for _ in pairs(b.tabs or {}) do n = n + 1 end
  local line = ("Banco da guilda %s: %d aba%s lida%s"):format(b.g, n, n == 1 and "" or "s", n == 1 and "" or "s")
  if b.moneyAt and ns.Dur then line = line .. ", ouro lido há " .. ns.Dur(math.max(60, time() - b.moneyAt)) end
  local lines = { line .. ". Abra as abas no banco para eu ler; o site recebe quando você sai do jogo." }
  if off then lines[#lines + 1] = "Banco: leitura desligada nesta sessão depois de 3 erros (/reload tenta de novo)." end
  return lines
end
