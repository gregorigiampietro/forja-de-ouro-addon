# Forja de Ouro (addon)

Addon do **World of Warcraft: Forever** que guarda as recargas de profissão para o site Forja de Ouro:
o **Salt Shaker** (Couraria), as **transmutações** (Alquimia) e a **Mooncloth** (Alfaiataria).

- **Não faz nada em combate.** Em luta, em chefe, em chave ou em PvP o addon não pergunta nada ao jogo.
- **Lê só quando precisa:** ao entrar no jogo, logo depois de você usar um item ou uma receita com recarga, ao sair
  da luta (se ficou leitura pendente) e ao sair do jogo.
- **Não envia nada para a internet.** Ele só grava as recargas no arquivo de dados do próprio jogo (SavedVariables),
  ao sair ou no `/reload`.
- **Nunca mostra erro no meio do jogo.** Se algo der errado, ele guarda o erro, avisa uma vez no chat e segue quieto.

## Instalar e manter atualizado (WowUp)

1. Abra o [WowUp](https://wowup.io) e escolha **World of Warcraft: Forever** no topo.
2. Vá em **Obter addons** (Get Addons) e clique em **Instalar pelo endereço** (Install from URL).
3. Cole `https://github.com/gregorigiampietro/forja-de-ouro-addon` e confirme.

Pronto: o WowUp avisa e instala as versões novas sozinho, como faz com os outros addons.

### Sem o WowUp

Baixe o arquivo `ForjaDeOuro-<versão>-forever.zip` da [última versão](https://github.com/gregorigiampietro/forja-de-ouro-addon/releases/latest)
e descompacte em `World of Warcraft/_forever_/Interface/AddOns/`. Para atualizar, repita.

## Ligar no jogo

Na tela de personagens, abra **AddOns**, escolha **Todos os personagens** e marque **Forja de Ouro**.
O addon só guarda o que o jogo diz do personagem que está jogando, então ligue em todos os que têm profissão.

## Comando

`/forja` mostra o que o addon leu do personagem: as recargas correndo, quando foi a última leitura e, se houver,
o último erro.

## Para quem mexe no código

- `ForjaDeOuro/Recargas.lua` é gerado a partir do catálogo do site (não edite à mão).
- `luajit tests/run.lua` roda os testes com a API do jogo simulada, inclusive os valores "secretos" que o cliente
  do Forever devolve em luta e em masmorra.
- Cada versão é um release com o zip e o `release.json` (`"flavor": "forever"`), que o WowUp lê para saber que o
  pacote é do Forever.
