# Branef: historico conforme a etapa que concluiu o atendimento

## Decisao aceita

Pedido do usuario em 11/12/2026: quando o robo concluir, o chamado recebe as mensagens publicas do percurso da URA, incluindo escolhas e respostas. Quando houver encaminhamento humano, o chamado recebe apenas a conversa publica entre cliente e atendente a partir da transferencia. Protocolo, assunto, categoria, fila e etiquetas continuam como dados estruturados; nao reenviar o menu completo no historico humano.

Esta decisao substitui somente o recorte do historico integral nos chamados humanos descrito nas decisoes anteriores. Preserva status, autorizacao, deduplicacao e acompanhamento do mesmo chamado.

## Implementacao

- Marcar o ultimo ID local de mensagem na transferencia autenticada, no mesmo lock/transacao do handoff, tanto pelo Broker quanto pela URA nativa. A primeira marca do atendimento permanece durante mudancas posteriores de equipe.
- Preservar a marca ao abrir Planejado e ao Resolver. O segundo envio continua incremental, a partir da ultima mensagem ja registrada.
- Para atendimentos anteriores a marca, utilizar somente o recibo autenticado de handoff da mesma conta, caixa, conversa e episodio. Nao deduzir a transferencia por palavras no texto nem tratar o usuario tecnico do bot como um atendente.
- Atendimento direto com agente conserva a conversa publica desde a entrada. Notas privadas e atividades internas ficam fora do GLPI.
- No encerramento automatico por inatividade, congelar o percurso publico no campo de transcricao ja criptografado antes de admitir o envio. Mensagens automaticas sao identificadas como Automacao, mesmo quando o canal usa um usuario tecnico do JRC.
- O historico original permanece no JRC. Nao reescrever chamados ja enviados nem reenviar criacoes durante esta alteracao.

## Evidencia e limites

CI vermelho 48782293991, fonte c92a6a3: confirmou a inclusao indevida da escolha do menu nos dois cenarios humanos; o teste do recibo legado tambem revelou um campo nulo ausente na fixture sintetica. A correção deve passar no gate de transcricao, nos caminhos Broker/nativo e nas regressoes de idempotencia, pesquisa e permissao.

Nao ha Ruby ou Docker Linux ativo na maquina local. Validacao Rails usa PostgreSQL/Redis descartaveis do CI. CI, imagem, implantacao e aceite fisico sao etapas distintas. A implantacao anterior permanece pendente da edicao protegida de JRC_IMAGE; este incremento nao comprova a homologacao da conversa de teste.
