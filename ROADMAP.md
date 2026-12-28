<!-- jrc-operational-init:v1 -->
# Roadmap operacional — JRC Conversas Branef — GLPI

## Atendimento administrativo da Vigilância

Os destinos por município usam as equipes autorizadas do JRC. A separação de filas não altera o grupo técnico do GLPI. O resumo privado acompanha a transferência com o documento mascarado. Maringá permanece na rota anterior.

## Encerramento independente por protocolo

O [novo fluxo da BRANEF](docs/adr/20261228-branef-episodios-e-canal-n3.md) separa os assuntos do cliente, usa a navegação para sugerir a categoria e deixa a resposta do N3 com o GLPI. Antes da ativação, conferir a entrega pelo servidor de e-mail e a fila de exceções. O catálogo publicado continua versionado. Uma rotina futura de comparação deve apresentar as divergências da árvore para revisão antes de atualizar as rotas.

## Homologação do retorno N3 em 28/12/2026

A resolução direta, a abertura para o N3 por agente comum e o retorno único pelo WhatsApp passaram em dois casos de teste no Zero. A próxima verificação deve cobrir o carregamento de Atendimento após a sessão delegada, a transferência automática até o agente e a geração de análises com o NICO autenticado. Ver [evidências e limites da rodada](TASKS.md).

## Histórico de protocolos em 28/12/2026

Consultar o diálogo público de cada atendimento na visão 360°, com acesso independente ao chamado pelo Service Desk. Manter a paginação adicional restrita à aba Protocolos e o acesso ao histórico sob a autorização da conversa. Ver [decisão sobre a consulta de protocolos](docs/adr/20261228-branef-protocolos.md).

## Homologação de 21/12/2026

Conferir o ciclo completo de reentrada e transferência com operador habilitado e uma conversa de teste. Distinguir a nota do cliente, a análise do diálogo e a análise do chamado. Conferir a atualização da coleta e a cobertura das análises antes de aprovar relatórios em lote. O Broker compartilhado tem implantação independente.

## Incremento 11/12/2026

Separar o historico do robo do dialogo humano conforme o ponto autenticado da transferencia. Preservar protocolo, classificacao e mesmo chamado GLPI no ciclo Planejado -> Solucionado. Validar CI e aceite sem reescrever os registros anteriores; ver ADR 20261211.

Referência inicial: INIT solicitado pelo usuário em 2026-11-13. É uma trilha documental Brownfield, não uma declaração de conclusão do produto.

## Fase 1: Fundação e alinhamento de contexto

- [x] Identificar o projeto e preservar as regras existentes em AGENTS.md.
- [x] Organizar o domínio em docs/domain/ e a arquitetura em docs/architecture/.
- [x] Configurar o pipeline documental de tarefas em TASKS.md e o registro ADR.
- [ ] Revisar os mapas iniciais com os responsáveis do projeto e manter as fontes atualizadas.

## Fase 2: Operação e desenvolvimento ativo

- [ ] Preservar o trabalho visual em andamento e as regras GLPI específicas.
- [ ] Validar classificação, roteamento e entrega antes de ativar integrações ou números.
- [ ] Registrar critério de aceite, teste pertinente e evidência de cada alteração funcional autorizada.

## Fase 3: Estabilização e manutenção

- [ ] Documentar casos de borda comprovados e dependências operacionais.
- [ ] Otimizar rotinas repetitivas somente após medir a necessidade.
- [ ] Revisar proveniência, isolamento e versões a cada candidata de release.

Veja [TASKS.md](TASKS.md). Roadmaps e planos anteriores continuam válidos no seu escopo.

Incremento 18/11: retorno documental aceito pelo usuário; prioridade explícita em rotas BUG conforme ADR 0004. CI, imagem, implantação, configuração e teste real permanecem etapas separadas no GLPI-18-RETORNO.

## Incremento de 17/11/2026 — retorno GLPI

O contrato local foi ajustado para os prazos nativos atuais, atributos na criação e políticas aprováveis de solicitante, preservando rotas anteriores. Ver [ADR 0002](docs/adr/0002-intake-prazos-nativos-glpi.md). A ativação automática permanece condicionada à coordenação com a transferência humana, às liberações GLPI e à homologação. O código e os candidatos locais não comprovam imagem publicada ou execução em produção.

