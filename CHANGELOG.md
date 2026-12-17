# Versões

## 1.4.1 (17/12/2026)

- Novo: aviso de versão nova. Os dados da guilda que o site grava (e que os addons repassam) dizem qual é a versão mais
  nova do addon. Se a sua está atrás, o addon avisa uma vez por sessão no chat, fora de luta, e o `/forja` diz como
  atualizar pelo WowUp.

## 1.4.0 (17/12/2026)

- Correção: a janela da guilda não achava ninguém online. No Forever, o roster traz o nome completo com espaço
  ("Tião Grandão"), e a 1.3.0 procurava "Tião-Grandão". O Sussurrar também usava esse nome errado. Agora os dois usam o
  nome como o jogo mostra.
- Correção: as encomendas "para você" dependiam só do primeiro nome; agora o addon reconhece o seu personagem pelo
  GUID (o mesmo id do site).
- Novo: botão Convidar na janela da guilda, para quem está online.
- Novo: repasse entre os addons da guilda. Quem tem os dados do site os repassa, pelo canal da guilda, ao addon de quem
  não tem (mensagens de addon, que ninguém vê no chat). Só aceita dados da sua guilda e mais novos que os seus; nada em
  luta. `/forja repasse off` desliga; o `/forja` mostra a situação.

## 1.3.0 (16/12/2026)

- Novo: janela da guilda, com `/forja guilda`. Mostra os dados da guilda que o site Forja de Ouro grava na pasta
  `ForjaDeOuro_Guilda`: quem tem cada profissão e quem sabe cada receita (busca pelo nome), os membros com quem
  está online primeiro, as encomendas abertas (as suas primeiro) e os próximos eventos com os inscritos.
- O botão Sussurrar abre o chat com `/w` para a pessoa (você escreve e envia). Quem está offline fica sem o botão.
- A janela não abre em luta e só pergunta ao jogo o roster da guilda, ao abrir. Um erro nela não afeta as recargas
  nem os leilões.
- Novo: banco da guilda. Com o banco aberto, o addon anota o ouro, os itens de cada aba que você abre (somados por
  item, com o nome curto) e os registros que a janela do banco mostra. Só lê o que o jogo já mostrou a você: não pede
  nada ao banco, não move item e pula as abas que o seu posto não pode ver. O site recebe junto com as recargas e mostra
  na página Banco da guilda.
- O `/forja` passa a dizer de quando são os dados da guilda e quantas abas do banco foram lidas, se houver.
- A busca da janela espera você parar de digitar, e a janela fecha sozinha se você entrar em luta.

## 1.2.0 (12/12/2026)

- Novo: registra os seus leilões e as cartas da casa de leilões (vendido, venda pendente, expirado e cancelado),
  para conferir as "vendas por dia" que o site calcula contra o que o jogo mostrou a você. Só registra: não
  anuncia, não cancela, não compra, não abre nem coleta carta, e não guarda o nome de quem comprou.
- O único pedido que ele faz ao jogo é a lista dos seus leilões: ao abrir o leilão e depois de você anunciar, só
  com o leilão aberto e com o sistema do leilão livre. O correio é lido só com a caixa aberta.
- Nada em luta nem sob as restrições do jogo, como nas recargas. Um erro nesta parte fica guardado e, depois de
  três na mesma sessão, desliga só ela: as recargas continuam.
- O `/forja` passa a mostrar os leilões ativos e as cartas registradas. `/forja leiloes off` desliga o registro,
  `/forja leiloes on` liga e `/forja leiloes apagar` limpa o que foi registrado.
- O registro fica no arquivo do addon, com teto de 500 leilões e 400 cartas por conta (os mais antigos saem).
  Para quem usa o "Enviar do PC": o roteiro envia o arquivo inteiro, então os leilões e as cartas vão junto; o site
  lê só as recargas e não guarda o resto.
- Corrige o `/forja`, que não respondia nada depois de a leitura ser desligada por três erros.

## 1.1.1 (10/12/2026)

- Corrige o Salt Shaker aparecendo livre no site com a recarga correndo: quando o jogo não respondia à pergunta da
  recarga, a 1.1.0 gravava "pronto" e apagava a recarga lida no uso. Agora, sem resposta, fica a última leitura.
- "Pronto" só substitui uma recarga guardada depois que ela vence (recarga de profissão não acaba antes da hora).
- A recarga do item também é perguntada pelo feitiço que ele lança; vale a maior das duas respostas.
- Recarga que começou antes de o PC ligar também é lida quando o jogo devolve o início negativo.
- Guarda no arquivo o que o jogo respondeu em cada leitura (entrada, uso e saída), para conferência.

## 1.1.0 (08/12/2026)

- Não faz nada em luta nem sob as restrições do jogo para addons (chefe, chave, PvP): nenhuma pergunta ao jogo,
  nenhum erro. A versão anterior lia as recargas a cada atualização do jogo, que em luta chega o tempo todo.
- Lê a recarga logo depois de você usar o Salt Shaker, uma transmutação ou a Mooncloth, além de ao entrar e ao sair
  do jogo.
- Erros ficam contidos: guardados para o `/forja` e para o site, sem a janela de erro do jogo. Depois de três na
  mesma sessão, a leitura para até o próximo `/reload`.
- O `/forja` mostra a versão, quando foi a última leitura e o último erro.
- Grava a versão do addon, para o site saber qual você usa.

## 1.0.0 (03/12/2026)

- Primeira versão: recarga do Salt Shaker e das receitas com recarga, gravadas ao sair do jogo ou no `/reload`.
