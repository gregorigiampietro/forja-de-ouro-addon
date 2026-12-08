# Versões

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
