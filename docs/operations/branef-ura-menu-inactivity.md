# Espera no primeiro menu da Branef

O JRC Conversas agenda a verificação para dez minutos após gravar o espelho autenticado do menu. A gravação da primeira entrada pública pelo mesmo serviço abre a participação do protocolo no piloto. Uma conversa já em andamento quando a configuração entra em vigor segue o fluxo anterior.

Configure no Rails e no Sidekiq a mesma conta e caixa de resolução da Branef, `BRANEF_URA_INACTIVITY_TEST_SCOPE` no formato `conta/caixa/id_da_configuracao/contato` e `BRANEF_URA_MENU_SHA256` com o SHA-256 da mensagem completa do primeiro menu em UTF-8. O ID da configuração aponta para uma revisão exclusiva habilitada, não corrente, com escrita remota habilitada. A publicação do Flow deve manter o primeiro menu sem outro temporizador. O JRC recusa comandos de inatividade externos para ciclos que já assumiu.

O registro `JrcServiceDesk::BranefAttendance.resolution['ura_wait']` guarda a entrada, revisão de controle, mensagem do menu, prazo e estado. O prazo começa no relógio do JRC. Após o prazo, a verificação compara o último inbound, a revisão de controle, o estado pendente, a equipe, o agente e o escopo do piloto. Uma resposta ou intervenção cancela a ação. O atendimento humano mantém seu próprio fluxo.

No piloto selecionado, uma nova entrada pública de texto pode reabrir para a URA uma conversa ainda resolvida que tenha um protocolo anterior encerrado. O JRC confere o serviço autenticado e a configuração sob o bloqueio da conversa, abre o novo protocolo como pendente e libera a equipe herdada. Uma conversa aberta com equipe ou agente continua em atendimento humano. Notas privadas, espelhos históricos e respostas identificadas à pesquisa preservam o fechamento. O envio da saudação e do menu depende da nova execução no Flow do Broker.

Quando o serviço autenticado grava o menu esperado e uma verificação impede o prazo, consulte `ura_wait.menu_check`. Os campos `message_id`, `reason`, `expected_revision` e `observed_revision` permitem verificar escopo, resposta posterior, propriedade, situação ou revisão de controle. Uma revisão inexplicada mantém a espera sem admissão. O registro não contém texto da conversa. Para o aceite, correlacione o novo protocolo, a mensagem do menu, o prazo e o trabalho executado no Sidekiq.

Com a categoria ainda em definição, o estado `category_pending` identifica o protocolo vencido. A conversa fica pendente e o JRC não cria demanda de entrega. Quando a Branef aprovar a rota, selecione uma nova revisão imutável com a categoria no escopo do piloto. Para reavaliar um único caso, execute `JrcServiceDesk::UraMenuDeadlineJob.perform_now(id_do_atendimento)` no ambiente autorizado. A mesma chamada recupera um agendamento perdido para um protocolo no estado `armed`. Uma resposta posterior ou uma alteração de controle impede a admissão.

A admissão registra uma demanda com o protocolo original e entrega ao executor de inatividade existente. Esse executor revalida credencial, configuração, vínculo, contato e controle antes de cada efeito externo, confere o estado solucionado na categoria aprovada e então encerra o atendimento no JRC. Em caso de criação incerta, a demanda permanece para conciliação individual.

## Protocolo público antes da primeira escolha

Use a migração `20261204160000` e publique uma revisão do Flow somente para o canal Branef selecionado. Na conta JRC da Branef, cadastre o atributo de conversa do tipo texto com chave `branef_ura_protocol_challenge`. Sincronize o catálogo de recursos da caixa e selecione o atributo pela revisão que o Broker devolver.

Gere um segredo aleatório de 32 bytes em um gerenciador de segredos. Cadastre seu valor como credencial HTTP BEARER no cofre da organização Branef, limitada à origem HTTPS do JRC. Configure no Rails somente o SHA-256 hexadecimal do valor em `BRANEF_URA_PROTOCOL_READ_TOKEN_SHA256`. Essa credencial dá acesso aos dois GETs abaixo. O efeito de atributo usa a integração de conversa já autenticada. O filtro do Rails oculta o desafio nos parâmetros. Configure os logs de acesso do proxy para registrar apenas o caminho da consulta.

1. Antes da primeira escolha, faça GET autenticado em `/api/v1/branef/ura_protocol/challenge`. Extraia o campo `body` da resposta HTTP. O texto contém um desafio válido por três minutos.
2. Use um efeito central de conversa `attribute` com o recurso registrado e a variável do desafio como valor. O JRC valida o vínculo do Broker e a primeira entrada autenticada sob o bloqueio da conversa. A mesma operação pode ser consultada de novo. Cada atendimento aceita um único desafio.
3. Após o recibo do efeito, faça GET autenticado em `/api/v1/branef/ura_protocol/lookup` com o parâmetro de consulta `challenge`. Uma resposta 200 contém apenas o protocolo em texto puro. Envie pelo nó de mensagem do próprio Flow, por exemplo `Seu protocolo de atendimento é {{protocol}}.`, e prossiga para o menu original. Nos ramos de falha, conserve o atendimento e registre a etapa pendente. O retorno 404 inclui casos fora do piloto, protocolo encerrado, nova resposta do cliente ou intervenção humana.
4. Para confirmar o resultado do canal, correlacione o ID da primeira entrada, o protocolo, a saída do Flow e o recibo do WhatsApp. O GET concluído comprova somente a leitura do protocolo pelo Flow.

A regressão `test/jrc_service_desk/branef_entry_protocol_integration.rb` usa o PostgreSQL de testes e exercita concorrência, reabertura, atraso do espelho, expiração e preservação do relógio até a primeira escolha.
