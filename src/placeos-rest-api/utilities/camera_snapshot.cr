require "http/client"

module PlaceOS::Api
  module CameraSnapshot
    MAX_BYTES      = 5 * 1024 * 1024
    PROXY_PATH     = %r{\A/proxy_[^/]+/https?/[^/]+(?:/.*)?\z}
    JPEG_SIGNATURE = Bytes[0xff, 0xd8, 0xff]
    PNG_SIGNATURE  = Bytes[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

    def self.fetch(url : String, authority_host : String, token : String) : {Bytes, String}
      uri = proxy_uri(url, authority_host)
      headers = HTTP::Headers{
        "Authorization" => "Bearer #{token}",
        "Accept"        => "image/jpeg, image/png",
      }

      HTTP::Client.new(uri) do |client|
        client.connect_timeout = 5.seconds
        client.read_timeout = 10.seconds

        # A redirect must never carry the caller's credential to a second URL.
        client.get(uri.request_target, headers: headers) do |upstream|
          case upstream.status
          when .forbidden?
            raise Error::Forbidden.new("camera proxy denied access")
          when .success?
            buffer = IO::Memory.new
            copied = IO.copy(upstream.body_io, buffer, MAX_BYTES + 1)
            raise Error::BadGateway.new("camera snapshot is larger than 5 MiB") if copied > MAX_BYTES

            bytes = buffer.to_slice
            {bytes, mime_type(bytes)}
          else
            raise Error::BadGateway.new("camera proxy returned HTTP #{upstream.status_code}")
          end
        end
      end
    rescue IO::TimeoutError
      raise Error::GatewayTimeout.new("camera proxy did not respond in time")
    rescue IO::Error | OpenSSL::Error
      raise Error::BadGateway.new("camera proxy unavailable")
    end

    private def self.proxy_uri(url : String, authority_host : String) : URI
      uri = URI.parse(url)
      path = URI.decode(uri.path)
      valid_proxy = uri.scheme == "https" && uri.host.try(&.downcase) == authority_host &&
                    uri.port.in?(nil, 443) && uri.user.nil? && uri.password.nil? &&
                    !url.each_byte.any? { |byte| byte <= 0x20 || byte == 0x7f } &&
                    path.valid_encoding? && !path.includes?('\\') &&
                    !path.split('/').any?(&.in?(".", "..")) && PROXY_PATH.matches?(path)
      raise Error::BadGateway.new("camera feed must use this authority's HTTPS device proxy") unless valid_proxy
      uri
    rescue URI::Error | ArgumentError
      raise Error::BadGateway.new("camera feed must use this authority's HTTPS device proxy")
    end

    private def self.mime_type(bytes : Bytes) : String
      return "image/jpeg" if bytes.size >= JPEG_SIGNATURE.size && bytes[0, JPEG_SIGNATURE.size] == JPEG_SIGNATURE
      return "image/png" if bytes.size >= PNG_SIGNATURE.size && bytes[0, PNG_SIGNATURE.size] == PNG_SIGNATURE

      raise Error::BadGateway.new("camera proxy did not return a JPEG or PNG image")
    end
  end
end
