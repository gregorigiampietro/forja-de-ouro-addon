-- Testes do addon ForjaDeOuro com a API do jogo simulada (tests/wow.lua).
-- Uso (da pasta do addon): luajit tests/run.lua
local here = arg[0]:gsub("[^/]+$", "")
package.path = here .. "?.lua;" .. package.path
local W = require("wow")
-- (FORJA_ADDON_DIR: roda os mesmos testes contra outra cópia do addon, por exemplo a versão anterior)
local ADDON_DIR = os.getenv("FORJA_ADDON_DIR") or (here .. "../ForjaDeOuro")

local SALT_ITEM, SALT_SPELL = 15846, 19566
local ARCANITE = 17187
local H = 3600

local passed, failed = 0, 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("  ok    " .. name)
  else
    failed = failed + 1
    print("  FALHA " .. name .. "\n        " .. tostring(err))
  end
end
local function eq(got, want, what)
  if got ~= want then error(("%s: esperava %s, veio %s"):format(what or "valor", tostring(want), tostring(got)), 2) end
end
local function near(got, want, what)
  if type(got) ~= "number" or math.abs(got - want) > 1 then
    error(("%s: esperava ~%s, veio %s"):format(what or "valor", tostring(want), tostring(got)), 2)
  end
end
local function truthy(v, what) if not v then error((what or "condição") .. ": falsa", 2) end end
local function has(list, needle, what)
  for _, l in ipairs(list) do if l:find(needle, 1, true) then return end end
  error(("%s: nenhuma linha com %q em:\n%s"):format(what or "saída", needle, table.concat(list, "\n")), 2)
end

--- Mundo com o addon carregado e a primeira leitura do login já feita.
local function loggedIn(opts)
  local w = W.new(opts)
  w.bag[SALT_ITEM] = 1
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  return w
end

print("ForjaDeOuro")

test("o login lê o Salt Shaker e grava a versão do addon", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = { 900, 71 * H } -- usado 100 s atrás
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  eq(w.cooldownCalls(), 0, "leitura antes dos 3 s")
  w.advance(3.1)
  local c = w.char()
  truthy(c, "personagem gravado")
  eq(c.items[SALT_ITEM].has, true, "tem o Salt Shaker")
  near(c.items[SALT_ITEM].ready, w.now() + 71 * H - 103, "pronto em")
  eq(c.items[SALT_ITEM].seen, w.now(), "visto agora")
  eq(c.addon, "1.1.0", "versão no personagem")
  eq(w.db().addon, "1.1.0", "versão no arquivo")
  eq(w.db().version, 2, "formato")
  eq(c.name, "Tião", "nome")
end)

