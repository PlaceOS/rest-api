require "./helper"

module PlaceOS::Api
  describe MCP do
    router = ActionController::SpecHelper.new
    MCP.mount(router)
    mcp_client = router.hot_topic
    mcp_headers = ->(credentials : HTTP::Headers) {
      headers = credentials.dup
      headers["Content-Type"] = "application/json"
      headers["Accept"] = "application/json"
      headers["Host"] = "localhost"
      headers
    }
    rpc = ->(headers : HTTP::Headers, method : String, params : Hash(String, JSON::Any)) {
      body = {jsonrpc: "2.0", id: 1, method: method, params: params}.to_json
      mcp_client.post(MCP::PATH, headers: headers, body: body)
    }
    initialize_params = {"protocolVersion" => JSON::Any.new("2025-11-25")}
    no_params = {} of String => JSON::Any

    # initializes the stateless server, returning the headers to use for later requests
    open_session = ->(credentials : HTTP::Headers) {
      headers = mcp_headers.call(credentials)
      response = rpc.call(headers, "initialize", initialize_params)
      response.status_code.should eq 200
      headers
    }
    call_tool = ->(headers : HTTP::Headers, name : String, arguments : Hash(String, JSON::Any)) {
      response = rpc.call(headers, "tools/call", {"name" => JSON::Any.new(name), "arguments" => JSON::Any.new(arguments)})
      response.status_code.should eq 200
      JSON.parse(response.body)["result"]
    }

    it "challenges unauthenticated clients with the protected resource metadata" do
      response = rpc.call(mcp_headers.call(HTTP::Headers.new), "initialize", initialize_params)
      response.status_code.should eq 401
      response.headers["WWW-Authenticate"].should eq %(Bearer resource_metadata="http://localhost/.well-known/oauth-protected-resource/api/engine/v2/mcp", scope="public")
      response.headers["Mcp-Session-Id"]?.should be_nil
    end

    it "publishes a Server Card in the host's namespace, without authentication" do
      response = mcp_client.get("#{MCP::PATH}/server-card", headers: HTTP::Headers{"Host" => "placeos.example.com", "X-Forwarded-Proto" => "https"})
      response.status_code.should eq 200
      response.headers["Content-Type"].should start_with "application/mcp-server-card+json"
      card = JSON.parse(response.body)
      card["name"].should eq "com.example.placeos/placeos-engine"
      card["title"].should eq "PlaceOS Building Management"
      card["description"].as_s.size.should be <= 100
      card["version"].should eq VERSION
      card["remotes"][0]["url"].should eq "https://placeos.example.com#{MCP::PATH}"

      # clients see the same identity once connected
      _, credentials = Spec::Authentication.authentication
      headers = open_session.call(credentials)
      info = JSON.parse(rpc.call(headers, "initialize", initialize_params).body)["result"]["serverInfo"]
      info["name"].should eq "placeos-engine"
      info["title"].should eq "PlaceOS Building Management"
    end

    it "rejects invalid credentials" do
      headers = mcp_headers.call(HTTP::Headers{"Authorization" => "Bearer not-a-token"})
      response = rpc.call(headers, "initialize", initialize_params)
      response.status_code.should eq 401
      response.headers["WWW-Authenticate"].should contain %(error="invalid_token")
    end

    it "accepts bearer tokens and API keys" do
      _, bearer = Spec::Authentication.authentication
      open_session.call(bearer)

      _, api_key = Spec::Authentication.x_api_authentication
      open_session.call(api_key)
    end

    it "includes the driver debugging workflow in the initialization instructions" do
      headers = mcp_headers.call(Spec::Authentication.headers)
      response = rpc.call(headers, "initialize", initialize_params)
      response.status_code.should eq 200

      instructions = JSON.parse(response.body)["result"]["instructions"].as_s
      instructions.should contain "https://github.com/place-labs/ai-env-drivers"
      instructions.should contain "CLAUDE.md or AGENTS.md"
      instructions.should contain "driver_id"
      instructions.should contain "repository_id"
      instructions.should contain "Read the driver source at its current commit"
      instructions.should contain "while the capture runs"
      instructions.should contain "To read the full state by module ID"
      instructions.should contain "systems_state"
      instructions.should contain "sys-FYADMGGYSm"
      instructions.should contain "System_1"
      instructions.should contain "changing a comment"
      instructions.should contain "repositories_details"
      instructions.should contain "drivers/place/staff_api.cr"
      instructions.should contain "This check compiles the driver if needed and can take 3 minutes or more"
      instructions.should contain "If it times out, retry the same check until it succeeds"
      instructions.should contain "drivers_update"
      instructions.should contain "10 seconds for the module to load the new code"

      systems = call_tool.call(headers, "open_toolbox", {"name" => JSON::Any.new("systems")})
      state = systems["structuredContent"]["tools"].as_a.find! { |tool| tool["name"].as_s == "systems_state" }
      state["proxy"].as_s.should eq "call_read_only"
      state["inputSchema"]["required"].as_a.map(&.as_s).to_set.should eq Set{"sys_id", "module_slug"}

      repositories = call_tool.call(headers, "open_toolbox", {"name" => JSON::Any.new("repositories")})
      details = repositories["structuredContent"]["tools"].as_a.find! { |tool| tool["name"].as_s == "repositories_details" }
      details["proxy"].as_s.should eq "call_tool"
      details["inputSchema"]["required"].as_a.map(&.as_s).to_set.should eq Set{"id", "driver", "commit"}
    end

    it "lists the API resources as toolboxes, excluding the unsuitable controllers", tags: "upload_image" do
      _, credentials = Spec::Authentication.authentication
      headers = open_session.call(credentials)

      toolboxes = call_tool.call(headers, "list_toolboxes", no_params)["structuredContent"]["toolboxes"].as_a.map(&.["name"].as_s)
      toolboxes.should contain "systems"
      toolboxes.should contain "zones"
      toolboxes.should contain "api_keys"
      toolboxes.should contain "uploads"
      description = ActionController::MCPServer.description
      controllers = description.toolboxes.map(&.controller)
      {Root, MQTT, PushNotifications, Webhook, TenantConsent, PublicEvents, Signage,
       Flux, WebRTC, ChatGPT, ChatGPT::Plugin, SignageAI}.each do |hidden|
        controllers.should_not contain hidden.name
      end
      controllers.should contain Systems.name
      controllers.should contain BuildMonitor.name
      description.tool?("build_monitor_monitor").not_nil![1].read_only?.should be_true
      description.tool?("build_monitor_cancel").not_nil![1].read_only?.should be_false

      description.tool?("short_url_redirect").should be_nil
      description.tool?("domains_lookup").should be_nil
      description.tool?("short_url_index").should_not be_nil
    end

    it "calls routes as the authenticated user" do
      _, credentials = Spec::Authentication.authentication
      headers = open_session.call(credentials)
      zone = Model::Generator.zone.save!

      call_tool.call(headers, "open_toolbox", {"name" => JSON::Any.new("zones")})["isError"].should be_false
      result = call_tool.call(headers, "zones_show", {"id" => JSON::Any.new(zone.id.as(String))})
      result["isError"].should be_false
      result["structuredContent"]["body"]["name"].should eq zone.name
    ensure
      zone.try &.destroy
    end

    it "returns the camera snapshot as native MCP image content", tags: "camera_snapshot" do
      headers = open_session.call(Spec::Authentication.headers)
      proxy_url = "https://localhost/proxy_camera/http/10.0.0.8/snapshot"
      system = Model::Generator.control_system
      system.camera_feeds = [Model::ControlSystem::CameraFeed.new(name: "Lobby + East", url: proxy_url)]
      system.save!
      jpeg = HttpMocks::TINY_JPEG
      upstream = WebMock.stub(:get, proxy_url).to_return do |request|
        request.headers["Authorization"].should eq headers["Authorization"]
        HTTP::Client::Response.new(200, body_io: IO::Memory.new(Base64.decode(jpeg)))
      end

      systems = call_tool.call(headers, "open_toolbox", {"name" => JSON::Any.new("systems")})
      camera = systems["structuredContent"]["tools"].as_a.find! { |tool| tool["name"].as_s == "systems_camera" }
      camera["proxy"].as_s.should eq "call_read_only"
      result = call_tool.call(headers, "call_read_only", {
        "name"      => JSON::Any.new("systems_camera"),
        "arguments" => JSON::Any.new({
          "sys_id" => JSON::Any.new(system.id.as(String)),
          "name"   => JSON::Any.new("Lobby + East"),
        }),
      })

      result["isError"].should be_false
      result["content"].as_a.should contain JSON.parse({type: "image", mimeType: "image/jpeg", data: jpeg}.to_json)
      upstream.calls.should eq 1
    ensure
      system.try &.destroy
    end

    it "exposes only the device image tool of the URL proxy and returns a native MCP image block", tags: "device_proxy" do
      headers = open_session.call(Spec::Authentication.headers)
      proxy = Model::DeviceProxy.new
      proxy.authority_id = Model::Authority.find_by_domain("localhost").not_nil!.id.as(String)
      proxy.slug = "mcp-cam-#{Random.new.hex(4)}"
      proxy.name = "MCP camera"
      proxy.auth_type = Model::DeviceProxy::AuthType::Bearer
      proxy.secrets_json = {"token" => JSON::Any.new("cam-token")}
      proxy.save!
      jpeg = HttpMocks::TINY_JPEG
      upstream = WebMock.stub(:get, "https://10.0.0.8/snapshots/front.jpg").to_return do |request|
        request.headers["Authorization"].should eq "Bearer cam-token"
        HTTP::Client::Response.new(200, body_io: IO::Memory.new(Base64.decode(jpeg)))
      end

      toolbox = call_tool.call(headers, "open_toolbox", {"name" => JSON::Any.new("url_proxy")})
      tools = toolbox["structuredContent"]["tools"].as_a
      tools.map(&.["name"].as_s).should eq ["url_proxy_fetch_image"]
      tools.first["proxy"].as_s.should eq "call_read_only"

      result = call_tool.call(headers, "call_read_only", {
        "name"      => JSON::Any.new("url_proxy_fetch_image"),
        "arguments" => JSON::Any.new({
          "slug"   => JSON::Any.new(proxy.slug),
          "scheme" => JSON::Any.new("https"),
          "host"   => JSON::Any.new("10.0.0.8"),
          "path"   => JSON::Any.new("snapshots/front.jpg"),
        }),
      })

      result["isError"].should be_false
      result["content"].as_a.should contain JSON.parse({type: "image", mimeType: "image/jpeg", data: jpeg}.to_json)
      upstream.calls.should eq 1
    ensure
      proxy.try &.destroy
    end

    it "forbids regular users from reading build errors through MCP" do
      headers = open_session.call(Spec::Authentication.headers(sys_admin: false, support: false))
      result = call_tool.call(headers, "call_read_only", {
        "name"      => JSON::Any.new("build_monitor_monitor"),
        "arguments" => JSON::Any.new({"state" => JSON::Any.new("error")}),
      })

      result["isError"].should be_true
      result["structuredContent"]["status"].should eq 403
    end

    it "exposes only the upload image tool and returns a native MCP image block", tags: "upload_image" do
      user, credentials = Spec::Authentication.authentication(sys_admin: false, support: false)
      headers = open_session.call(credentials)
      storage = Model::Generator.storage(bucket: "mcp-upload-image-#{random_name}", authority_id: user.authority_id).save!
      upload = Model::Generator.upload(uploader: user, storage_id: storage.id, object_key: "snapshot.jpg", permissions: Model::Upload::Permissions::None).save!
      jpeg = HttpMocks::TINY_JPEG
      upstream = WebMock.stub(:get, /amazonaws\.com/).to_return do |request|
        request.headers["Authorization"]?.should be_nil
        request.query_params["X-Amz-Signature"]?.should_not be_nil
        HTTP::Client::Response.new(200, body_io: IO::Memory.new(Base64.decode(jpeg)))
      end

      uploads = call_tool.call(headers, "open_toolbox", {"name" => JSON::Any.new("uploads")})
      tools = uploads["structuredContent"]["tools"].as_a
      tools.map(&.["name"].as_s).should eq ["uploads_fetch_image"]
      tool = tools.first
      tool["proxy"].as_s.should eq "call_read_only"
      tool["inputSchema"]["required"].as_a.map(&.as_s).should eq ["id"]

      result = call_tool.call(headers, "call_read_only", {
        "name"      => JSON::Any.new("uploads_fetch_image"),
        "arguments" => JSON::Any.new({"id" => JSON::Any.new(upload.id.as(String))}),
      })

      result["isError"].should be_false
      result["content"].as_a.should contain JSON.parse({type: "image", mimeType: "image/jpeg", data: jpeg}.to_json)
      result["structuredContent"]["body"]?.should be_nil
      upstream.calls.should eq 1
    end

    it "challenges clients whose token stops working mid-session" do
      _, credentials = Spec::Authentication.authentication
      headers = open_session.call(credentials)
      headers["Authorization"] = "Bearer expired.or.revoked"
      response = rpc.call(headers, "tools/list", no_params)
      response.status_code.should eq 401
      response.headers["WWW-Authenticate"].should contain "resource_metadata="
    end

    it "treats tokens without an audience as unauthorized rather than failing" do
      token = JWT.encode({"sub" => "someone", "exp" => (Time.utc + 1.hour).to_unix}, "secret", JWT::Algorithm::HS256)
      response = client.get("/api/engine/v2/users/current", headers: HTTP::Headers{"Host" => "localhost", "Authorization" => "Bearer #{token}"})
      response.status_code.should eq 401
    end
  end
end
