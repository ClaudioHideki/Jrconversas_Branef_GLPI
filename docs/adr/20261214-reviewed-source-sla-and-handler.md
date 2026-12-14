# Revisao administrativa do SLA aplicado e responsavel visivel

Data: 14/12/2026. Escopo: somente Branef. CI, laboratorio, imagem, implantacao e aceite real sao gates distintos.

## Problema confirmado

Uma criacao Planejada ficou indeterminada apesar de existir exatamente um chamado, com categoria, tecnico e historico corretos. O GLPI aplicou um TTR realmente diferente da matriz enviada. A confirmacao de equivalencia corretamente recusou essa diferenca. Chamados comparaveis da mesma entidade, categoria, tipo, prioridade e canal repetem a selecao atual da origem. O usuario orientou usar a configuracao atual do GLPI e esses chamados como referencia, preservando as regras.

## Decisao

Nao chamar prazos diferentes de equivalentes, nao mudar o payload/fingerprint original e nao reenviar POST incerto. Uma revisao administrativa explicita pode registrar a selecao aplicada a um unico comando ja gravado, depois de revalidar a conta Branef, a fonte primaria, o operador original, a conexao, o protocolo, o marcador, o remoto conhecido e pelo menos tres chamados comparaveis distintos e autorizados.

A revisao salva snapshots das definicoes SLA/SLM, IDs de evidencia e autoria administrativa. A conciliacao nativa continua verificando todos os demais campos e so aceita o snapshot revisado naquele comando. Mudanca posterior de definicao, identidade, categoria, canal, prioridade ou alvo exige nova verificacao. Nenhuma regra GLPI e alterada; a revisao nao e herdada por novas criacoes.

O procedimento nao substitui a revisao da matriz com a Branef para futuros atendimentos. Uma amostra consistente nao comprova leitura da regra: a API da integracao negou acesso ao catalogo de regras.

## Indicacao de atendimento

Somente nas conversas explicitamente habilitadas da Branef, mostrar um selo colorido no cabecalho e no cartao: bot quando pendente ou atribuido a AgentBot; humano quando atribuido a usuario; aguardando atendente quando aberto sem responsavel. Resolvidos e adiados preservam sua situacao existente. O selo e apenas apresentacao dos estados e atribuicoes nativos, sem acionar transferencia, mensagem ou mudanca de status.

## Validacao exigida

Reproduzir antes da correcao; executar as regressoes de SLA, atendimento, transcricao, CSAT e temporizador, alem da interface. Conferir uma criacao e uma solucao no mesmo ID apos revisao. Imagem pinada por digest; preservar NICO e demais clientes. A atribuicao por disponibilidade e a visibilidade administrativa devem ser inventariadas separadamente antes de mudar a configuracao de producao.