test("em luta não pergunta nada ao jogo, nem com eventos de recarga a todo instante", function()
  local w = loggedIn()
  local before = w.cooldownCalls()
  w.combat = true
  w.fire("PLAYER_REGEN_DISABLED")
  for i = 1, 500 do
    w.fire("SPELL_UPDATE_COOLDOWN")
    w.fire("BAG_UPDATE_COOLDOWN")
    w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-" .. i, i % 2 == 0 and SALT_SPELL or w.SECRET)
    w.fire("UNIT_AURA", "player")
    w.advance(0.5)
  end
  w.advance(30)
  eq(w.cooldownCalls(), before, "chamadas de recarga em luta")
  eq(#w.timers, 0, "temporizadores pendentes")
end)

test("o addon não ouve os eventos de recarga (eram a fonte dos erros em luta)", function()
  local w = loggedIn()
  for _, f in ipairs(w.frames) do
    eq(f.events.SPELL_UPDATE_COOLDOWN, nil, "SPELL_UPDATE_COOLDOWN")
    eq(f.events.BAG_UPDATE_COOLDOWN, nil, "BAG_UPDATE_COOLDOWN")
  end
end)

test("leitura que cai na luta fica para depois e acontece ao sair dela", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = { 990, 71 * H }
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", false, true) -- /reload no meio da luta
  w.combat = true
  w.fire("PLAYER_REGEN_DISABLED")
  w.advance(20)
  eq(w.cooldownCalls(), 0, "chamadas em luta")
  eq(w.char(), nil, "nada gravado em luta")
  w.combat = false
  w.fire("PLAYER_REGEN_ENABLED")
  w.advance(2.1)
  truthy(w.char() and w.char().items[SALT_ITEM], "lido depois da luta")
  near(w.char().items[SALT_ITEM].ready, w.now() + 71 * H - 32.1, "pronto em")
end)

test("restrição do jogo (chefe) segura a leitura mesmo sem InCombatLockdown", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.restriction[w.env.Enum.AddOnRestrictionType.Encounter] = true
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(5)
  eq(w.cooldownCalls(), 0, "chamadas sob restrição")
  w.restriction = {}
  w.fire("ADDON_RESTRICTION_STATE_CHANGED", 3, 0)
  w.advance(2.1)
  truthy(w.char(), "lido quando a restrição acabou")
end)

test("usar o Salt Shaker grava a recarga um segundo depois", function()
  local w = loggedIn()
  eq(w.char().items[SALT_ITEM].ready, 0, "pronto antes de usar")
  w.itemCd[SALT_ITEM] = { w.clock, 71 * H }
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", SALT_SPELL)
  w.advance(1.1)
  near(w.char().items[SALT_ITEM].ready, w.now() + 71 * H - 1.1, "pronto em")
end)

test("lançar um feitiço comum não lê nada", function()
  local w = loggedIn()
  local before = w.cooldownCalls()
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-2", 133) -- Fireball
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "target", "Cast-3", SALT_SPELL) -- de outra unidade
  w.advance(5)
  eq(w.cooldownCalls(), before, "chamadas")
end)

test("feitiço secreto no lançamento é ignorado sem erro", function()
  local w = loggedIn()
  local before = w.cooldownCalls()
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-4", w.SECRET)
  w.advance(5)
  eq(w.cooldownCalls(), before, "chamadas")
end)

test("transmutação grava a recarga da receita", function()
  local w = loggedIn()
  w.spellCd[ARCANITE] = { w.clock, 47 * H }
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-5", ARCANITE)
  w.advance(1.1)
  near(w.char().spells[ARCANITE], w.now() + 47 * H - 1.1, "Arcanite pronta em")
end)

test("resposta secreta fora da luta (masmorra) não apaga a leitura anterior", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = { 1000, 71 * H }
  w.spellCd[ARCANITE] = { 1000, 47 * H }
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  local salt, arcanite, seen = w.char().items[SALT_ITEM].ready, w.char().spells[ARCANITE], w.char().items[SALT_ITEM].seen
  w.itemCd[SALT_ITEM] = "secret"
  w.spellSecret[SALT_SPELL] = true
  for _, spell in ipairs(w.env.ForjaDeOuro_Recargas.spells) do w.spellSecret[spell] = true end
  local spellCalls = w.calls.GetSpellCooldown
  w.fire("PLAYER_ENTERING_WORLD", false, false)
  w.advance(3.1)
  eq(w.char().items[SALT_ITEM].ready, salt, "Salt Shaker mantido")
  eq(w.char().items[SALT_ITEM].seen, seen, "hora da leitura mantida")
  eq(w.char().spells[ARCANITE], arcanite, "Arcanite mantida")
  eq(w.calls.GetSpellCooldown, spellCalls, "não pergunta a recarga que o jogo diz que é secreta")
  -- Saiu da masmorra: a leitura pendente acontece
  w.itemCd[SALT_ITEM] = { 1000, 71 * H }
  w.spellSecret = {}
  w.fire("PLAYER_REGEN_ENABLED")
  w.advance(2.1)
  eq(w.char().items[SALT_ITEM].seen, w.now(), "lido de novo")
end)

