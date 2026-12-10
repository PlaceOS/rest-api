require "./application"
require "../utilities/device_proxy_request"
require "../utilities/group_permissions"
require "../utilities/image_payload"

module PlaceOS::Api
  @[AC::MCP(hide: true)]
  class UrlProxy < Application
    include Utils::GroupPermissions

    base "/api/engine/v2/proxy"

    # no auth required for the URL proxy, abuse protections are handled separately
    skip_action :authorize!, only: [:proxy]
    skip_action :set_user_id, only: [:proxy]

    # hop-by-hop headers are connection specific and must not be forwarded
    HOP_BY_HOP_HEADERS = DeviceProxyRequest::HOP_BY_HOP_HEADERS

    # `Host` is set by the HTTP client for the upstream URI and forwarding
    # `Cookie` would leak this domain's cookies to the remote server
    SKIP_REQUEST_HEADERS = HOP_BY_HOP_HEADERS + {"host", "cookie", "content-length"}

    # don't allow the remote server to set cookies on this domain
    SKIP_RESPONSE_HEADERS = DeviceProxyRequest::SKIP_RESPONSE_HEADERS

    # proxy the request to the provided URL, forwarding request headers
    # and streaming the remote content back to the client
    @[AC::Route::GET("/")]
    def proxy(
      @[AC::Param::Info(description: "the fully qualified URL to be proxied", example: "https://example.com/image.png")]
      url : String,
    ) : Nil
      uri = URI.parse(url) rescue nil
      unless uri && uri.scheme.in?({"http", "https"}) && uri.host.presence
        raise AC::Route::Param::ValueError.new("a fully qualified http(s) URL is required", "url")
      end

      headers = HTTP::Headers.new
      request.headers.each do |key, values|
        headers[key] = values unless SKIP_REQUEST_HEADERS.includes?(key.downcase)
      end

      @__render_called__ = true

      HTTP::Client.get(url, headers: headers) do |upstream_response|
        # Set the response status code
        response.status_code = upstream_response.status_code

        # Copy headers from the upstream response, excluding hop-by-hop headers
        upstream_response.headers.each do |key, value|
          response.headers[key] = value unless SKIP_RESPONSE_HEADERS.includes?(key.downcase)
        end

        # Stream the response body directly to the client
        if body_io = upstream_response.body_io?
          IO.copy(body_io, response)
        else
          response.print upstream_response.body
        end
      end
    end

    # Device proxy
    ###############################################################################################

    # Device proxies hand out stored device credentials, so they are limited to
    # admins, support and "support" subsystem users. Proxies have no zones, a
    # support grant on any zone is enough: Read for GET, Operate otherwise.
    #
    # `device_image` runs these itself, so `Systems#camera` gets the same checks.
    @[AC::Route::Filter(:before_action, only: [:device])]
    protected def check_device_proxy_access
      read_only = request.method.in?("GET", "HEAD")
      if read_only
        can_read
      else
        can_write
      end

      raise Error::Forbidden.new if user_token.guest_scope?
      return if user_support?

      # like systems: reading needs Read, anything that can change a device needs Operate
      required = read_only ? ::PlaceOS::Model::Permissions::Read : ::PlaceOS::Model::Permissions::Operate
      support = subsystem_zone_permissions(SUPPORT_SUBSYSTEM)
      allowed = support.values.any? { |perms| perms.manage? || (perms & required) != ::PlaceOS::Model::Permissions::None }
      raise Error::Forbidden.new unless allowed
    end

    @[AC::Route::Filter(:before_action, only: [:device])]
    protected def find_device_proxy(
      @[AC::Param::Info(description: "the device proxy slug, unique within this domain", example: "sony-cam")]
      slug : String,
    )
      authority = current_authority || raise Error::NotFound.new("device proxy not found")
      Log.context.set(device_proxy: slug)
      @device_proxy = ::PlaceOS::Model::DeviceProxy.find_by_slug(authority.id.as(String), slug)
      raise Error::NotFound.new("device proxy not found") unless @device_proxy
    end

    getter! device_proxy : ::PlaceOS::Model::DeviceProxy

    # Proxies the request to a device, authenticating with the device proxy's
    # stored credentials. The status, headers and body are streamed back.
    # Request headers are forwarded, less the caller's PlaceOS credentials.
    @[AC::Route::GET("/device/:slug/:scheme/:host/*:path")]
    @[AC::Route::POST("/device/:slug/:scheme/:host/*:path")]
    @[AC::Route::PUT("/device/:slug/:scheme/:host/*:path")]
    @[AC::Route::PATCH("/device/:slug/:scheme/:host/*:path")]
    @[AC::Route::DELETE("/device/:slug/:scheme/:host/*:path")]
    def device(
      @[AC::Param::Info(description: "the device protocol, http or https", example: "https")]
      scheme : String,
      @[AC::Param::Info(description: "the device address, with an optional port", example: "192.168.1.50:8443")]
      host : String,
      @[AC::Param::Info(description: "the path on the device", example: "axis-cgi/jpg/image.cgi")]
      path : String = "",
    ) : Nil
      upstream = DeviceProxyRequest.new(
        device_proxy, request.method, scheme, host, upstream_path(path), request.query,
        request.headers, request_body
      )

      upstream.perform do |upstream_response|
        @__render_called__ = true
        response.status_code = upstream_response.status_code
        DeviceProxyRequest.response_headers(upstream_response.headers) do |key, values|
          response.headers[key] = values
        end

        if body_io = upstream_response.body_io?
          IO.copy(body_io, response) unless @__head_request__
        else
          response.print upstream_response.body
        end
      end
    end

    # Fetches a JPEG, PNG, GIF or WebP from a device, up to 5 MiB, using a
    # device proxy's stored credentials. Takes the same parameters as the
    # device route and returns the image directly to MCP clients.
    @[AC::MCP(hide: false, behaviour: :read_only)]
    @[AC::Route::GET("/image/:slug/:scheme/:host/*:path")]
    def fetch_image(
      @[AC::Param::Info(description: "the device proxy slug, unique within this domain", example: "sony-cam")]
      slug : String,
      @[AC::Param::Info(description: "the device protocol, http or https", example: "https")]
      scheme : String,
      @[AC::Param::Info(description: "the device address, with an optional port", example: "192.168.1.50")]
      host : String,
      @[AC::Param::Info(description: "the path of the image on the device", example: "axis-cgi/jpg/image.cgi")]
      path : String = "",
    ) : ImagePayload?
      bytes, mime_type = device_image(slug, scheme, host, path, request.query)
      respond_with_image(bytes, mime_type)
    end

    # The image `fetch_image` returns, with the same access checks, without
    # rendering it. `Systems#camera` calls this for feeds on the image or
    # device routes: `UrlProxy.new(context, :fetch_image).device_image(...)`
    def device_image(slug : String, scheme : String, host : String, path : String, query : String?) : {Bytes, String}
      check_device_proxy_access
      find_device_proxy(slug)

      headers = HTTP::Headers{"Accept" => "image/jpeg, image/png, image/gif, image/webp"}
      upstream = DeviceProxyRequest.new(device_proxy, "GET", scheme, host, upstream_path(path), query, headers)

      bytes = Bytes.empty
      upstream.perform do |upstream_response|
        raise Error::NotFound.new("device returned HTTP 404") if upstream_response.status.not_found?
        raise Error::BadGateway.new("device returned HTTP #{upstream_response.status_code}") unless upstream_response.success?

        buffer = IO::Memory.new
        source = upstream_response.body_io? || IO::Memory.new(upstream_response.body)
        copied = IO.copy(source, buffer, ImagePayload::MAX_BYTES + 1)
        raise Error::BadGateway.new("device image is larger than 5 MiB") if copied > ImagePayload::MAX_BYTES
        bytes = buffer.to_slice
      end

      mime_type = ImagePayload.mime_type(bytes)
      raise Error::BadGateway.new("device did not return a JPEG, PNG, GIF or WebP image") unless mime_type
      {bytes, mime_type}
    end

    # The device proxy a camera feed URL points at, as `device_image` arguments:
    # `{slug, scheme, host, path, query}`. The URL must be HTTPS on
    # `authority_host` and use the device or image route. Nil otherwise.
    def self.device_image_target(url : String, authority_host : String?) : {String, String, String, String, String?}?
      uri = URI.parse(url)
      return unless uri.scheme == "https" && uri.host.try(&.downcase) == authority_host.try(&.downcase)
      return unless uri.port.in?(nil, 443) && uri.user.nil? && uri.password.nil?

      match = DEVICE_IMAGE_TARGET.match(uri.path)
      return unless match
      {URI.decode(match[1]), URI.decode(match[2]), URI.decode(match[3]), match[4]? || "", uri.query.presence}
    rescue URI::Error | ArgumentError
      nil
    end

    DEVICE_IMAGE_TARGET = %r{\A#{Regex.escape(base_route.rstrip('/'))}/(?:device|image)/([^/]+)/([^/]+)/([^/]+)(?:/(.*))?\z}

    # The router passes the glob through raw when it contains an escape and
    # decoded otherwise (and MCP calls are always decoded)
    private def upstream_path(path : String) : String
      path.includes?('%') ? path : URI.encode_path(path)
    end

    private def request_body : String?
      return if request.method.in?("GET", "HEAD")
      io = request.body
      return unless io

      buffer = IO::Memory.new
      copied = IO.copy(io, buffer, DeviceProxyRequest::MAX_REQUEST_BYTES + 1)
      raise Error::NotAcceptable.new("request body is larger than 10 MiB") if copied > DeviceProxyRequest::MAX_REQUEST_BYTES
      buffer.to_s
    end
  end
end
