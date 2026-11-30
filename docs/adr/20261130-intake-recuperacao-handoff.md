# Recuperação de um encaminhamento rejeitado antes da abertura GLPI

## Decisão

A URA entrega a conversa à equipe humana mesmo quando a integração falha. O proprietário da credencial autenticada do comando de domínio continua sendo o executor das novas aberturas. A operação precisa selecionar a identidade que assumirá esse papel na caixa e na unidade e confirmar seu vínculo operacional ativo. A troca da credencial deve usar o formulário protegido da integração.

Uma pessoa autorizada pode recuperar um encaminhamento rejeitado por `intake_not_authorized` antes do primeiro comando GLPI. O serviço registra a identidade da pessoa em um recibo separado, conserva a identidade original e revalida a credencial, o recibo de handoff, a conta, a caixa, a rota e as permissões. A pessoa autenticada precisa ter acesso à conversa, à unidade operacional, à leitura de todos os chamados, à criação e ao vínculo de chamados e ao gerenciamento de tarefas.

A chamada autenticada é `POST /api/v1/accounts/:account_id/jrc_service_desk/intake/demands/:demand_id/recover_handoff`. O corpo contém `human_confirmation: true`, `expected_status: 3` e `marker`, um identificador já presente na descrição original. O serviço consulta o marcador na entidade de destino entre os chamados ativos e excluídos. A consulta precisa abranger todos os chamados da entidade. A existência de um comando anterior, de um vínculo na conversa ou de uma correspondência na origem requer conciliação humana. Uma consulta incompleta conserva a rejeição.

O job normal e a recuperação usam o mesmo bloqueio por solicitação. A admissão grava o comprovante de reconciliação e o executor antes da primeira escrita remota. Repetir a mesma chamada devolve o recibo da tentativa registrada. Se a operação ficar indeterminada, a equipe deve conciliar o comando original.

As rotas WhatsApp com atributos de criação admitem o campo opcional `status` com valor inteiro 3. A recuperação também exige a origem WhatsApp verificada na fonte. O JRC exige a capacidade de gerenciar tarefas e aceita 3 quando o modelo já define esse valor ou deixa o campo livre. Uma regra predefinida com outro valor ou um campo oculto com valor efetivo diferente bloqueiam o POST. A indicação de Novo na tela pode vir do preenchimento padrão do JRC. A comprovação exige ler os campos predefinidos e ocultos do modelo efetivo. O JRC confere o modelo antes de gravar e relê o chamado após a criação. Uma nova revisão de configuração pode adotar esse campo sem alterar a definição guardada nas solicitações históricas.

## Verificação operacional

Para a conversa 11, conferir o escopo do modelo da entidade Salvador 14 e categoria 38. Quando o modelo permitir status 3, a identidade aprovada pode usar a solicitação 5 e o marcador original. Conferir o ID remoto, status, grupo, solicitante, entidade, categoria, origem, prioridade, TTO e TTR pelo GLPI. Confirmar por leitura o status após a próxima atualização autorizada.

A leitura do JRC em 30/11 encontrou a conversa 11 resolvida, a solicitação 5 rejeitada e zero vínculos. O usuário GLPI 100, perfil 14, tinha leitura integral na entidade 14. A origem 8 era WhatsApp. O marcador apresentou zero ocorrências nos ativos e na lixeira. O modelo 1 deixou o status livre, sem regra oculta ou predefinida para esse campo. Essas observações sustentam a preparação da rota e a conciliação deve ser repetida no momento da recuperação.

Para as novas conversas, a verificação de prontidão deve ser feita com a identidade operacional escolhida para o destino da Branef. A alteração da rota de teste abrange PGLS, Salvador, erro no sistema, juros indevidos e gravidade baixa, com prioridade 2, grupo 1, origem 8, TTO 23 e TTR 24. Publicar uma revisão após comparar esses seletores com a configuração vigente. O caso antigo conserva sua revisão e o comprovante da nova autorização.

A recuperação exige que a credencial original continue válida. Regenerar ou revogar a credencial fixada no episódio invalida a verificação de origem. A atualização da credencial armazenada no destino para os próximos atendimentos tem efeito independente.
