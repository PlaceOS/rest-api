require "../helper"

module PlaceOS::Api
  describe "UrlProxy device proxy", tags: "device_proxy" do
    browser = /browser:3000\/chromium\/function/

    localhost = -> { Model::Authority.find_by_domain("localhost").not_nil! }

    # `DeviceProxyRequest` streams the reply, so stubs need a `body_io`
    respond = ->(status : Int32, body : String, headers : HTTP::Headers) {
      HTTP::Client::Response.new(status, headers: headers, body_io: IO::Memory.new(body))
    }

    create_proxy = ->(auth_type : Model::DeviceProxy::AuthType, secrets : Hash(String, String), script : String?) {
      row = Model::DeviceProxy.new
      row.authority_id = localhost.call.id.as(String)
      row.slug = "cam-#{Random.new.hex(4)}"
      row.name = "Camera"
      row.auth_type = auth_type
      row.secrets_json = secrets.transform_values { |value| JSON::Any.new(value) }
      row.script = script
      row.save!
    }

    basic_proxy = -> { create_proxy.call(Model::DeviceProxy::AuthType::Basic, {"username" => "cam-user", "password" => "cam-pass"}, nil) }

    device_path = ->(proxy : Model::DeviceProxy, rest : String) { "#{UrlProxy.base_route}/device/#{proxy.slug}/#{rest}" }
    image_path = ->(proxy : Model::DeviceProxy, rest : String) { "#{UrlProxy.base_route}/image/#{proxy.slug}/#{rest}" }

    # a fresh user of the localhost domain, so grants don't leak between examples
    user_headers = ->(support : Bool) {
      user = Model::Generator.user(localhost.call, support: support, admin: false).save!
      {user, Spec::Tenancy.headers(user)}
    }

    grant_support = ->(user : Model::User, subsystem : String, permissions : Model::Permissions) {
      group = Model::Generator.group(authority: localhost.call, subsystems: [subsystem]).save!
      Model::Generator.group_user(user: user, group: group, permissions: permissions).save!
      zone = Model::Generator.zone.save!
      Model::Generator.group_zone(group: group, zone: zone, permissions: permissions).save!
    }

    before_each do
      # creates the localhost authority
      Spec::Authentication.headers
      Model::DeviceProxy.clear
      WebMock.allow_net_connect = false
    end

    describe "GET /device/:slug/:scheme/:host/*path" do
      it "proxies with basic auth and never forwards the caller's credentials" do
        proxy = basic_proxy.call
        # authenticated by API key (the JWT case is covered by the auth type specs).
        # API keys default to User permissions, whatever their owner's role.
        user, _ = Spec::Authentication.authentication
        key = Model::ApiKey.new(name: "device-proxy-#{Random.new.hex(4)}")
        key.user = user
        key.permissions = Model::UserJWT::Permissions::Admin
        key.x_api_key
        key.save!
        headers = HTTP::Headers{
          "Host"            => "localhost",
          "X-API-Key"       => key.x_api_key.not_nil!,
          "Cookie"          => "bearer_token=abc; session=local",
          "X-Custom-Header" => "custom",
        }

        upstream = WebMock.stub(:get, "https://10.0.0.8/axis-cgi/jpg/image.cgi?camera=1&resolution=1280x720").to_return do |request|
          request.headers["Authorization"].should eq "Basic #{Base64.strict_encode("cam-user:cam-pass")}"
          request.headers["Cookie"]?.should be_nil
          request.headers["X-API-Key"]?.should be_nil
          request.headers["X-Custom-Header"].should eq "custom"
          request.headers["Host"].should eq "10.0.0.8"
          request.query.should eq "camera=1&resolution=1280x720"
          respond.call(200, "image-bytes", HTTP::Headers{
            "Content-Type" => "image/jpeg",
            "ETag"         => %("abc"),
            "Set-Cookie"   => "device=1",
          })
        end

        result = client.get(device_path.call(proxy, "https/10.0.0.8/axis-cgi/jpg/image.cgi?camera=1&bearer_token=secret&resolution=1280x720"), headers: headers)

        result.status_code.should eq 200
        result.body.should eq "image-bytes"
        result.headers["Content-Type"].should eq "image/jpeg"
        result.headers["ETag"].should eq %("abc")
        result.headers["Set-Cookie"]?.should be_nil
        upstream.calls.should eq 1
      end

      it "applies bearer, header and query param authentication" do
        headers = Spec::Authentication.headers
        cases = [
          {Model::DeviceProxy::AuthType::Bearer, {"token" => "tok"}, ->(request : HTTP::Request) { request.headers["Authorization"].should eq "Bearer tok" }},
          {Model::DeviceProxy::AuthType::Header, {"header" => "x-auth-apikey", "value" => "key"}, ->(request : HTTP::Request) {
            request.headers["x-auth-apikey"].should eq "key"
            request.headers["Authorization"]?.should be_nil
          }},
          {Model::DeviceProxy::AuthType::QueryParam, {"param" => "api_key", "value" => "k&v"}, ->(request : HTTP::Request) {
            request.query_params["api_key"].should eq "k&v"
            request.query_params["size"].should eq "1"
            request.headers["Authorization"]?.should be_nil
          }},
          {Model::DeviceProxy::AuthType::None, Hash(String, String).new, ->(request : HTTP::Request) { request.headers["Authorization"]?.should be_nil }},
        ]

        cases.each do |(auth_type, secrets, check)|
          proxy = create_proxy.call(auth_type, secrets, nil)
          upstream = WebMock.stub(:get, /device\.test\/#{proxy.slug}/).to_return do |request|
            check.call(request)
            respond.call(200, "ok", HTTP::Headers.new)
          end

          result = client.get(device_path.call(proxy, "https/device.test/#{proxy.slug}?size=1"), headers: headers)
          result.status_code.should eq 200
          upstream.calls.should eq 1
        end
      end

      it "answers a digest challenge" do
        proxy = create_proxy.call(Model::DeviceProxy::AuthType::Digest, {"username" => "admin", "password" => "s3cret"}, nil)
        attempts = [] of String?
        upstream = WebMock.stub(:get, "https://10.0.0.9/oneshotimage2").to_return do |request|
          header = request.headers["Authorization"]?
          attempts << header
          if header.nil?
            respond.call(401, "", HTTP::Headers{"WWW-Authenticate" => %(Digest realm="cam", nonce="n0nce", qop="auth", opaque="op")})
          else
            fields = header.scan(/(\w+)=(?:"([^"]*)"|([^,\s]*))/).to_h { |match| {match[1], match[2]? || match[3]? || ""} }
            ha1 = Digest::MD5.hexdigest("admin:cam:s3cret")
            ha2 = Digest::MD5.hexdigest("GET:/oneshotimage2")
            fields["uri"].should eq "/oneshotimage2"
            fields["opaque"].should eq "op"
            fields["response"].should eq Digest::MD5.hexdigest("#{ha1}:n0nce:#{fields["nc"]}:#{fields["cnonce"]}:auth:#{ha2}")
            respond.call(200, "snapshot", HTTP::Headers.new)
          end
        end

        result = client.get(device_path.call(proxy, "https/10.0.0.9/oneshotimage2"), headers: Spec::Authentication.headers)

        result.status_code.should eq 200
        result.body.should eq "snapshot"
        upstream.calls.should eq 2
        attempts.first.should be_nil
      end

      it "returns a device's 401 when it doesn't offer a digest challenge" do
        proxy = create_proxy.call(Model::DeviceProxy::AuthType::Digest, {"username" => "admin", "password" => "s3cret"}, nil)
        upstream = WebMock.stub(:get, "https://10.0.0.9/snap").to_return do
          respond.call(401, "denied", HTTP::Headers{"WWW-Authenticate" => %(Basic realm="cam")})
        end

        result = client.get(device_path.call(proxy, "https/10.0.0.9/snap"), headers: Spec::Authentication.headers)
        result.status_code.should eq 401
        result.body.should eq "denied"
        upstream.calls.should eq 1
      end

      it "proxies other methods with their body, ports and http" do
        proxy = basic_proxy.call
        upstream = WebMock.stub(:post, "http://10.0.0.9:8080/api/ptz").to_return do |request|
          WebMock.body(request).should eq %({"pan":10})
          request.headers["Content-Type"].should eq "application/json"
          request.headers["Host"].should eq "10.0.0.9:8080"
          respond.call(201, "moved", HTTP::Headers.new)
        end

        result = client.post(device_path.call(proxy, "http/10.0.0.9:8080/api/ptz"), headers: Spec::Authentication.headers, body: %({"pan":10}))
        result.status_code.should eq 201
        result.body.should eq "moved"
        upstream.calls.should eq 1
      end

      it "proxies the device root and keeps path encoding" do
        proxy = basic_proxy.call
        paths = [] of String
        upstream = WebMock.stub(:get, /10\.0\.0\.8/).to_return do |request|
          paths << request.path
          respond.call(200, "ok", HTTP::Headers.new)
        end

        headers = Spec::Authentication.headers
        client.get(device_path.call(proxy, "https/10.0.0.8"), headers: headers).status_code.should eq 200
        client.get(device_path.call(proxy, "https/10.0.0.8/snapshots/front%20door.jpg"), headers: headers).status_code.should eq 200
        client.get(device_path.call(proxy, "https/10.0.0.8/a/b/"), headers: headers).status_code.should eq 200

        paths.should eq ["/", "/snapshots/front%20door.jpg", "/a/b"]
        upstream.calls.should eq 3
      end

      it "passes redirects through rather than following them" do
        proxy = basic_proxy.call
        upstream = WebMock.stub(:get, "https://10.0.0.8/old").to_return do
          respond.call(302, "", HTTP::Headers{"Location" => "https://elsewhere.test/new"})
        end

        result = client.get(device_path.call(proxy, "https/10.0.0.8/old"), headers: Spec::Authentication.headers)
        result.status_code.should eq 302
        result.headers["Location"].should eq "https://elsewhere.test/new"
        upstream.calls.should eq 1
      end

      it "rejects bad schemes and hosts" do
        proxy = basic_proxy.call
        headers = Spec::Authentication.headers
        ["ftp/10.0.0.8/x", "https/user@10.0.0.8/x", "https/10.0.0.8%2Fx/y", "https/bad%20host/x"].each do |rest|
          client.get(device_path.call(proxy, rest), headers: headers).status_code.should eq 400
        end
      end

      it "returns 404 for unknown slugs and other domains' proxies" do
        headers = Spec::Authentication.headers
        client.get("#{UrlProxy.base_route}/device/missing/https/10.0.0.8/x", headers: headers).status_code.should eq 404

        other = Model::Generator.authority(domain: "http://proxy-#{Random.new.hex(4)}.test").save!
        row = Model::DeviceProxy.new
        row.authority_id = other.id.as(String)
        row.slug = "elsewhere"
        row.name = "Elsewhere"
        row.save!
        client.get("#{UrlProxy.base_route}/device/elsewhere/https/10.0.0.8/x", headers: headers).status_code.should eq 404
      ensure
        other.try &.destroy
      end

      it "maps unreachable and slow devices to gateway errors" do
        proxy = basic_proxy.call
        headers = Spec::Authentication.headers
        WebMock.stub(:get, "https://10.0.0.8/down").to_return { raise Socket::ConnectError.new("refused") }
        WebMock.stub(:get, "https://10.0.0.8/slow").to_return { raise IO::TimeoutError.new("slow") }

        client.get(device_path.call(proxy, "https/10.0.0.8/down"), headers: headers).status_code.should eq 502
        client.get(device_path.call(proxy, "https/10.0.0.8/slow"), headers: headers).status_code.should eq 504
      end
    end

    describe "access" do
      it "allows admins and support users" do
        proxy = basic_proxy.call
        upstream = WebMock.stub(:get, "https://10.0.0.8/x").to_return { respond.call(200, "ok", HTTP::Headers.new) }

        client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: Spec::Authentication.headers(sys_admin: true, support: false)).status_code.should eq 200
        _, support = user_headers.call(true)
        client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: support).status_code.should eq 200
        upstream.calls.should eq 2
      end

      it "allows users with a support subsystem grant" do
        proxy = basic_proxy.call
        upstream = WebMock.stub(:get, "https://10.0.0.8/x").to_return { respond.call(200, "ok", HTTP::Headers.new) }

        user, headers = user_headers.call(false)
        client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: headers).status_code.should eq 403

        grant_support.call(user, "support", Model::Permissions::Read)
        client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: headers).status_code.should eq 200

        manager, manager_headers = user_headers.call(false)
        grant_support.call(manager, "support", Model::Permissions::Manage)
        client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: manager_headers).status_code.should eq 200
        upstream.calls.should eq 2
      end

      it "requires Operate for requests that can change a device" do
        proxy = basic_proxy.call
        upstream = WebMock.stub(:post, "https://10.0.0.8/ptz").to_return { respond.call(200, "ok", HTTP::Headers.new) }

        reader, reader_headers = user_headers.call(false)
        grant_support.call(reader, "support", Model::Permissions::Read)
        client.post(device_path.call(proxy, "https/10.0.0.8/ptz"), headers: reader_headers, body: "{}").status_code.should eq 403

        operator, operator_headers = user_headers.call(false)
        grant_support.call(operator, "support", Model::Permissions::Operate)
        client.post(device_path.call(proxy, "https/10.0.0.8/ptz"), headers: operator_headers, body: "{}").status_code.should eq 200
        upstream.calls.should eq 1
      end

      it "denies other users, including other subsystem grants, before looking up the slug" do
        proxy = basic_proxy.call
        upstream = WebMock.stub(:get, "https://10.0.0.8/x").to_return { respond.call(200, "ok", HTTP::Headers.new) }

        user, headers = user_headers.call(false)
        grant_support.call(user, "signage", Model::Permissions::Manage)
        client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: headers).status_code.should eq 403
        client.get(image_path.call(proxy, "https/10.0.0.8/x"), headers: headers).status_code.should eq 403
        client.get("#{UrlProxy.base_route}/device/missing/https/10.0.0.8/x", headers: headers).status_code.should eq 403

        client.get(device_path.call(proxy, "https/10.0.0.8/x")).status_code.should eq 401
        upstream.calls.should eq 0
      end
    end

    describe "scripts" do
      it "runs the script and applies its secrets and request" do
        script = "export default async ({ context }) => ({ secrets: { token: 'fetched' } })"
        proxy = create_proxy.call(Model::DeviceProxy::AuthType::Bearer, {"client_id" => "id"}, script)
        sent = [] of JSON::Any
        launches = [] of String
        WebMock.stub(:post, browser).to_return do |request|
          sent << JSON.parse(WebMock.body(request).to_s)
          launches << request.query_params["launch"]
          respond.call(200, {
            secrets: {token: "fetched"},
            request: {
              url:     "https://api.vendor.test/api/video/getExactFrameData",
              method:  "POST",
              headers: {"Content-Type" => "application/json"},
              body:    %({"cameraUuid":"ig79bEdXRp-pbp9sng27Lg"}),
            },
          }.to_json, HTTP::Headers{"Content-Type" => "application/json"})
        end
        upstream = WebMock.stub(:post, "https://api.vendor.test/api/video/getExactFrameData").to_return do |request|
          request.headers["Authorization"].should eq "Bearer fetched"
          request.headers["Content-Type"].should eq "application/json"
          WebMock.body(request).should eq %({"cameraUuid":"ig79bEdXRp-pbp9sng27Lg"})
          respond.call(200, "frame", HTTP::Headers{"Content-Type" => "image/jpeg"})
        end

        result = client.get(device_path.call(proxy, "https/ig79bEdXRp-pbp9sng27Lg/ignored?downscale=2&bearer_token=secret"), headers: Spec::Authentication.headers)

        result.status_code.should eq 200
        result.body.should eq "frame"
        upstream.calls.should eq 1

        body = sent.first
        body["code"].as_s.should eq script
        body["context"]["secrets"]["client_id"].should eq "id"
        body["context"]["request"]["method"].should eq "GET"
        body["context"]["request"]["scheme"].should eq "https"
        body["context"]["request"]["host"].should eq "ig79bEdXRp-pbp9sng27Lg"
        body["context"]["request"]["path"].should eq "/ignored"
        body["context"]["request"]["query"].should eq JSON.parse(%({"downscale":"2"}))
        launches.first.should contain "--disable-web-security"
      end

      it "keeps the original request when the script only adds secrets" do
        proxy = create_proxy.call(Model::DeviceProxy::AuthType::Header, {"header" => "x-auth-apikey"}, "export default async () => ({})")
        WebMock.stub(:post, browser).to_return do
          respond.call(200, {secrets: {value: "from-script"}}.to_json, HTTP::Headers{"Content-Type" => "application/json"})
        end
        upstream = WebMock.stub(:get, "https://10.0.0.8/x?a=1").to_return do |request|
          request.headers["x-auth-apikey"].should eq "from-script"
          respond.call(200, "ok", HTTP::Headers.new)
        end

        client.get(device_path.call(proxy, "https/10.0.0.8/x?a=1"), headers: Spec::Authentication.headers).status_code.should eq 200
        upstream.calls.should eq 1
      end

      it "caches script output in redis for its ttl, for every host" do
        proxy = create_proxy.call(Model::DeviceProxy::AuthType::Bearer, {"client_id" => "id"}, "export default async () => ({})")
        key = DeviceProxyRequest.cache_key(proxy)
        key.should eq "proxy-#{proxy.id}"
        runs = 0
        WebMock.stub(:post, browser).to_return do
          runs += 1
          respond.call(200, {ttl: 60, secrets: {token: "fetched-#{runs}"}}.to_json, HTTP::Headers{"Content-Type" => "application/json"})
        end
        tokens = [] of String
        WebMock.stub(:get, /10\.0\.0\.(8|9)\/x/).to_return do |request|
          tokens << request.headers["Authorization"]
          respond.call(200, "ok", HTTP::Headers.new)
        end
        headers = Spec::Authentication.headers

        client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: headers).status_code.should eq 200
        client.get(device_path.call(proxy, "https/10.0.0.9/x"), headers: headers).status_code.should eq 200
        runs.should eq 1
        tokens.should eq ["Bearer fetched-1", "Bearer fetched-1"]

        ttl = ::PlaceOS::Driver::RedisStorage.with_redis(&.ttl(key))
        (1..60).includes?(ttl).should be_true

        DeviceProxyRequest.clear_cache(proxy)
        client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: headers).status_code.should eq 200
        runs.should eq 2
        tokens.last.should eq "Bearer fetched-2"
      ensure
        DeviceProxyRequest.clear_cache(proxy) if proxy
      end

      it "runs the script every time without a ttl" do
        proxy = create_proxy.call(Model::DeviceProxy::AuthType::None, Hash(String, String).new, "export default async () => ({})")
        runs = 0
        WebMock.stub(:post, browser).to_return do
          runs += 1
          body = runs == 1 ? {ttl: 0} : {secrets: {} of String => String}
          respond.call(200, body.to_json, HTTP::Headers{"Content-Type" => "application/json"})
        end
        WebMock.stub(:get, "https://10.0.0.8/x").to_return { respond.call(200, "ok", HTTP::Headers.new) }
        headers = Spec::Authentication.headers

        2.times { client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: headers).status_code.should eq 200 }
        runs.should eq 2
        ::PlaceOS::Driver::RedisStorage.with_redis(&.get(DeviceProxyRequest.cache_key(proxy))).should be_nil
      end

      it "rejects a ttl that isn't a number of seconds" do
        proxy = create_proxy.call(Model::DeviceProxy::AuthType::None, Hash(String, String).new, "export default async () => ({})")
        headers = Spec::Authentication.headers
        [%({"ttl": -1}), %({"ttl": "soon"})].each do |reply|
          WebMock.stub(:post, browser).to_return { respond.call(200, reply, HTTP::Headers.new) }
          result = client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: headers)
          result.status_code.should eq 502
          result.body.should contain "ttl"
        end
      end

      it "reports script failures as gateway errors" do
        proxy = create_proxy.call(Model::DeviceProxy::AuthType::None, {} of String => String, "export default async () => { throw new Error('boom') }")
        headers = Spec::Authentication.headers
        replies = [
          {400, %({"error":"camera lookup failed: boom"}), 502, "camera lookup failed: boom"},
          {408, "Request has timed out", 504, "in time"},
          {429, "Too many requests", 502, "busy"},
          {200, %(["not", "an", "object"]), 502, "must return an object"},
          {200, %({"request": {"url": "ftp://x"}}), 502, "absolute http(s) URL"},
        ]

        replies.each do |(status, reply, expected, message)|
          stub = WebMock.stub(:post, browser).to_return { respond.call(status, reply, HTTP::Headers.new) }
          result = client.get(device_path.call(proxy, "https/10.0.0.8/x"), headers: headers)
          result.status_code.should eq expected
          result.body.should contain message
          stub.calls.should eq 1
          WebMock.reset
          WebMock.allow_net_connect = false
        end
      end
    end

    describe "GET /image/:slug/:scheme/:host/*path" do
      it "returns the device image as an image payload" do
        proxy = basic_proxy.call
        jpeg = HttpMocks::TINY_JPEG
        upstream = WebMock.stub(:get, "https://10.0.0.8/snapshot.jpg?size=640").to_return do |request|
          request.headers["Authorization"].should start_with "Basic "
          request.headers["Accept"].should contain "image/jpeg"
          respond.call(200, String.new(Base64.decode(jpeg)), HTTP::Headers{"Content-Type" => "image/jpeg"})
        end

        result = client.get(image_path.call(proxy, "https/10.0.0.8/snapshot.jpg?size=640"), headers: Spec::Authentication.headers)

        result.status_code.should eq 200
        result.headers["Cache-Control"].should eq "no-store"
        JSON.parse(result.body).should eq JSON.parse({type: "image", mimeType: "image/jpeg", data: jpeg}.to_json)
        upstream.calls.should eq 1
      end

      it "maps device failures and non-images to errors" do
        proxy = basic_proxy.call
        headers = Spec::Authentication.headers
        WebMock.stub(:get, "https://10.0.0.8/missing").to_return { respond.call(404, "", HTTP::Headers.new) }
        WebMock.stub(:get, "https://10.0.0.8/broken").to_return { respond.call(500, "", HTTP::Headers.new) }
        WebMock.stub(:get, "https://10.0.0.8/page").to_return { respond.call(200, "<html></html>", HTTP::Headers{"Content-Type" => "text/html"}) }

        client.get(image_path.call(proxy, "https/10.0.0.8/missing"), headers: headers).status_code.should eq 404
        client.get(image_path.call(proxy, "https/10.0.0.8/broken"), headers: headers).status_code.should eq 502
        client.get(image_path.call(proxy, "https/10.0.0.8/page"), headers: headers).status_code.should eq 502
      end
    end
  end
end
