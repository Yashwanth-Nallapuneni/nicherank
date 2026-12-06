# Caps how many paid Voyage calls one visitor can cause per minute, so a bot or someone
# refreshing new searches cannot run up the API bill or slow the site for everyone.
# Only new searches count: repeated ones are served from the query-embedding cache.
#
# Going over the cap raises Exceeded, a VoyageClient::Error, so callers take their existing
# fallback (keyword results on the rankings page, a notice on faculty search).
class VoyageQuota
  class Exceeded < VoyageClient::Error; end

  PER_MINUTE = 20
  # Own store: Rails.cache is a null store in tests, and counters should not evict cached embeddings.
  # Per process, which is enough for one web dyno.
  STORE = ActiveSupport::Cache::MemoryStore.new(size: 1.megabyte)

  def self.consume!(visitor)
    return if visitor.blank?

    count = STORE.increment(["voyage-calls", visitor, Time.now.to_i / 60], 1, expires_in: 2.minutes)
    raise Exceeded, "More than #{PER_MINUTE} new meaning searches this minute" if count > PER_MINUTE
  end

  def self.reset! = STORE.clear
end
