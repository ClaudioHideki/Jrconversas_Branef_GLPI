# frozen_string_literal: true

module JrcServiceDesk::Glpi::SentimentEvidence
  EMAIL = /[[:alnum:]._%+\-]+@[[:alnum:]\-]+(?:\.[[:alnum:]\-]+)+/i
  DOCUMENT = /(?<!\d)(?:\d{2}\.?\d{3}\.?\d{3}\/?\d{4}-?\d{2}|\d{3}\.?\d{3}\.?\d{3}-?\d{2})(?!\d)/
  PHONE = /(?<!\d)(?:\+?55[ .-]*)?(?:\(\d{2}\)|\d{2})[ .-]*9?\d{4}[ .-]?\d{4}(?!\d)/
  COURTESY = /\b(?:bom dia|boa tarde|boa noite|por favor|por gentileza|obrigad[oa]|agrade[cç](?:o|emos)|desculp[ae]|lamento|lamentamos|a disposicao)\b/
  WRITING = /\p{L} +[,.!?]|[!?]{2,}/

  def self.mask(text)
    text.gsub(EMAIL, '[e-mail]').gsub(DOCUMENT, '[documento]').gsub(PHONE, '[telefone]')
  end

  def self.author_records(rows)
    rows.map do |row|
      facts = row.slice(:id, :role, :author_id, :occurred_at)
      next facts unless row[:role] == 'operator' && row[:id].start_with?('ITIL') && row[:content].strip.length >= 20

      normalized = row[:content].unicode_normalize(:nfd).gsub(/\p{Mn}/, '').downcase
      facts.merge(courtesy_signal: COURTESY.match?(normalized), writing_review: WRITING.match?(row[:content]))
    end
  end
end
