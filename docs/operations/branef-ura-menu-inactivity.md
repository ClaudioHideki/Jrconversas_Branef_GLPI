# Espera no primeiro menu da Branef

O JRC Conversas agenda a verificação para dez minutos após gravar o espelho autenticado do menu. A gravação da primeira entrada pública pelo mesmo serviço abre a participação do protocolo no piloto. Uma conversa já em andamento quando a configuração entra em vigor segue o fluxo anterior.

Configure no Rails e no Sidekiq a mesma conta e caixa de resolução da Branef, `BRANEF_URA_INACTIVITY_TEST_SCOPE` no formato `conta/caixa/id_da_configuracao/contato` e `BRANEF_URA_MENU_SHA256` com o SHA-256 da mensagem completa do primeiro menu em UTF-8. O ID da configuração aponta para uma revisão exclusiva habilitada, não corrente, com escrita remota habilitada. A publicação do Flow deve manter o primeiro menu sem outro temporizador. O JRC recusa comandos de inatividade externos para ciclos que já assumiu.

O registro `JrcServiceDesk::BranefAttendance.resolution['ura_wait']` guarda a entrada, revisão de controle, mensagem do menu, prazo e estado. O prazo começa no relógio do JRC. Após o prazo, a verificação compara o último inbound, a revisão de controle, o estado pendente, a equipe, o agente e o escopo do piloto. Uma resposta ou intervenção cancela a ação. O atendimento humano mantém seu próprio fluxo.

No piloto selecionado, uma nova entrada pública de texto pode reabrir para a URA uma conversa ainda resolvida que tenha um protocolo anterior encerrado. O JRC confere o serviço autenticado e a configuração sob o bloqueio da conversa, abre o novo protocolo como pendente e libera a equipe e o agente herdados. O Resolver registra no atendimento encerrado os IDs de atribuição e a revisão de controle após a mudança para resolvida. Se o responsável mudar depois do fechamento, mesmo que retorne ao valor anterior, a atribuição é preservada. Em um atendimento antigo sem esse registro, uma equipe ou agente atribuído também é preservado. Uma conversa aberta com equipe ou agente continua em atendimento humano. Notas privadas, espelhos históricos e respostas identificadas à pesquisa preservam o fechamento. O envio da saudação e do menu depende da nova execução no Flow do Broker.

Quando o serviço autenticado grava o menu esperado e uma verificação impede o prazo, consulte `ura_wait.menu_check`. Os campos `message_id`, `reason`, `expected_revision` e `observed_revision` permitem verificar escopo, resposta posterior, propriedade, situação ou revisão de controle. Uma revisão inexplicada mantém a espera sem admissão. O registro não contém texto da conversa. Para o aceite, correlacione o novo protocolo, a mensagem do menu, o prazo e o trabalho executado no Sidekiq.

Com a categoria ainda em definição, o estado `category_pending` identifica o protocolo vencido. A conversa fica pendente e o JRC não cria demanda de entrega. Quando a Branef aprovar a rota, selecione uma nova revisão imutável com a categoria no escopo do piloto. Para reavaliar um único caso, execute `JrcServiceDesk::UraMenuDeadlineJob.perform_now(id_do_atendimento)` no ambiente autorizado. A mesma chamada recupera um agendamento perdido para um protocolo no estado `armed`. Uma resposta posterior ou uma alteração de controle impede a admissão.

A admissão registra uma demanda com o protocolo original e entrega ao executor de inatividade existente. Esse executor revalida credencial, configuração, vínculo, contato e controle antes de cada efeito externo, confere o estado solucionado na categoria aprovada e então encerra o atendimento no JRC. Em caso de criação incerta, a demanda permanece para conciliação individual.

## Protocolo público na caixa WhatsApp Cloud

Configure `BRANEF_URA_PROTOCOL_SCOPE` com `conta/caixa/contato` para o piloto ou `conta/caixa` para a caixa toda. A conta e a caixa devem estar habilitadas para o atendimento Branef. O controle do prazo de inatividade tem configuração própria.

O webhook da Meta valida a assinatura com o segredo de aplicativo já configurado para o canal. O JRC vincula a entrada ao identificador de telefone da API Cloud e grava um recibo para a mensagem original. O Flow nativo recebe o protocolo do atendimento em `branef_protocol`. O primeiro nó de mensagem da saudação usa `{{branef_protocol}}`. A mensagem pública segue o canal normal da caixa, com a referência da execução do Flow.

A tela de atendimento, a saudação e a integração GLPI usam o protocolo do mesmo episódio. Na reabertura, o horário do original precisa ser posterior ao fechamento anterior. Uma equipe ou pessoa atribuída no encerramento só é liberada quando a revisão de controle gravada no fechamento permanece idêntica. Mensagens de pesquisa, ecos, histórico e origens sem assinatura ficam fora da automação.

Para o aceite, correlacione a primeira mensagem recebida, o protocolo mostrado na conversa, a mensagem pública e seu ID de provedor. Os estados de entrega e leitura dependem do recibo da Meta. Esta integração de entrada se aplica ao canal WhatsApp Cloud direto.
