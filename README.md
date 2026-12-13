# Forja de Ouro (addon)

Addon do **World of Warcraft: Forever** que guarda as recargas de profissão para o site Forja de Ouro:
o **Salt Shaker** (Couraria), as **transmutações** (Alquimia) e a **Mooncloth** (Alfaiataria). Desde a 1.2.0 ele
também registra os **seus leilões** e as **cartas da casa de leilões** (veja "Leilões e cartas" abaixo).

- **Não faz nada em combate.** Em luta, em chefe, em chave ou em PvP o addon não pergunta nada ao jogo.
- **Lê só quando precisa:** as recargas, ao entrar no jogo, logo depois de você usar um item ou uma receita com
  recarga, ao sair da luta (se ficou leitura pendente) e ao sair do jogo; os leilões, com o leilão aberto; as
  cartas, com o correio aberto.
- **Só lê.** Não anuncia, não cancela, não compra, não abre nem coleta carta.
- **Não envia nada para a internet.** Ele só grava no arquivo de dados do próprio jogo (SavedVariables), ao sair
  ou no `/reload`.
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

## Comandos

- `/forja` mostra o que o addon leu do personagem: as recargas correndo, quando foi a última leitura, os leilões
  ativos, as cartas registradas e, se houver, o último erro.
- `/forja leiloes off` desliga o registro de leilões e cartas (vale para a conta toda); `/forja leiloes on` liga de
  novo.
- `/forja leiloes apagar` limpa do arquivo os leilões e as cartas já registrados.

## Leilões e cartas

Serve para conferir as "vendas por dia" que o site calcula, comparando com o que o jogo mostrou a você. O addon
anota, para cada leilão seu, o item, a quantidade, o preço, quando apareceu na sua lista e quando saiu dela; e, para
cada carta da casa de leilões, se foi venda, venda pendente, item expirado ou cancelado, com o item, a quantidade e
os valores da fatura. Ele **não guarda o nome de quem comprou**, não lê as outras cartas e não lê o texto de
nenhuma.

- O único pedido que ele faz ao jogo é a lista dos seus leilões, ao abrir o leilão e depois de você anunciar. O
  correio ele só lê quando você abre a caixa, sem marcar carta como lida.
- Fica tudo no arquivo do addon, com teto de 500 leilões e 400 cartas por conta: os mais antigos saem sozinhos, e
  o que tem mais de 30 dias (leilão) ou 45 dias (carta) também.
- Se esta parte der erro, só ela para: as recargas continuam.

## Como as recargas chegam ao site

O addon não fala com a internet: ele só grava o arquivo `ForjaDeOuro.lua` na pasta do jogo. Quem leva esse arquivo
ao site é um roteiro à parte, opcional, que você instala no seu PC com Windows:

1. No site, abra **Configurações** e ache **Enviar do PC**.
2. Baixe o `ForjaEnviar.ps1`, gere o código de envio e cole no PowerShell o comando que o site mostra.

O roteiro lê só o `ForjaDeOuro.lua`, envia só para o site e só quando o jogo grava (ao sair ou no `/reload`). Ele não
baixa nem executa nada e não pede administrador; é um texto curto, dá para abrir no Bloco de Notas e ler. O que vai
no arquivo: o identificador e o primeiro nome de cada personagem, as recargas correndo, se o personagem tem o item
de recarga e, desde a 1.2.0, os leilões e as cartas registrados. O roteiro envia o arquivo inteiro; o site lê só as
recargas e não guarda o resto. Quem preferir que os leilões nem saiam do PC usa `/forja leiloes off` e
`/forja leiloes apagar`. Sem o roteiro o site continua funcionando: você marca as recargas em "Usei agora".

Para tirar: `powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\ForjaDeOuro\ForjaEnviar.ps1" -Desinstalar`.

## Para quem mexe no código

- `ForjaDeOuro/Recargas.lua` é gerado a partir do catálogo do site (não edite à mão).
- `ForjaDeOuro/Leiloes.lua` é a parte dos leilões e das cartas; o formato do que ela grava está no começo do
  arquivo.
- `luajit tests/run.lua` roda os testes com a API do jogo simulada, inclusive os valores "secretos" que o cliente
  do Forever devolve em luta e em masmorra.
- `luajit tests/pior-caso.lua` escreve o maior arquivo que o addon consegue gravar; o site confere que ele cabe no
  limite do "Enviar do PC".
- Cada versão é um release com o zip e o `release.json` (`"flavor": "forever"`), que o WowUp lê para saber que o
  pacote é do Forever.
