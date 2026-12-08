# Criacao GLPI com tecnico humano vinculado

Estado: Aceita no escopo autorizado pelo usuario em 08/12/2026.

## Problema observado

A extensao Branef inclui o tecnico GLPI mapeado no Resolver. O contrato ticket.create rejeitava _users_id_assign antes da intencao duravel e antes de qualquer POST. Testar somente com um administrador sem mapeamento pessoal escondia a falha. O CI 48117392620 reproduziu seis erros Unsupported attributes; as regressoes anteriores passaram.

## Decisao

Aceitar o ator de atribuicao na criacao e no formulario tipado. Validar usuario ativo e vinculo de perfil aplicavel a entidade exata, inclusive heranca recursiva autorizada. Exigir tickets_assign local e o direito nativo de atribuicao da sessao GLPI, preservando campos protegidos pelo modelo. Confirmar o tecnico pelo Ticket_User depois do POST; falta de confirmacao permanece indeterminada, sem reenvio automatico.

Nao criar identidade, permissao, tecnico ou categoria. Nao atribuir o usuario tecnico da API como atendente. Preservar chave idempotente, protocolo, historico, categoria e status Planejado da extensao.

## Escopo e aceite

Imagem exclusiva Branef sobre a revisao produtiva 263136b; sem alteracao do Broker ou de outros clientes. Homologar novo atendimento de teste com operador vinculado e comprovar um unico chamado e o ator remoto. Preservar chamados de testes anteriores sem repetir criacao.

Teste automatizado: glpi_technician_creation_integration.rb, com agente nativo, replay, usuario inativo, entidade divergente, perfil recursivo, negacao local/remota, modelo protegido e atribuicao nao confirmada. CI final, laboratorio, imagem e runtime sao gates separados. A categoria e a rota dos dez minutos continuam pendentes.
