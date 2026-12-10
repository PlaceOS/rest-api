require "digest/md5"
require "digest/sha256"
require "random/secure"

module PlaceOS::Api
  # HTTP digest access authentication (RFC 7616), client side.
  #
  # Supports MD5 and SHA-256, their `-sess` variants, and `qop=auth`
  # (or no qop, RFC 2069). `auth-int` is not supported.
  module HttpDigest
    # Parameters of a `WWW-Authenticate: Digest ...` challenge, keys lowercased
    def self.parse_challenge(header : String) : Hash(String, String)?
      scheme, _, rest = header.strip.partition(/\s+/)
      return unless scheme.compare("digest", case_insensitive: true).zero?

      params = {} of String => String
      rest.scan(/([A-Za-z0-9_-]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^,\s]*))/) do |match|
        value = match[2]?.try(&.gsub(/\\(.)/, "\\1")) || match[3]? || ""
        params[match[1].downcase] = value
      end
      params if params["nonce"]? && params["realm"]?
    end

    # The first supported digest challenge of a response, if any
    def self.challenge(headers : HTTP::Headers) : Hash(String, String)?
      headers.get?("WWW-Authenticate").try &.each do |header|
        if (params = parse_challenge(header)) && hasher(params["algorithm"]?)
          qop = params["qop"]?
          next if qop && !qop.split(',').map(&.strip).includes?("auth")
          return params
        end
      end
      nil
    end

    # The `Authorization` header value answering `challenge`
    def self.authorization(
      challenge : Hash(String, String),
      method : String,
      uri : String,
      username : String,
      password : String,
      cnonce : String = Random::Secure.hex(8),
      nc : Int32 = 1,
    ) : String
      algorithm = challenge["algorithm"]? || "MD5"
      hash = hasher(algorithm) || raise ArgumentError.new("unsupported digest algorithm #{algorithm}")
      realm = challenge["realm"]
      nonce = challenge["nonce"]
      qop = "auth" if challenge["qop"]?
      count = nc.to_s(16).rjust(8, '0')

      ha1 = hash.call("#{username}:#{realm}:#{password}")
      ha1 = hash.call("#{ha1}:#{nonce}:#{cnonce}") if algorithm.downcase.ends_with?("-sess")
      ha2 = hash.call("#{method.upcase}:#{uri}")
      response = if qop
                   hash.call("#{ha1}:#{nonce}:#{count}:#{cnonce}:#{qop}:#{ha2}")
                 else
                   hash.call("#{ha1}:#{nonce}:#{ha2}")
                 end

      parts = [
        %(username="#{quote(username)}"),
        %(realm="#{quote(realm)}"),
        %(nonce="#{quote(nonce)}"),
        %(uri="#{quote(uri)}"),
        %(algorithm=#{algorithm}),
        %(response="#{response}"),
      ]
      if qop
        parts << "qop=#{qop}"
        parts << "nc=#{count}"
        parts << %(cnonce="#{cnonce}")
      end
      if opaque = challenge["opaque"]?
        parts << %(opaque="#{quote(opaque)}")
      end
      "Digest #{parts.join(", ")}"
    end

    private def self.hasher(algorithm : String?) : Proc(String, String)?
      case (algorithm || "MD5").downcase
      when "md5", "md5-sess"         then ->(value : String) { Digest::MD5.hexdigest(value) }
      when "sha-256", "sha-256-sess" then ->(value : String) { Digest::SHA256.hexdigest(value) }
      end
    end

    private def self.quote(value : String) : String
      value.gsub(/(["\\])/, "\\\\\\1")
    end
  end
end
