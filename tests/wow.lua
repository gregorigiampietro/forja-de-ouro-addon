-- Simulação mínima da API do WoW (cliente do Forever) para testar o addon fora do jogo.
-- O que importa imitar:
--   - valores "secretos": para o type() são números, mas comparar, fazer conta ou formatar dá erro;
--   - luta (InCombatLockdown) e restrições do jogo para addons;
--   - eventos só chegam a quem os registrou (e os de unidade, só da unidade pedida);
--   - C_Timer.After e o relógio (GetTime e time andam juntos);
--   - um erro que escapa do addon vira erro do teste (no jogo, seria a janela de erro de Lua).
local W = {}

local function boom() error("valor secreto usado", 2) end
local SECRET_MT = {
  __index = boom, __newindex = boom, __call = boom, __concat = boom, __len = boom, __unm = boom,
  __add = boom, __sub = boom, __mul = boom, __div = boom, __mod = boom, __pow = boom,
  __lt = boom, __le = boom, __eq = boom,
}

local COOLDOWN_APIS = { "GetItemCooldown", "GetSpellCooldown", "ShouldSpellCooldownBeSecret", "GetItemCount" }

function W.new(opts)
  opts = opts or {}
  local w = {
    clock = 1000.0, epoch = 1796000000,
    combat = false, restriction = {},
    timers = {}, calls = {}, printed = {}, frames = {},
    guid = "Player-6925-004CCFF5", name = "Tião", version = "1.1.0",
    itemCd = {}, spellCd = {}, spellSecret = {}, bag = {},
    saved = opts.saved,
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

  env.Enum = { AddOnRestrictionType = { Combat = 0, Chat = 1, Map = 2, Encounter = 3, ChallengeMode = 4, PvPMatch = 5 } }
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

  env.CreateFrame = function()
    local f = { events = {}, units = {} }
    function f:RegisterEvent(event) self.events[event] = true end
    function f:RegisterUnitEvent(event, ...) self.events[event] = true self.units[event] = { ... } end
    function f:UnregisterEvent(event) self.events[event] = nil self.units[event] = nil end
    function f:UnregisterAllEvents() self.events, self.units = {}, {} end
    function f:SetScript(_, fn) self.script = fn end
    w.frames[#w.frames + 1] = f
    return f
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

  --- Chamadas de recarga feitas ao jogo (as que não podem acontecer em luta).
  function w.cooldownCalls()
    local n = 0
    for _, name in ipairs(COOLDOWN_APIS) do n = n + (w.calls[name] or 0) end
    return n
  end

  function w.now() return env.time() end
  function w.db() return env.ForjaDeOuroDB end
  function w.char() return env.ForjaDeOuroDB and env.ForjaDeOuroDB.chars and env.ForjaDeOuroDB.chars[w.guid] end

  --- Carrega o addon como o jogo: os arquivos do .toc, o SavedVariables e o ADDON_LOADED.
  function w.load(dir)
    for _, file in ipairs({ "Recargas.lua", "ForjaDeOuro.lua" }) do
      local chunk = assert(loadfile(dir .. "/" .. file))
      setfenv(chunk, env)
      chunk("ForjaDeOuro", {})
    end
    env.ForjaDeOuroDB = w.saved
    w.fire("ADDON_LOADED", "ForjaDeOuro")
    return w
  end

  return w
end

return W
