# Espera no primeiro menu da Branef

O JRC Conversas agenda a verificação para dez minutos após gravar o espelho autenticado do menu. A gravação da primeira entrada pública pelo mesmo serviço abre a participação do protocolo no piloto. Uma conversa já em andamento quando a configuração entra em vigor segue o fluxo anterior.

Configure no Rails e no Sidekiq a mesma conta e caixa de resolução da Branef, `BRANEF_URA_INACTIVITY_TEST_SCOPE` no formato `conta/caixa/id_da_configuracao/contato` e `BRANEF_URA_MENU_SHA256` com o SHA-256 da mensagem completa do primeiro menu em UTF-8. O ID da configuração aponta para uma revisão exclusiva habilitada, não corrente, com escrita remota habilitada. A publicação do Flow deve manter o primeiro menu sem outro temporizador. O JRC recusa comandos de inatividade externos para ciclos que já assumiu.

O registro `JrcServiceDesk::BranefAttendance.resolution['ura_wait']` guarda a entrada, revisão de controle, mensagem do menu, prazo e estado. O prazo começa no relógio do JRC. Após o prazo, a verificação compara o último inbound, a revisão de controle, o estado pendente, a equipe, o agente e o escopo do piloto. Uma resposta ou intervenção cancela a ação. O atendimento humano mantém seu próprio fluxo.

Com a categoria ainda em definição, o estado `category_pending` identifica o protocolo vencido. A conversa fica pendente e o JRC não cria demanda de entrega. Quando a Branef aprovar a rota, selecione uma nova revisão imutável com a categoria no escopo do piloto. Para reavaliar um único caso, execute `JrcServiceDesk::UraMenuDeadlineJob.perform_now(id_do_atendimento)` no ambiente autorizado. A mesma chamada recupera um agendamento perdido para um protocolo no estado `armed`. Uma resposta posterior ou uma alteração de controle impede a admissão.

A admissão registra uma demanda com o protocolo original e entrega ao executor de inatividade existente. Esse executor revalida credencial, configuração, vínculo, contato e controle antes de cada efeito externo, confere o estado solucionado na categoria aprovada e então encerra o atendimento no JRC. Em caso de criação incerta, a demanda permanece para conciliação individual.
