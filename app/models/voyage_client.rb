require "net/http"
require "json"

# Minimal client for Voyage AI's embeddings and rerank APIs (https://docs.voyageai.com/reference).
# Papers are embedded as "document", search boxes as "query"; both must use the same model and size.
class VoyageClient
  class Error < StandardError; end

  BASE = "https://api.voyageai.com/v1/".freeze
  MODEL = "voyage-4-lite"
  RERANK_MODEL = "rerank-2.5-lite"
  DIMENSIONS = 512
  RETRY_CODES = [429, 500, 502, 503, 504].freeze

  # One Array of DIMENSIONS floats per text, in input order.
  def self.embed(texts, input_type:, **options)
    results(call("embeddings", { input: texts, model: MODEL, input_type:, output_dimension: DIMENSIONS }, **options),
            texts.size, "embedding")
  end

  # One relevance score (0..1) per document, in input order.
  def self.rerank(query, documents, **options)
    results(call("rerank", { query:, documents:, model: RERANK_MODEL }, **options), documents.size, "relevance_score")
  end

  def self.results(data, count, field)
    values = data.sort_by { |d| d["index"] }.map { |d| d[field] }
    raise Error, "Voyage returned #{values.size} results for #{count} inputs" unless values.size == count && values.none?(&:nil?)

    values
  end

  # POSTs JSON to the endpoint and returns its "data" array, retrying rate limits and network failures.
  def self.call(endpoint, payload, timeout: 10, retries: 0)
    key = ENV["VOYAGE_API_KEY"].presence or raise Error, "VOYAGE_API_KEY is not set"
    attempt = 0
    begin
      attempt += 1
      response = post(URI("#{BASE}#{endpoint}"), payload.to_json, key, timeout)
      code = response.code.to_i
      raise RetryableError, "Voyage HTTP #{code}" if RETRY_CODES.include?(code)
      raise Error, "Voyage HTTP #{code}: #{response.body.to_s[0, 200]}" unless code == 200

      JSON.parse(response.body).fetch("data")
    # Timeout::Error covers Net::OpenTimeout/ReadTimeout; SystemCallError covers ECONNRESET/ECONNREFUSED; IOError covers EOFError.
    rescue RetryableError, Timeout::Error, SystemCallError, SocketError, IOError, OpenSSL::SSL::SSLError, Net::ProtocolError => e
      raise Error, e.message if attempt > retries

      sleep(2**attempt)
      retry
    rescue JSON::ParserError, KeyError, TypeError => e
      raise Error, "Unexpected Voyage response: #{e.message}"
    end
  end

  def self.post(uri, body, key, timeout)
    request = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Authorization" => "Bearer #{key}")
    request.body = body
    Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: timeout, read_timeout: timeout) do |http|
      http.request(request)
    end
  end
  private_class_method :results, :call, :post

  class RetryableError < Error; end
  private_constant :RetryableError
end
