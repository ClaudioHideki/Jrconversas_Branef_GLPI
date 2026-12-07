require 'ssrf_filter'

# Same CDR contract for individual history and managerial reports. DNS is pinned
# by SsrfFilter, TLS is verified, redirects and unbounded responses are refused.
class Hodupbx::CallLogClient
  MAX_BYTES = 2.megabytes
  Response = Struct.new(:code, :parsed_response, keyword_init: true) do
    def success?
      code == 200
    end
  end

  def self.post(url, token:, extension:)
    body = +''.b
    code = nil
    SsrfFilter.post(url, body: { token_id: token, number: extension }.to_json,
                         headers: { 'Content-Type' => 'application/json', 'Accept' => 'application/json' }, max_redirects: 0,
                         http_options: { open_timeout: 3, read_timeout: 20, write_timeout: 10,
                                         verify_mode: OpenSSL::SSL::VERIFY_PEER }) do |response|
      code = response.code.to_i
      response.read_body do |chunk|
        body << chunk
        raise Hodupbx::CallHistoryService::Error.new('Resposta excede o limite', code: :response_too_large) if body.bytesize > MAX_BYTES
      end
    end
    Response.new(code: code, parsed_response: body)
  rescue SsrfFilter::Error, Resolv::ResolvError
    raise Hodupbx::CallHistoryService::Error.new('Destino não permitido', code: :unsafe_origin), cause: nil
  rescue Timeout::Error
    raise Hodupbx::CallHistoryService::Error.new('Tempo limite ao consultar o PABX', code: :timeout), cause: nil
  rescue SocketError, SystemCallError, IOError, OpenSSL::SSL::SSLError
    raise Hodupbx::CallHistoryService::Error.new('PABX indisponível', code: :unavailable), cause: nil
  end
end
