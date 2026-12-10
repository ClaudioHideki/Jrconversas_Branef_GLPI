# Branef: abrir chamado planejado e resolver atendimento

Data: 10/12/2026. Escopo: somente contas/caixas selecionadas pela extensão Branef.

## Decisão vigente

O pedido de 10/12 substitui a regra anterior de manter todos os encerramentos humanos como Planejado. Não reinterpretar nem reprocessar recibos de atendimentos anteriores.

- **Abrir chamado** registra ou reaproveita um chamado Planejado (3), com categoria, protocolo no título, assunto, técnico e histórico. Conforme esclarecimento do usuário, a conversa fica aguardando retorno: estado nativo `snoozed`, sem prazo automático, conservando atendente, time e protocolo. A mensagem seguinte do cliente reabre esse mesmo atendimento. Repetir o pedido não cria outro chamado.
- **Resolver** encerra a conversa e registra solução no GLPI, confirmando Solucionado (5) por leitura na origem. Se o chamado já foi aberto nesse atendimento, atualizar o mesmo ID; acrescentar apenas o histórico posterior à abertura.
- As duas ações preservam categoria e escopo autorizados, filas/grupos, prioridade e SLA da matriz. Não corrigem regras GLPI que sobrepõem SLAs de outro sistema.
- Entrega pendente ou incerta bloqueia uma mudança de intenção até conciliação. Nunca converter uma falha de leitura em nova criação.
- Recibos antigos sem intenção explícita conservam o processamento legado. Novos pedidos HTTP ao Resolver usam a intenção `resolve`; o botão Abrir chamado envia `plan`.

## Categorias

O backend apresenta os seletores e nomes reais da matriz autorizada. A interface filtra sistema, localidade, perfil, motivo, assunto e impacto, mantendo pesquisa textual na categoria final. Alterar um nível limpa níveis dependentes e uma seleção incompatível. O índice enviado continua sendo o índice original da rota, sem renumerar ou inferir IDs GLPI. O contexto conhecido da URA preenche os filtros quando disponível; não inferir localidade pelo nome do cliente.

## Pesquisa no WhatsApp: análise do contrato atual

O link é acrescentado por `MessageContentPresenter`, não apenas pelo texto configurado. O transporte Broker encaminha a pesquisa nativa como texto, mas não há contrato comprovado para consumir a resposta numérica antes de criar o próximo ciclo físico. Ativar somente a remoção do link permitiria que uma nota fosse interpretada como escolha de menu.

É possível apresentar as opções Péssimo (1), Ruim (2), Regular (3), Bom (4), Excelente (5) no chat. Para os cinco itens, a Meta oferece lista interativa; mensagem de texto numerada também atende aos transportes atuais. Referência oficial: https://www.postman.com/meta/whatsapp-business-platform/request/0v36tbh/send-reply-to-list-message .

A ativação exige correlacionar a pesquisa ao atendimento/protocolo, validar destinatário e convite, consumir a nota uma única vez antes da reentrada, salvar `CsatSurveyResponse` e conservar a resposta nos relatórios. No Broker, esse reconhecimento precisa ocorrer antes da criação de outro ciclo; na Meta direta, antes da captura do protocolo e da URA. Notas tardias, duplicatas, ausência de convite e nova solicitação de suporte exigem testes de separação. Preservar a janela de envio da Meta e o envio atual por link enquanto essa integração não estiver homologada. Esta revisão não altera o modo de pesquisa em produção.

## Evidências e liberação

Base: `65ea36a5f5827d0f010f6c67edf04ce0d8a33530`, imagem publicada em 09/12, implantação não confirmada nesta tarefa. Checkout isolado; Broker e outros clientes preservados. Os testes dirigidos reproduziram ausência de `submit`, metadados das categorias e do botão de abertura antes da implementação. Registrar o CI do SHA final separadamente de imagem, implantação e teste físico.

A primeira inspeção integral de lint do Resolver revelou dívida anterior em métodos não alterados. O gate original de inatividade permanece integral. Os arquivos legados passam adicionalmente por comparação contra o SHA publicado acima: nenhuma quantidade de achados nem complexidade pode aumentar; arquivos novos partem de zero. O comparador é testado e a referência fica fixa. Testes lineares de integração têm exceção explícita somente para tamanho e ABC do cenário completo.
