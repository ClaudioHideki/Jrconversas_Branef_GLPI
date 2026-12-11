# SLAs selecionados pelas regras GLPI

Data: 11/12/2026. Status: candidata; CI, imagem, implantacao e aceite fisico sao gates separados.

## Falha comprovada

O GLPI aceitou a criacao Planejada e aplicou outros IDs de SLA com os mesmos prazos. A verificacao literal reteve o recibo como indeterminado. Repetir a criacao nao e permitido. O CI 48805182635 reproduziu a falha antes da implementacao.

## Decisao

Somente na conta selecionada por BRANEF_GLPI_RESOLUTION_ACCOUNT_ID, na fonte primaria e nas criacoes Planejadas do workflow de atendimento, aceitar a substituicao de TTO/TTR se ambas as definicoes forem comprovadamente equivalentes. Nao alterar a regra, o chamado, o payload original, a chave ou o fingerprint para obter confirmacao.

Comparar todos os campos de definicao do SLA, exceto identidade, entidade, heranca, identificador do SLM, links, datas de cadastro e comentario. Validar finalidade, duracao positiva, unidade, uso de calendario, fim do expediente, SLA/SLM e calendario com os validadores existentes. O SLA solicitado precisa ser elegivel para a entidade do chamado. Quando o GLPI escolher SLA de outra entidade, esta entidade precisa estar previamente no escopo operacional do operador. Isso e leitura de uma decisao da origem; nao concede permissao para atribuir SLA de outra entidade.

O recibo registra requested_id, applied_id, applied_entity_id, purpose, duration, unit e calendar_id. Titulos, categoria, status, solicitante, atribuicao e conteudo continuam exigindo a confirmacao anterior.

## Recuperacao

O proprio operador autenticado pode conciliar a criacao Planejada ja escrita. O comando precisa pertencer a mesma conta, conexao, atendimento e operador, com ID remoto confirmado pela resposta original. A conciliacao usa somente GET no GLPI, preserva payload/fingerprint e revalida o registro. Depois agenda a continuacao do mesmo atendimento. Comandos sem ID remoto, ambiguos ou de outro operador nao viram nova criacao.

## Aceite

Testar equivalencia, finalidade, duracao, calendario, entidade inacessivel, campos divergentes, isolamento entre contas e propositos TTO/TTR. Recuperar um recibo antigo, concluir Planejado -> Solucionado no mesmo ID remoto, conferir transcricao e pesquisa e validar 600 segundos reais somente no piloto. Nao usar contas excluidas pelo usuario nem tocar outros clientes.