test("receita sem resposta do jogo não deixa leitura pendente para sempre", function()
  local w = W.new()
  for _, spell in ipairs({ 11479, 11480, 17187, 17559, 17560, 17561, 17562, 17563, 17564, 17565, 17566, 18560, 22430, 25146, 1317279 }) do
    w.spellCd[spell] = "nil"
  end
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  local before = w.cooldownCalls()
  w.fire("PLAYER_REGEN_ENABLED")
  w.advance(5)
  eq(w.cooldownCalls(), before, "nova leitura sem motivo")
end)

test("erro inesperado fica guardado, avisa uma vez e três desligam a leitura", function()
  local w = loggedIn()
  w.env.UnitGUID = function() error("falha inesperada") end
  for _ = 1, 3 do
    w.fire("PLAYER_ENTERING_WORLD", false, false)
    w.advance(3.1)
  end
  local erro = w.db().erro
  truthy(erro and erro.msg:find("falha inesperada", 1, true), "erro guardado")
  eq(erro.addon, "1.1.0", "versão no erro")
  local warnings = 0
  for _, l in ipairs(w.printed) do if l:find("não consegui ler", 1, true) then warnings = warnings + 1 end end
  eq(warnings, 1, "avisos no chat")
  eq(next(w.frames[1].events), nil, "eventos das recargas depois de desligar")
end)

test("/forja continua respondendo depois de a leitura ser desligada por três erros", function()
  local w = loggedIn()
  local guid = w.env.UnitGUID
  w.env.UnitGUID = function() error("falha inesperada") end
  for _ = 1, 3 do
    w.fire("PLAYER_ENTERING_WORLD", false, false)
    w.advance(3.1)
  end
  w.env.UnitGUID = guid
  w.printed = {}
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Leitura desligada nesta sessão depois de 3 erros", "/forja diz que desligou")
  has(w.printed, "Último erro", "/forja mostra o erro")
  -- E um erro dentro do próprio /forja fica guardado, sem a janela de erro do jogo
  w.env.UnitGUID = function() error("falha no relatório") end
  w.printed = {}
  w.env.SlashCmdList.FORJADEOURO("")
  truthy(w.db().erro.msg:find("falha no relatório", 1, true), "erro do /forja guardado")
end)

test("relógio do PC reiniciado (GetTime estourado) não vira recarga de 1193 h", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = { 1000 + 2 ^ 32 / 1000 - 100, 71 * H }
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  near(w.char().items[SALT_ITEM].ready, w.now() + 71 * H - 103.1, "pronto em")
end)

test("sair do jogo em luta não lê; fora da luta lê na hora", function()
  local w = loggedIn()
  w.itemCd[SALT_ITEM] = { w.clock, 71 * H }
  w.combat = true
  local before = w.cooldownCalls()
  w.fire("PLAYER_LOGOUT")
  eq(w.cooldownCalls(), before, "chamadas ao sair em luta")
  w.combat = false
  w.fire("PLAYER_LOGOUT")
  near(w.char().items[SALT_ITEM].ready, w.now() + 71 * H, "lido ao sair")
end)

--- Mundo logado em que o Salt Shaker acabou de ser usado e a recarga foi lida.
local function saltUsed()
  local w = loggedIn()
  w.itemCd[SALT_ITEM] = { w.clock, 71 * H }
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", SALT_SPELL)
  w.advance(1.1)
  return w, w.char().items[SALT_ITEM].ready, w.char().items[SALT_ITEM].seen
end

-- 09/12: o site mostrou o Salt Shaker livre com a recarga correndo. A 1.1.0 lia "o jogo não
-- respondeu" como "pronto" e apagava, na saída do jogo, a recarga lida no uso.
test("jogo sem resposta ao sair não vira pronto: fica a recarga lida no uso", function()
  local w, ready, seen = saltUsed()
  w.advance(600)
  w.itemCd[SALT_ITEM] = "nil"
  w.spellCd[SALT_SPELL] = "nil"
  w.fire("PLAYER_LOGOUT")
  eq(w.char().items[SALT_ITEM].ready, ready, "recarga mantida")
  eq(w.char().items[SALT_ITEM].seen, seen, "hora da leitura mantida")
end)

