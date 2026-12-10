require "base64"
require "http/client"
require "json"
require "placeos-driver/storage"
require "placeos-models/device_proxy"

require "./browser_function"
require "./http_digest"

module PlaceOS::Api
  # Builds and performs the upstream request for a `Model::DeviceProxy`.
  #
  # 1. the target is `scheme://host/path?query` from the client request
  # 2. client headers are forwarded, less anything that carries the caller's
  #    PlaceOS credential or is connection specific
  # 3. when the proxy has a `script` it runs in the headless browser and may
  #    add secrets (i.e. a fetched token) and replace parts of the request
  # 4. the proxy's `auth_type` is applied using the (merged) secrets
  class DeviceProxyRequest
    Log = ::Log.for(self)

    # hop-by-hop headers are connection specific and must not be forwarded
    HOP_BY_HOP_HEADERS = {
      "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
      "te", "trailer", "transfer-encoding", "upgrade",
    }

    # never forward the caller's PlaceOS credential (or cookies) to a device
    SKIP_REQUEST_HEADERS = HOP_BY_HOP_HEADERS + {"host", "cookie", "authorization", "x-api-key", "content-length"}

    # don't allow the device to set cookies on this domain
    SKIP_RESPONSE_HEADERS = HOP_BY_HOP_HEADERS + {"set-cookie"}

    # query params that carry the caller's PlaceOS credential
    SKIP_QUERY_PARAMS = {"bearer_token", "api-key"}

    MAX_REQUEST_BYTES = 10 * 1024 * 1024

    # host, optional port, or a bracketed IPv6 address
    HOST_PATTERN = /\A(?:[A-Za-z0-9._-]+|\[[0-9A-Fa-f:.]+\])(?::\d{1,5})?\z/

    getter proxy : ::PlaceOS::Model::DeviceProxy
    getter method : String
    getter uri : URI
    getter headers : HTTP::Headers
    getter body : String?

    @secrets : Hash(String, JSON::Any)

    # `path` is URL encoded and `query` is the raw query string, so the device
    # sees them as the client sent them.
    def initialize(
      @proxy : ::PlaceOS::Model::DeviceProxy,
      @method : String,
      scheme : String,
      host : String,
      path : String,
      query : String?,
      headers : HTTP::Headers = HTTP::Headers.new,
      @body : String? = nil,
    )
      @uri = self.class.target_uri(scheme, host, path, self.class.forwarded_query(query))
      @headers = self.class.forwarded_headers(headers)
      @secrets = proxy.secrets_json
      run_script(scheme, host, path, query) if proxy.script
      apply_auth
    end

    def self.target_uri(scheme : String, host : String, path : String, query : String?) : URI
      scheme = scheme.downcase
      raise AC::Route::Param::ValueError.new("scheme must be http or https", "scheme") unless scheme.in?("http", "https")
      raise AC::Route::Param::ValueError.new("invalid host", "host") unless HOST_PATTERN.matches?(host)

      path = "/#{path.lchop('/')}"
      raise AC::Route::Param::ValueError.new("invalid path", "path") if path.each_char.any? { |char| char.ascii_control? || char == ' ' }

      uri = URI.parse("#{scheme}://#{host}#{path}")
      uri.query = query.presence
      raise AC::Route::Param::ValueError.new("invalid host", "host") unless uri.host.presence && uri.user.nil?
      uri
    rescue URI::Error
      raise AC::Route::Param::ValueError.new("invalid host", "host")
    end

    # the raw query string without the caller's credential params
    def self.forwarded_query(query : String?) : String?
      return unless query
      query.split('&').reject { |pair|
        key = URI.decode_www_form(pair.partition('=')[0]) rescue pair
        pair.empty? || SKIP_QUERY_PARAMS.includes?(key)
      }.join('&').presence
    end

    def self.forwarded_headers(headers : HTTP::Headers) : HTTP::Headers
      forwarded = HTTP::Headers.new
      headers.each do |key, values|
        forwarded[key] = values unless SKIP_REQUEST_HEADERS.includes?(key.downcase)
      end
      forwarded
    end

    def self.response_headers(upstream : HTTP::Headers, & : String, Array(String) ->)
      upstream.each do |key, values|
        yield key, values unless SKIP_RESPONSE_HEADERS.includes?(key.downcase)
      end
    end

    # Script
    ###############################################################################################

    # What the script receives as `context`
    def script_context(scheme : String, host : String, path : String, query : String?)
      params = URI::Params.parse(self.class.forwarded_query(query) || "")
      {
        secrets: @secrets,
        request: {
          method: method,
          scheme: scheme.downcase,
          host:   host,
          path:   "/#{path.lchop('/')}",
          query:  params.to_h,
        },
      }
    end

    # The script returns `{ttl?: seconds, secrets?: {...}, request?: {url?, method?, headers?, body?}}`
    #
    # A `ttl` above 0 caches the output in redis for that many seconds and it
    # is reused for every request through the proxy, whatever the host, so a
    # script whose output depends on the request should leave it at 0.
    private def run_script(scheme : String, host : String, path : String, query : String?) : Nil
      output = cached_output || begin
        result = BrowserFunction.run(proxy.script.as(String), script_context(scheme, host, path, query))
        fresh = result.as_h? || raise Error::BadGateway.new("script must return an object")
        cache_output(fresh)
        fresh
      end

      if secrets = output["secrets"]?
        additions = secrets.as_h? || raise Error::BadGateway.new("script secrets must be an object")
        @secrets = @secrets.merge(additions)
      end

      request = output["request"]?
      return unless request
      changes = request.as_h? || raise Error::BadGateway.new("script request must be an object")

      if url = changes["url"]?
        replacement = url.as_s? ? (URI.parse(url.as_s) rescue nil) : nil
        unless replacement && replacement.scheme.in?("http", "https") && replacement.host.presence && replacement.user.nil?
          raise Error::BadGateway.new("script request url must be an absolute http(s) URL")
        end
        @uri = replacement
      end

      if verb = changes["method"]?
        @method = verb.as_s?.try(&.upcase).presence || raise Error::BadGateway.new("script request method must be a string")
      end

      if extra = changes["headers"]?
        values = extra.as_h? || raise Error::BadGateway.new("script request headers must be an object")
        values.each do |key, value|
          @headers[key] = value.as_s? || raise Error::BadGateway.new("script request header #{key} must be a string")
        end
      end

      if changes.has_key?("body")
        content = changes["body"]
        @body = content.raw.nil? ? nil : (content.as_s? || raise Error::BadGateway.new("script request body must be a string"))
      end
    end

    # Script cache
    ###############################################################################################

    def self.cache_key(proxy : ::PlaceOS::Model::DeviceProxy) : String
      "proxy-#{proxy.id}"
    end

    # Drops the cached script output, i.e. when the proxy changes
    def self.clear_cache(proxy : ::PlaceOS::Model::DeviceProxy) : Nil
      ::PlaceOS::Driver::RedisStorage.with_redis(&.del(cache_key(proxy)))
    rescue error
      Log.warn(exception: error) { "failed to clear the script cache of device proxy #{proxy.slug}" }
    end

    # a cache failure costs a script run, it shouldn't fail the request
    private def cached_output : Hash(String, JSON::Any)?
      cached = ::PlaceOS::Driver::RedisStorage.with_redis(&.get(self.class.cache_key(proxy)))
      JSON.parse(cached).as_h? if cached
    rescue error
      Log.warn(exception: error) { "failed to read the script cache of device proxy #{proxy.slug}" }
      nil
    end

    private def cache_output(output : Hash(String, JSON::Any)) : Nil
      ttl = script_ttl(output["ttl"]?)
      return if ttl.zero?

      begin
        ::PlaceOS::Driver::RedisStorage.with_redis(&.set(self.class.cache_key(proxy), output.to_json, ex: ttl))
      rescue error
        Log.warn(exception: error) { "failed to cache the script output of device proxy #{proxy.slug}" }
      end
    end

    # seconds, 0 (the default) means no cache
    private def script_ttl(value : JSON::Any?) : Int32
      return 0 if value.nil? || value.raw.nil?
      seconds = value.as_i64? || value.as_f?.try(&.to_i64)
      raise Error::BadGateway.new("script ttl must be a number of seconds") if seconds.nil? || seconds.negative?
      seconds.clamp(0_i64, Int32::MAX.to_i64).to_i
    end

    # Authentication
    ###############################################################################################

    private def secret(key : String) : String
      value = @secrets[key]?
      text = value.try { |val| val.as_s? || (val.raw.nil? ? nil : val.to_json) }
      text.presence || raise Error::BadGateway.new("device proxy #{proxy.slug} has no #{key} secret")
    end

    private def apply_auth : Nil
      case proxy.auth_type
      in .none?, .digest?
        # digest answers the device's challenge, see `perform`
      in .basic?
        @headers["Authorization"] = "Basic #{Base64.strict_encode("#{secret("username")}:#{secret("password")}")}"
      in .bearer?
        @headers["Authorization"] = "Bearer #{secret("token")}"
      in .header?
        @headers[secret("header")] = secret("value")
      in .query_param?
        param = URI::Params.encode({secret("param") => secret("value")})
        @uri.query = [@uri.query.presence, param].compact.join('&')
      end
    end

    # Upstream
    ###############################################################################################

    # Performs the request, answering a digest challenge when the proxy uses
    # digest authentication. Redirects are returned, not followed.
    def perform(& : HTTP::Client::Response ->)
      challenge = nil
      exec(@headers) do |response|
        if proxy.auth_type.digest? && response.status.unauthorized? && (found = HttpDigest.challenge(response.headers))
          challenge = found
        else
          yield response
          return
        end
      end

      challenged = @headers.dup
      challenged["Authorization"] = HttpDigest.authorization(challenge.as(Hash(String, String)), method, uri.request_target, secret("username"), secret("password"))
      exec(challenged) { |response| yield response }
    end

    private def exec(headers : HTTP::Headers, & : HTTP::Client::Response ->)
      tls = if uri.scheme == "https"
              proxy.verify_tls ? OpenSSL::SSL::Context::Client.new : OpenSSL::SSL::Context::Client.insecure
            end
      client = HTTP::Client.new(uri, tls: tls)
      # pass the body through as the device encoded it
      client.compress = false
      client.connect_timeout = 10.seconds
      client.read_timeout = 60.seconds
      begin
        client.exec(HTTP::Request.new(method, uri.request_target, headers, body)) { |response| yield response }
      rescue error : IO::TimeoutError
        raise Error::GatewayTimeout.new("device did not respond in time")
      rescue error : Socket::Error | OpenSSL::Error
        Log.warn(exception: error) { "device proxy #{proxy.slug} could not reach #{uri.host}" }
        raise Error::BadGateway.new("device unreachable")
      ensure
        client.close
      end
    end
  end
end
