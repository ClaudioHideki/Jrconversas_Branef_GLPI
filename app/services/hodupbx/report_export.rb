require 'csv'
require 'cgi'
require 'zlib'

class Hodupbx::ReportExport
  COLUMNS = {
    'started_at' => 'Data/hora', 'name' => 'Colaborador', 'extension' => 'Ramal', 'department' => 'Departamento',
    'caller' => 'Origem', 'caller_name' => 'Nome origem', 'callee' => 'Destino', 'callee_name' => 'Nome destino',
    'direction' => 'Direção', 'status' => 'Resultado', 'status_original' => 'Resultado PABX',
    'total_duration_seconds' => 'Duração (s)', 'talk_duration_seconds' => 'Conversação (s)',
    'answer_delay_seconds' => 'Até atender (s)', 'hangup_by' => 'Quem desligou', 'hangup_reason' => 'Motivo PABX',
    'termination' => 'Classificação do encerramento', 'id' => 'ID PABX', 'unique_id' => 'Identificador original'
  }.freeze
  NOTICE = 'Registros por ramal; unicidade entre ramais não confirmada. Paginação/abrangência do tenant não documentadas pelo provedor. '
           'Ausência de registro não comprova ausência de ligações. Tempo até atender não equivale a espera em fila.'.freeze
  METRICS = {
    'total' => 'Registros por ramal', 'answered' => 'Atendidas', 'unanswered' => 'Não atendidas',
    'inbound' => 'Recebidas', 'outbound' => 'Realizadas', 'local' => 'Internas',
    'answer_rate' => 'Taxa geral de atendimento (%)', 'inbound_answer_rate' => 'Taxa de atendimento das recebidas (%)',
    'talk_seconds' => 'Conversação total (s)', 'talk_count' => 'Atendidas com conversação válida',
    'duration_seconds' => 'Duração total (s)', 'duration_count' => 'Registros com duração válida',
    'tma_seconds' => 'TMA das atendidas (s)', 'tma_count' => 'Atendidas usadas no TMA',
    'average_duration_seconds' => 'Duração média por registro (s)',
    'average_answer_delay_seconds' => 'Tempo médio até atender (s)', 'answer_delay_count' => 'Atendidas com horários válidos',
    'number_failures' => 'Destino não atribuído'
  }.freeze
  VALUES = {
    'inbound' => 'Recebida', 'outbound' => 'Realizada', 'local' => 'Interna', 'unknown' => 'Não identificado',
    'answered' => 'Atendida', 'unanswered' => 'Não atendida', 'busy' => 'Ocupado', 'cancelled' => 'Cancelada', 'failed' => 'Falha',
    'normal' => 'Normal', 'unallocated_number' => 'Destino não atribuído', 'unclassified' => 'Não classificado',
    'CALLER' => 'Originador', 'CALLEE' => 'Destinatário', 'complete' => 'Concluída', 'partial' => 'Parcial'
  }.freeze

  def initialize(report:, view:, account_name:)
    @report = report
    @view = view
    @account_name = account_name
  end

  def csv
    "\uFEFF" + CSV.generate(col_sep: ';') do |out|
      out << ['Conta', cell(@account_name), 'Período', @report.selection['start_date'], @report.selection['end_date']]
      out << ['Atualizado em', @report.result['fetched_at'], 'Fuso', @report.result['timezone'], 'Estado', @report.state]
      out << [NOTICE]
      @view.coverage.each { |entry| out << ['Ramal consultado', entry['extension'], entry['state'], entry['count'], entry['error']] }
      out << COLUMNS.values
      @view.rows.each { |row| out << COLUMNS.keys.map { |key| cell(value(key, row[key])) } }
    end
  end

  def html
    sections = sheets.map do |name, rows|
      "<section><h2>#{escape(name)}</h2><div><table>" + rows.map do |row|
        '<tr>' + row.map { |value| "<td>#{escape(value.nil? ? '—' : value)}</td>" }.join + '</tr>'
      end.join + '</table></div></section>'
    end.join
    '<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">' \
      '<title>Relatório de telefonia</title><style>body{font:14px system-ui;color:#15304b;background:#f3f6fb;margin:24px}' \
      'header{background:#15304b;color:white;padding:24px;border-radius:12px}section{background:white;padding:20px;margin:16px 0;border-radius:12px}' \
      'section>div{overflow:auto}table{border-collapse:collapse;width:100%}td{padding:9px;border-bottom:1px solid #dce5ef;text-align:left}' \
      'tr:first-child{background:#eaf2f7;font-weight:600}h1{margin:0}p{line-height:1.5}' \
      '@media print{body{margin:0;background:white}section{break-inside:avoid}td{font-size:9px;padding:4px}}</style>' \
      "<header><h1>Telefonia / JRC PABX</h1><p>#{escape(@account_name)}</p></header><p>#{escape(NOTICE)}</p>#{sections}</html>"
  end

  def xlsx
    files = {}
    names = sheets.keys
    files['[Content_Types].xml'] = '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">' \
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>' \
      '<Default Extension="xml" ContentType="application/xml"/>' \
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>' +
      names.each_index.map { |i| "<Override PartName=\"/xl/worksheets/sheet#{i + 1}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.join + '</Types>'
    files['_rels/.rels'] = '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' \
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>'
    files['xl/workbook.xml'] = '<?xml version="1.0"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" ' \
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>' +
      names.each_with_index.map { |name, i| "<sheet name=\"#{escape(name)}\" sheetId=\"#{i + 1}\" r:id=\"rId#{i + 1}\"/>" }.join + '</sheets></workbook>'
    files['xl/_rels/workbook.xml.rels'] = '<?xml version="1.0"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">' +
      names.each_index.map { |i| "<Relationship Id=\"rId#{i + 1}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet#{i + 1}.xml\"/>" }.join + '</Relationships>'
    sheets.values.each_with_index { |rows, i| files["xl/worksheets/sheet#{i + 1}.xml"] = worksheet(rows) }
    archive(files)
  end

  private

  def sheets
    summary = METRICS.map { |key, label| [label, @view.summary[key]] }
    {
      'Resumo' => [['Conta', @account_name], ['Início', @report.selection['start_date']], ['Fim', @report.selection['end_date']],
                   ['Atualizado em', @report.result['fetched_at']], ['Fuso', @report.result['timezone']], ['Estado', @report.state],
                   ['Escopo', NOTICE]] + summary,
      'Colaboradores e ramais' => [['Ramal', 'Colaborador', 'Departamento', 'Registros', 'Atendidas', 'Taxa geral (%)', 'TMA (s)']] +
        @view.coverage.map do |entry|
          metrics = @view.summary['by_extension'].fetch(entry['extension'], {})
          [entry['extension'], entry['name'], entry['department'], entry['state'] == 'failed' ? nil : metrics.fetch('total', 0),
           metrics['answered'], metrics['answer_rate'], metrics['tma_seconds']]
        end,
      'Registros' => [COLUMNS.values] + @view.rows.map { |row| COLUMNS.keys.map { |key| value(key, row[key]) } },
      'Evolucao diaria' => timeline_sheet('by_day'), 'Por horario' => timeline_sheet('by_hour'),
      'Status e motivos' => [['Indicador', 'Valor original', 'Registros']] + %w[statuses reasons hangup_by].flat_map do |key|
        @view.summary[key].map { |name, count| [key, name, count] }
      end,
      'Consulta' => [['Ramal', 'Colaborador', 'Departamento', 'Estado', 'Registros', 'Diagnóstico']] +
        @view.coverage.map { |entry| %w[extension name department state count error].map { |key| entry[key] } }
    }
  end

  def timeline_sheet(key)
    [['Período', 'Registros', 'Atendidas', 'Recebidas', 'Realizadas', 'Internas', 'TMA (s)']] +
      @view.summary[key].map { |period, row| [period] + %w[total answered inbound outbound local tma_seconds].map { |field| row[field] } }
  end

  def cell(value)
    return value unless value.is_a?(String)

    value.match?(/\A[\s\u0000-\u001f]*[=+@-]/) ? "'#{value}" : value
  end

  def value(key, raw)
    %w[direction status termination hangup_by].include?(key) ? VALUES.fetch(raw, raw) : raw
  end

  def escape(value)
    CGI.escapeHTML(value.to_s.encode('UTF-8', invalid: :replace, undef: :replace).gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F]/, ''))
  end

  def worksheet(rows)
    '<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' \
      '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>' \
      '<cols><col min="1" max="30" width="24" customWidth="1"/></cols><sheetData>' + rows.each_with_index.map do |row, r|
        "<row r=\"#{r + 1}\">" + row.each_with_index.map do |value, c|
          column = +''
          n = c + 1
          while n.positive?
            n, digit = (n - 1).divmod(26)
            column.prepend((65 + digit).chr)
          end
          ref = "#{column}#{r + 1}"
          if value.is_a?(Numeric) && value.finite?
            "<c r=\"#{ref}\"><v>#{value}</v></c>"
          else
            "<c r=\"#{ref}\" t=\"inlineStr\"><is><t xml:space=\"preserve\">#{escape(value)}</t></is></c>"
          end
        end.join + '</row>'
      end.join + '</sheetData></worksheet>'
  end

  # Small uncompressed ZIP container using Ruby stdlib; worksheet values use
  # inline strings, never Excel formulas. No shell or external converter runs.
  def archive(files)
    body = +''.b
    directory = +''.b
    files.each do |path, xml|
      name = path.b
      bytes = xml.encode('UTF-8').b
      crc = Zlib.crc32(bytes)
      offset = body.bytesize
      body << [0x04034b50, 20, 0, 0, 0, 0, crc, bytes.bytesize, bytes.bytesize, name.bytesize, 0].pack('VvvvvvVVVvv') << name << bytes
      directory << [0x02014b50, 20, 20, 0, 0, 0, 0, crc, bytes.bytesize, bytes.bytesize, name.bytesize, 0, 0, 0, 0, 0, offset]
                   .pack('VvvvvvvVVVvvvvvVV') << name
    end
    body + directory + [0x06054b50, 0, 0, files.size, files.size, directory.bytesize, body.bytesize, 0].pack('VvvvvVVv')
  end
end
