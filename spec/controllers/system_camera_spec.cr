require "../helper"

module PlaceOS::Api
  describe "System camera snapshots", tags: "camera_snapshot" do
    proxy_url = "https://localhost/proxy_camera/http/10.0.0.8/snapshot?size=640&quality=90"
    camera_path = ->(system : Model::ControlSystem, name : String) {
      "#{Systems.base_route}#{system.id}/camera/#{URI.encode_path_segment(name)}"
    }
    create_system = ->(feeds : Array(Tuple(String, String))) {
      system = Model::Generator.control_system
      system.camera_feeds = feeds.map { |(name, url)| Model::ControlSystem::CameraFeed.new(name: name, url: url) }
      system.save!
    }

    before_each do
      WebMock.allow_net_connect = false
    end

    it "fetches the first exact feed name and forwards the caller's JWT" do
      headers = Spec::Authentication.headers(sys_admin: false, support: false)
      headers["Cookie"] = "session=local"
      headers["X-Custom-Header"] = "local"
      jpeg = HttpMocks::TINY_JPEG
      first = WebMock.stub(:get, proxy_url).to_return do |request|
        request.headers["Authorization"].should eq headers["Authorization"]
        request.headers["Cookie"]?.should be_nil
        request.headers["X-Custom-Header"]?.should be_nil
        request.resource.should end_with "?size=640&quality=90"
        HTTP::Client::Response.new(200, body_io: IO::Memory.new(Base64.decode(jpeg)))
      end
      other = WebMock.stub(:get, "https://localhost/proxy_camera/http/10.0.0.9/snapshot")
      system = create_system.call([
        {"lobby east", "https://localhost/proxy_camera/http/10.0.0.9/snapshot"},
        {"Lobby East", proxy_url},
        {"Lobby East", "https://localhost/proxy_camera/http/10.0.0.9/snapshot"},
      ])

      result = client.get(camera_path.call(system, "Lobby East"), headers: headers)

      result.status_code.should eq 200
      result.headers["Cache-Control"].should eq "no-store"
      JSON.parse(result.body).should eq JSON.parse({type: "image", mimeType: "image/jpeg", data: jpeg}.to_json)
      first.calls.should eq 1
      other.calls.should eq 0
    end

    it "accepts both space encodings and decodes escaped characters only once" do
      paths = [
        {"Lobby East", "Lobby%20East", proxy_url},
        {"Lobby East", "Lobby+East", proxy_url},
        {"Lobby+East", "Lobby%2BEast", "https://localhost/proxy_camera/http/10.0.0.9/snapshot"},
        {"Lobby %20", "Lobby+%2520", "https://localhost/proxy_camera/http/10.0.0.10/snapshot"},
      ]
      system = create_system.call(paths.map { |name, _, url| {name, url} }.uniq!)
      headers = Spec::Authentication.headers
      expected = JSON.parse({type: "image", mimeType: "image/jpeg", data: HttpMocks::TINY_JPEG}.to_json)

      upstreams = paths.map(&.[2]).uniq!.to_h do |url|
        upstream = WebMock.stub(:get, url).to_return do
          HTTP::Client::Response.new(200, body_io: IO::Memory.new(Base64.decode(HttpMocks::TINY_JPEG)))
        end
        {url, upstream}
      end

      paths.each do |_, segment, url|
        upstream = upstreams[url]
        previous_calls = upstream.calls
        result = client.get("#{Systems.base_route}#{system.id}/camera/#{segment}", headers: headers)

        result.status_code.should eq 200
        JSON.parse(result.body).should eq expected
        upstream.calls.should eq previous_calls + 1
      end
    end

    it "detects PNG from its bytes when the proxy declares JPEG" do
      png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
      WebMock.stub(:get, proxy_url).to_return(IO::Memory.new(Base64.decode(png)), headers: {"Content-Type" => "image/jpeg"})
      system = create_system.call([{"Lobby", proxy_url}])

      result = client.get(camera_path.call(system, "Lobby"), headers: Spec::Authentication.headers)

      result.status_code.should eq 200
      JSON.parse(result.body).should eq JSON.parse({type: "image", mimeType: "image/png", data: png}.to_json)
    end

    it "returns 404 for a missing feed without fetching a snapshot" do
      upstream = WebMock.stub(:get, proxy_url)
      system = create_system.call([{"Lobby", proxy_url}])

      result = client.get(camera_path.call(system, "lobby"), headers: Spec::Authentication.headers)

      result.status_code.should eq 404
      upstream.calls.should eq 0
    end

    it "requires a caller JWT even when the request has a valid API key" do
      upstream = WebMock.stub(:get, proxy_url)
      system = create_system.call([{"Lobby", proxy_url}])
      path = camera_path.call(system, "Lobby")
      _, api_key = Spec::Authentication.x_api_authentication

      client.get(path).status_code.should eq 401
      client.get(path, headers: api_key).status_code.should eq 401
      upstream.calls.should eq 0
    end

    it "keeps guests from fetching snapshots of systems outside their roles" do
      upstream = WebMock.stub(:get, proxy_url)
      system = create_system.call([{"Lobby", proxy_url}])
      headers = Spec::Authentication.headers(sys_admin: false, support: false, scope: [Model::UserJWT::Scope::GUEST])

      client.get(camera_path.call(system, "Lobby"), headers: headers).status_code.should eq 403
      upstream.calls.should eq 0
    end

    it "accepts any /proxy* device proxy path on this authority" do
      headers = Spec::Authentication.headers
      [
        "https://localhost/proxy/crestron-nvx/10.0.0.8/snapshot",
        "https://localhost/proxy/rhombus-cam/abc123/frame.jpg?size=640",
        "https://localhost/proxy_camera/https/10.0.0.8/snapshot",
      ].each do |url|
        upstream = WebMock.stub(:get, url).to_return do
          HTTP::Client::Response.new(200, body_io: IO::Memory.new(Base64.decode(HttpMocks::TINY_JPEG)))
        end
        system = create_system.call([{"Lobby", url}])

        client.get(camera_path.call(system, "Lobby"), headers: headers).status_code.should eq 200
        upstream.calls.should eq 1
      end
    end

    it "rejects untrusted origins and non-proxy paths before sending credentials" do
      headers = Spec::Authentication.headers
      [
        "https://other.example/proxy_camera/http/10.0.0.8/snapshot",
        "http://localhost/proxy_camera/http/10.0.0.8/snapshot",
        "https://localhost:8443/proxy_camera/http/10.0.0.8/snapshot",
        "https://localhost/api/engine/v2/proxy?url=https%3A%2F%2Fother.example",
        "https://localhost/proxy_camera/http/10.0.0.8/%2e%2e/%2e%2e/%2e%2e/api/engine/v2/proxy",
      ].each do |url|
        upstream = WebMock.stub(:get, url)
        system = create_system.call([{"Lobby", url}])

        client.get(camera_path.call(system, "Lobby"), headers: headers).status_code.should eq 502
        upstream.calls.should eq 0
      end
    end

    it "does not follow redirects from the proxy" do
      redirect_url = "https://other.example/snapshot"
      WebMock.stub(:get, proxy_url).to_return(status: 302, headers: {"Location" => redirect_url})
      redirected = WebMock.stub(:get, redirect_url)
      system = create_system.call([{"Lobby", proxy_url}])

      client.get(camera_path.call(system, "Lobby"), headers: Spec::Authentication.headers).status_code.should eq 502
      redirected.calls.should eq 0
    end

    it "preserves a forbidden response from the proxy" do
      WebMock.stub(:get, proxy_url).to_return(status: 403)
      system = create_system.call([{"Lobby", proxy_url}])

      client.get(camera_path.call(system, "Lobby"), headers: Spec::Authentication.headers).status_code.should eq 403
    end

    it "rejects a non-image body even if its declared MIME type is JPEG" do
      WebMock.stub(:get, proxy_url).to_return(IO::Memory.new("camera unavailable"), headers: {"Content-Type" => "image/jpeg"})
      system = create_system.call([{"Lobby", proxy_url}])

      client.get(camera_path.call(system, "Lobby"), headers: Spec::Authentication.headers).status_code.should eq 502
    end

    it "rejects a snapshot beyond the response size limit" do
      jpeg = Base64.decode(HttpMocks::TINY_JPEG)
      oversized = Bytes.new(CameraSnapshot::MAX_BYTES + 1)
      jpeg.copy_to(oversized)
      WebMock.stub(:get, proxy_url).to_return(IO::Memory.new(oversized))
      system = create_system.call([{"Lobby", proxy_url}])

      result = client.get(camera_path.call(system, "Lobby"), headers: Spec::Authentication.headers)

      result.status_code.should eq 502
      result.body.should contain "larger than"
    end

    describe "feeds on the device proxy routes" do
      localhost = -> { Model::Authority.find_by_domain("localhost").not_nil! }
      jpeg_response = -> {
        HTTP::Client::Response.new(200, headers: HTTP::Headers{"Content-Type" => "image/jpeg"}, body_io: IO::Memory.new(Base64.decode(HttpMocks::TINY_JPEG)))
      }
      create_proxy = -> {
        Spec::Authentication.headers
        row = Model::DeviceProxy.new
        row.authority_id = localhost.call.id.as(String)
        row.slug = "camera-#{Random.new.hex(4)}"
        row.name = "Camera"
        row.auth_type = Model::DeviceProxy::AuthType::Basic
        row.secrets_json = {"username" => JSON::Any.new("cam"), "password" => JSON::Any.new("pass")}
        row.save!
      }

      it "fetches in process with the device proxy's credentials, not the caller's" do
        proxy = create_proxy.call
        headers = Spec::Authentication.headers
        feeds = [
          "https://localhost/api/engine/v2/proxy/device/#{proxy.slug}/https/10.0.0.8/snapshot.jpg?size=640",
          "https://localhost/api/engine/v2/proxy/image/#{proxy.slug}/https/10.0.0.8/snapshot.jpg?size=640",
        ]
        upstream = WebMock.stub(:get, "https://10.0.0.8/snapshot.jpg?size=640").to_return do |request|
          request.headers["Authorization"].should eq "Basic #{Base64.strict_encode("cam:pass")}"
          request.headers["Cookie"]?.should be_nil
          jpeg_response.call
        end
        # nothing goes back out through this domain
        loopback = WebMock.stub(:get, /localhost/)

        feeds.each do |url|
          system = create_system.call([{"Lobby", url}])
          result = client.get(camera_path.call(system, "Lobby"), headers: headers)
          result.status_code.should eq 200
          JSON.parse(result.body).should eq JSON.parse({type: "image", mimeType: "image/jpeg", data: HttpMocks::TINY_JPEG}.to_json)
        end
        upstream.calls.should eq 2
        loopback.calls.should eq 0
      end

      it "applies the device proxy access rules" do
        proxy = create_proxy.call
        upstream = WebMock.stub(:get, "https://10.0.0.8/snap").to_return { jpeg_response.call }
        system = create_system.call([{"Lobby", "https://localhost/api/engine/v2/proxy/image/#{proxy.slug}/https/10.0.0.8/snap"}])
        path = camera_path.call(system, "Lobby")

        user = Model::Generator.user(localhost.call, support: false, admin: false).save!
        headers = Spec::Tenancy.headers(user)
        client.get(path, headers: headers).status_code.should eq 403
        upstream.calls.should eq 0

        group = Model::Generator.group(authority: localhost.call, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: Model::Generator.zone.save!, permissions: Model::Permissions::Read).save!
        client.get(path, headers: headers).status_code.should eq 200

        guest = Spec::Authentication.headers(sys_admin: false, support: false, scope: [Model::UserJWT::Scope::GUEST])
        client.get(path, headers: guest).status_code.should eq 403
        upstream.calls.should eq 1
      end

      it "works with an API key, which has no JWT to forward" do
        proxy = create_proxy.call
        upstream = WebMock.stub(:get, "https://10.0.0.8/snap").to_return { jpeg_response.call }
        system = create_system.call([{"Lobby", "https://localhost/api/engine/v2/proxy/device/#{proxy.slug}/https/10.0.0.8/snap"}])

        user, _ = Spec::Authentication.authentication
        key = Model::ApiKey.new(name: "camera-#{Random.new.hex(4)}")
        key.user = user
        key.permissions = Model::UserJWT::Permissions::Admin
        key.x_api_key
        key.save!

        result = client.get(camera_path.call(system, "Lobby"), headers: HTTP::Headers{"Host" => "localhost", "X-API-Key" => key.x_api_key.not_nil!})
        result.status_code.should eq 200
        upstream.calls.should eq 1
      end

      it "returns 404 for an unknown slug and leaves other hosts to the legacy check" do
        headers = Spec::Authentication.headers
        missing = create_system.call([{"Lobby", "https://localhost/api/engine/v2/proxy/image/missing/https/10.0.0.8/snap"}])
        client.get(camera_path.call(missing, "Lobby"), headers: headers).status_code.should eq 404

        proxy = create_proxy.call
        elsewhere = "https://other.example/api/engine/v2/proxy/image/#{proxy.slug}/https/10.0.0.8/snap"
        outbound = WebMock.stub(:get, elsewhere)
        device = WebMock.stub(:get, "https://10.0.0.8/snap")
        system = create_system.call([{"Lobby", elsewhere}])
        client.get(camera_path.call(system, "Lobby"), headers: headers).status_code.should eq 502
        outbound.calls.should eq 0
        device.calls.should eq 0
      end
    end

    it "returns a gateway timeout when the camera proxy times out" do
      WebMock.stub(:get, proxy_url).to_return { raise IO::TimeoutError.new("camera proxy timed out") }
      system = create_system.call([{"Lobby", proxy_url}])

      client.get(camera_path.call(system, "Lobby"), headers: Spec::Authentication.headers).status_code.should eq 504
    end
  end
end