test("jogo sem resposta não afirma que o item está pronto (a hora da leitura não anda)", function()
  local w = loggedIn()
  local seen = w.char().items[SALT_ITEM].seen
  w.advance(600)
  w.itemCd[SALT_ITEM] = "nil"
  w.spellCd[SALT_SPELL] = "nil"
  w.fire("PLAYER_LOGOUT")
  eq(w.char().items[SALT_ITEM].ready, 0, "pronto, como na última resposta")
  eq(w.char().items[SALT_ITEM].seen, seen, "hora da leitura mantida")
end)

test("item sem resposta do jogo não deixa leitura pendente para sempre", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = "nil"
  w.spellCd[SALT_SPELL] = "nil"
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  eq(w.char().items[SALT_ITEM].has, true, "tem o item")
  eq(w.char().items[SALT_ITEM].ready, nil, "nada afirmado sem resposta")
  local before = w.cooldownCalls()
  w.fire("PLAYER_REGEN_ENABLED")
  w.advance(5)
  eq(w.cooldownCalls(), before, "nova leitura sem motivo")
end)

test("resposta de pronto não apaga a recarga que ainda corre (ela não acaba antes da hora)", function()
  local w, ready, seen = saltUsed()
  w.advance(600)
  w.itemCd[SALT_ITEM] = nil -- o jogo passa a responder 0, 0
  w.fire("PLAYER_LOGOUT")
  eq(w.char().items[SALT_ITEM].ready, ready, "recarga mantida")
  eq(w.char().items[SALT_ITEM].seen, seen, "hora da leitura mantida")
end)

test("recarga guardada que já venceu aceita a resposta de pronto", function()
  local guid = "Player-6925-004CCFF5"
  local saved = { version = 2, chars = { [guid] = { name = "Tião", at = 1795990000, spells = {}, items = { [SALT_ITEM] = { has = true, seen = 1795990000, ready = 1795999000 } } } } }
  local w = W.new({ saved = saved })
  w.bag[SALT_ITEM] = 1
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  eq(w.char().items[SALT_ITEM].ready, 0, "pronto")
  eq(w.char().items[SALT_ITEM].seen, w.now(), "visto agora")
end)

test("recarga que começou antes de o PC ligar, com início negativo, não vira pronto", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = { -50000, 71 * H }
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  near(w.char().items[SALT_ITEM].ready, w.now() + 71 * H - 51003.1, "pronto em")
end)

test("o feitiço do item responde quando a pergunta do item vem vazia ou zerada", function()
  for _, item in ipairs({ "nil", "zero" }) do
    local w = W.new()
    w.bag[SALT_ITEM] = 1
    w.itemCd[SALT_ITEM] = item == "nil" and "nil" or nil
    w.spellCd[SALT_SPELL] = { 900, 71 * H }
    w.load(ADDON_DIR)
    w.fire("PLAYER_ENTERING_WORLD", true, false)
    w.advance(3.1)
    near(w.char().items[SALT_ITEM].ready, w.now() + 71 * H - 103.1, "pronto em (item " .. item .. ")")
  end
end)

test("guarda o que o jogo respondeu na entrada, no uso e na saída", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = { 900, 71 * H }
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", SALT_SPELL)
  w.advance(1.1)
  w.itemCd[SALT_ITEM] = "nil"
  w.spellCd[SALT_SPELL] = "secret"
  w.fire("PLAYER_LOGOUT")
  local raw = w.char().items[SALT_ITEM].raw
  truthy(type(raw) == "table", "respostas guardadas")
  truthy(raw.entrada and raw.entrada:find("item=900.0/255600.0 feitico=0.0/0.0 agora=1003.0", 1, true), "entrada: " .. tostring(raw.entrada))
  truthy(raw.uso and raw.uso:find("item=900.0/255600.0", 1, true), "uso: " .. tostring(raw.uso))
  truthy(raw.saida and raw.saida:find("item=nil/nil feitico=secreto/secreto", 1, true), "saída: " .. tostring(raw.saida))
end)

