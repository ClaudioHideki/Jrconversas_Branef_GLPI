# BRANEF · episódios independentes e canal de retorno do N3

Decisão funcional aceita em 28/12/2026. Publicação sujeita à homologação.

## Contexto

A conta mantém uma conversa contínua por contato. Uma segunda entrada enquanto o GLPI conclui uma orientação pode reutilizar o protocolo, impedir a solução e suprimir a pesquisa da resolução humana. Esta decisão atualiza o [fluxo de abertura e solução](20261210-branef-planned-and-solved-actions.md) para a caixa BRANEF com URA e N3 habilitados.

## Regras

1. Após a admissão da conclusão do robô, uma entrada válida do cliente inicia outro protocolo. O anterior conserva a transcrição, o vínculo e a autorização original. A gravação tardia fica restrita a ele. Respostas de pesquisa, histórico e mudanças de controle humano ficam fora dessa transição.
2. A URA usa as opções do menu autenticado do próprio protocolo. Uma combinação única no catálogo ativo indica a entidade e a categoria. Uma localidade inequívoca permite identificar a entidade mesmo sem assunto. A rota básica só admite ausência de categoria quando autorizada. Os grupos herdados exigem recursividade e comprovação da hierarquia na API.
3. FAQ e inatividade são resultados distintos na fila BOT. Ambos exigem confirmação de Solucionado. A resolução humana pede Solucionado e usa a pesquisa do ciclo atual. A abertura N3 exige endereço de retorno, encerra o atendimento local e mantém o chamado aberto na origem. O registro local da solicitação não é confirmação de gravação no GLPI. Falhas requerem conciliação pelo protocolo antes de repetir uma escrita.
4. O GLPI responde por e-mail. A solução externa continua no histórico privado do protocolo. Os escopos legados de WhatsApp ficam inertes por padrão. O canal anterior depende de habilitação explícita por `BRANEF_N3_RETURN_CHANNEL=whatsapp` além das restrições anteriores.
5. Para revisar textos, gerar uma prévia fora do repositório com `node script/branef_menu_copy.mjs exportacao.json previa.json`. O script não publica. Conferir opções, condições, variáveis e destinos contra a versão ativa e simular a navegação antes de promover.

## Validação

Repetir o encerramento de uma FAQ seguido por nova entrada antes da confirmação remota. Conferir dois protocolos, vínculo e situação de cada chamado, ausência de pesquisa no N3 e uma pesquisa na resolução do agente. Conferir também o recebimento do e-mail na caixa de teste e o relatório por origem. Não reprocessar automaticamente chamados históricos.