Transferência independente preparada em código e testes dirigidos: [ADR0003](docs/adr/0003-handoff-glpi-independente.md). O GLPI não é consultado dentro da transação de encaminhamento humano. Ainda requer evidência de release e ativação.

### Consumo NICO — 23/11/2026

Candidata isolada sobre LAB2 e6bd4cc9: registro confirmado e estimado separado, limite local opcional e observação dos limites da API. Histórico incerto preservado; sem alteração de outros ambientes. CI e implantação continuam gates próprios. Ver ADR0007.

### Recuperação da abertura de Salvador — 30/11/2026

A candidata conserva o episódio e atribui a tentativa de recuperação ao operador autenticado. A conciliação verifica os comandos da conta e o marcador na origem. O status 3 para WhatsApp depende do campo do modelo e da capacidade de gerenciar tarefas. A solicitação 5 exige confirmação operacional e leitura do resultado no GLPI. [Decisão de recuperação](docs/adr/20261130-intake-recuperacao-handoff.md)

## Incremento 09/12/2026

Prontidao da Branef: concluir os gates de inatividade sem categoria, homologar lote dos dois meses e preparar conexao Meta sem interromper GreenChat. Registrar implementacao, CI, imagem, runtime e aceite fisico separadamente. Ver TASKS e ADR 20261209.

## Incremento 10/12/2026

Recuperar somente a abertura sem tentativa, validar a unidade antes de alterar a conversa e registrar CSAT no atendimento encerrado. A ativacao do temporizador seleciona nova revisao sem categoria e digest do menu atual. Ver ADR 20261210 de recuperacao e pesquisa; implantacao e aceite sao gates independentes.

Separar abertura planejada de resolução solucionada, simplificar categorias e preparar pesquisa no chat sem confundir nota com reentrada. A decisão de status substitui a regra humana anterior para novos atendimentos, preservando os recibos existentes. Ver ADR 20261210 e TASKS.

O aceite fisico identificou timeout na autorizacao do catalogo grande. Reduzir a consulta a uma verificacao por entidade e preservar a revalidacao operacional na submissao antes de concluir a homologacao.

Confirmacao dos SLAs da origem: preservar regras GLPI, registrar substituicoes equivalentes autorizadas e conciliar a mesma tentativa Planejada antes de Resolver. Ver ADR 20261211-branef-source-sla-readback. CI funcional ecdb181: 47 testes/352 assercoes e historico54/485 aprovados; lint final e aceite fisico ainda pendentes.

### Branef - temporizador e orientacao interna (11/12/2026)

Correcao do conflito entre a anotacao NICO e a revisao de controle do primeiro menu. Recuperacao revisada conserva o episodio; o aceite fisico dos 600 segundos e o chamado unico sem categoria continuam como gates separados. Ver ADR 20261211-branef-menu-clock-guidance.

O primeiro deploy do temporizador revelou tambem uma divergencia de um caractere no digest configurado do menu. A recuperacao protegeu o atendimento sem criar trabalho remoto. Corrigir o ambiente pelo texto aprovado e exigir revisao explicita do checksum anterior para recuperar o episodio preservado; repetir os gates e o ensaio fisico apos a correcao.

A execucao real do prazo revelou Novo (1) promovido a Atribuido (2) pelo GLPI na criacao com grupo. Confirmar essa transicao somente na inatividade Branef selecionada, com origem e grupo comprovados, e retomar o mesmo ledger sem reenviar a abertura. Regras da origem e comparacao de todos os demais campos permanecem preservadas.

## Incremento 14/12/2026

Conciliar explicitamente a selecao nao equivalente de SLA ja aplicada pelo GLPI, com evidencia e sem nova criacao, e identificar visualmente bot e humano apenas na Branef. Preservar reglas de origem e gates de release; auditar disponibilidade e pesquisa antes de novas ativacoes. Ver ADR 20261214-reviewed-source-sla-and-handler.