test("/forja em luta mostra a última leitura sem perguntar recargas ao jogo", function()
  local w = W.new()
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = { 1000, 71 * H }
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  w.combat = true
  local before = w.cooldownCalls()
  w.env.SlashCmdList.FORJADEOURO("")
  eq(w.cooldownCalls(), before, "chamadas")
  has(w.printed, "em luta", "aviso de luta")
  has(w.printed, "Item 15846: pronto em 2 d 22 h", "Salt Shaker")
end)

test("/forja fora da luta lê e lista as recargas", function()
  local w = loggedIn()
  w.itemCd[SALT_ITEM] = { w.clock, 71 * H }
  w.spellCd[ARCANITE] = { w.clock, 47 * H }
  w.env.SlashCmdList.FORJADEOURO("")
  has(w.printed, "Forja de Ouro|r 1.1.0", "versão")
  has(w.printed, "Item 15846: pronto em 2 d 23 h", "Salt Shaker")
  has(w.printed, "Feitiço 17187: pronto em 1 d 23 h", "Arcanite")
  has(w.printed, "/reload", "como o site recebe")
end)

test("cliente sem a API de segredos nem de restrições também funciona", function()
  local w = W.new()
  w.env.issecretvalue, w.env.issecrettable, w.env.C_Secrets, w.env.C_RestrictedActions, w.env.Enum = nil, nil, nil, nil, nil
  w.bag[SALT_ITEM] = 1
  w.itemCd[SALT_ITEM] = { 1000, 71 * H }
  w.load(ADDON_DIR)
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  near(w.char().items[SALT_ITEM].ready, w.now() + 71 * H - 3.1, "pronto em")
end)

test("arquivo da versão anterior continua valendo", function()
  local saved = {
    version = 1,
    chars = {
      ["Player-6925-004CCFF5"] = { name = "Tião", at = 1796318178, spells = {}, items = { [SALT_ITEM] = { has = true, seen = 1796318114, ready = 1796568807 } } },
      ["Player-6925-05D78E9A"] = { name = "Tião", at = 1796409903, spells = {}, items = {} },
    },
  }
  local w = W.new({ saved = saved })
  w.load(ADDON_DIR)
  eq(w.db().version, 2, "formato atualizado")
  eq(w.db().chars["Player-6925-05D78E9A"].at, 1796409903, "outro personagem preservado")
  w.combat = true -- entrou em luta: a leitura antiga fica
  w.fire("PLAYER_ENTERING_WORLD", true, false)
  w.advance(3.1)
  eq(w.char().items[SALT_ITEM].ready, 1796568807, "Salt Shaker antigo mantido")
end)

-- Leilões e cartas (addon 1.2.0)
assert(loadfile(here .. "leiloes.lua"))({ W = W, ADDON_DIR = ADDON_DIR, test = test, eq = eq, near = near, truthy = truthy, has = has })

-- Banco da guilda (addon 1.3.0)
assert(loadfile(here .. "banco.lua"))({ W = W, ADDON_DIR = ADDON_DIR, test = test, eq = eq, near = near, truthy = truthy, has = has })

-- Janela da guilda (addon 1.3.0)
assert(loadfile(here .. "guilda.lua"))({ W = W, ADDON_DIR = ADDON_DIR, test = test, eq = eq, near = near, truthy = truthy, has = has })

-- Repasse entre os addons da guilda (addon 1.4.0)
assert(loadfile(here .. "repasse.lua"))({ W = W, ADDON_DIR = ADDON_DIR, test = test, eq = eq, near = near, truthy = truthy, has = has })

print(("%d ok, %d com falha"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
