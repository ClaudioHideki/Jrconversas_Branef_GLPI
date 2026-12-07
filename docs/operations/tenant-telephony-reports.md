# Relatórios de telefonia no módulo Relatórios

## Configuração

No Super Admin, abra **Configurar Ramais**, escolha a conta e use a integração HoduPBX existente. Para a Branef, a especificação de 07/12/2026 indica HTTPS no portal oficial, API v1.4, TENANT, formato YYYY-MM-DD e fuso America/Sao_Paulo. O segredo é preenchido exclusivamente no campo protegido; vazio preserva o valor salvo. Não use usuário ou senha SIP.

Habilite **Relatório gerencial** separadamente do histórico individual. Cadastre os ramais no CSV com cabeçalho `extension,name,department,user_id`. Departamento e usuário são opcionais; quando informado, o usuário precisa pertencer à conta. Não derive o ramal histórico do usuário de autenticação SIP. O CSV da referência deve ser conferido contra os colaboradores antes da configuração; nenhum cadastro real está fixado no código.

Teste a conexão com um dos ramais autorizados. Consulta vazia significa que não vieram registros; não comprova identidade ou abrangência do tenant. HTTP 412 indica formato de data; HTTP 602 indica autenticação. O diagnóstico salvo contém somente código seguro, horário e contagem.

## Operação

Administradores sem papel personalizado acessam **Relatórios → Telefonia / JRC PABX**. Agentes mantêm seu histórico individual e não recebem acesso gerencial. O menu depende da habilitação da conta; o backend confere o perfil em consultas e downloads.

Escolha hoje, ontem, 7/30 dias, mês atual/anterior ou intervalo de até 31 dias. A consulta busca apenas os ramais cadastrados; seleção vazia significa todos. O job consulta os ramais em sequência, com timeout e limites por resposta e snapshot. Atualizações simultâneas da mesma seleção reutilizam a consulta em andamento. Filtros posteriores operam sobre esse snapshot, sem novas chamadas ao PABX. A tela consulta apenas o andamento local a cada cinco segundos.

A visão geral mostra volume, resultados, direções e tempos; o comparativo por colaborador mostra registros por ramal, atendidas, taxa e TMA. O detalhe permite pesquisa, filtros, ordenação e paginação. Excel, CSV, HTML e impressão/PDF usam o mesmo filtro aplicado. O PDF usa o diálogo de impressão do navegador. Snapshots expiram em 24 horas; o job de expiração remove os dados temporários. Alterar token, URL, formato, fuso, ramais ou habilitação invalida consultas anteriores.

## Interpretação

- Os totais são **registros por ramal**. Chamadas internas e transferências podem aparecer nas duas pontas. Total único indisponível até confirmar a semântica dos identificadores na origem.
- Taxa geral = atendidas / registros do filtro. Taxa de recebidas = recebidas atendidas / recebidas. Denominador vazio é indisponível.
- TMA usa apenas atendidas com tempo falado válido. Tempo até atender usa horários válidos e não negativos; não equivale a espera em fila.
- Dados ausentes e status desconhecidos permanecem identificados. Falha de consulta não equivale a zero ligações.
- NORMAL_CLEARING é encerramento normal. UNALLOCATED_NUMBER é destino não atribuído; não comprova queda técnica. Não há inferência de abandono, fila efetiva ou qualidade do áudio.
- A documentação não comprova paginação nem completude de todo o tenant. Limites de tamanho excedidos encerram em erro; não produzem sucesso truncado.
- Gravações e autenticação SIP não fazem parte deste relatório.

## Gates e retorno

Base: `0b836ac4083de9671ac273a9770c9bfe3c574ffc`, imagem confirmada anteriormente na Branef. Migração `20261207210000_add_tenant_telephony_reports` adiciona campos com relatório desabilitado por padrão e tabela temporária com chaves por conta. Não altera ramais SIP, GLPI ou Broker.

Testes locais: contratos puros Ruby, componente Vue, lint e verificação do XLSX. Workflow `branef-telephony-reports.yml`: Rails com PostgreSQL descartável, permissões, job, regressão do histórico individual e Vue. O workflow não publica imagem nem faz deploy. A migração de testes usa MigrationContext diretamente, sem exportação de schema.

Para retornar funcionalmente, desabilite relatório gerencial na conta; histórico individual permanece independente. Não remover tabelas com snapshots necessários a investigação. A migração é reversível em ambiente autorizado; nenhum backup, dump ou restore faz parte deste procedimento.

Publicação da imagem, aplicação da migração em produção, configuração do token e aceite real da API continuam gates separados. Os agregados do pacote de referência não são dados de produção ou fallback do módulo.
