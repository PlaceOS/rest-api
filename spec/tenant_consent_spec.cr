require "./helper"

module PlaceOS::Api
  describe TenantConsent do
    describe ".consent_state" do
      # `state` comes back from Microsoft through the user's browser and is the
      # only thing telling the callback which authority to reconfigure. The
      # callback cannot be authenticated - Microsoft redirects to it - so these
      # properties are the whole of its protection.
      it "redeems a token for the authority it was issued to" do
        authority_id = "authority-#{Random::Secure.hex(4)}"
        token = ConsentState.issue(authority_id)

        token.should_not eq authority_id
        grant = ConsentState.consume(token).not_nil!
        grant.authority_id.should eq authority_id
        grant.return_url.should be_nil
      end

      it "refuses a token a second time" do
        # A captured callback URL must be worthless once it has been used.
        authority_id = "authority-#{Random::Secure.hex(4)}"
        token = ConsentState.issue(authority_id)

        ConsentState.consume(token).try(&.authority_id).should eq authority_id
        ConsentState.consume(token).should be_nil
      end

      it "refuses a token it never issued" do
        # i.e. an attacker naming an authority directly, which is what the
        # parameter used to be.
        ConsentState.consume("authority-1").should be_nil
        ConsentState.consume(UUID.random.to_s).should be_nil
      end

      it "carries the return_url with the token" do
        token = ConsentState.issue("authority-1", "https://portal.example.com/domains")
        grant = ConsentState.consume(token).not_nil!
        grant.authority_id.should eq "authority-1"
        grant.return_url.should eq "https://portal.example.com/domains"
      end

      it "redeems a token issued before grants were stored" do
        token = UUID.random.to_s
        ::PlaceOS::Driver::RedisStorage.with_redis(&.set(ConsentState.redis_key(token), "authority-legacy", ex: 60))
        grant = ConsentState.consume(token).not_nil!
        grant.authority_id.should eq "authority-legacy"
        grant.return_url.should be_nil
      end
    end

    describe "return_url and callback host" do
      portal = "https://portal.example.com"
      callback_host = "login.example.com"
      fixed_callback = "https://#{callback_host}#{TenantConsent.base_route}/callback"
      json = HTTP::Headers{"Content-Type" => "application/json"}

      authority = -> {
        Spec::Authentication.headers
        ::PlaceOS::Model::Authority.find_by_domain("localhost").not_nil!
      }

      # Microsoft Graph as seen by `update_app_redirect_uri`: the PlaceOS app
      # already holds `registered`, and every PATCH body lands in `patches`.
      stub_graph = ->(registered : Array(String), patches : Array(String)) {
        WebMock.allow_net_connect = false
        WebMock.stub(:post, /login\.microsoftonline\.com\/.*oauth2\/v2\.0\/token/).to_return(
          headers: json, body: {access_token: "graph-token", token_type: "Bearer", expires_in: 3600}.to_json,
        )
        WebMock.stub(:get, /graph\.microsoft\.com\/v1\.0\/applications/).to_return(
          headers: json, body: {id: "app-object-id", web: {redirectUris: registered}}.to_json,
        )
        WebMock.stub(:patch, /graph\.microsoft\.com\/v1\.0\/applications/).to_return do |request|
          patches << WebMock.body(request).to_s
          HTTP::Client::Response.new(204)
        end
      }

      consent_url = ->(authority_id : String, query : String) {
        "#{TenantConsent.base_route}/#{authority_id}#{query}"
      }

      after_each do
        TenantConsent.callback_host = nil
        TenantConsent.return_origins = [] of String
        HttpMocks.reset
      end

      it "refuses a return_url when no origins are allowed" do
        WebMock.allow_net_connect = false
        id = authority.call.id.as(String)
        response = client.get(consent_url.call(id, "?return_url=#{URI.encode_www_form("#{portal}/domains")}"), headers: Spec::Authentication.headers)
        response.status_code.should eq 400
        JSON.parse(response.body)["parameter"].should eq "return_url"
      end

      it "refuses a return_url outside the allowed origins" do
        WebMock.allow_net_connect = false
        TenantConsent.return_origins = [portal]
        id = authority.call.id.as(String)
        [
          "https://evil.example.com/domains",
          "https://portal.example.com.evil.com/",
          "http://portal.example.com/domains",
          "https://portal.example.com:8443/domains",
          "https://admin@portal.example.com/domains",
          "https://portal.example.com\\@evil.com/",
          "javascript:alert(1)",
          "/backoffice/",
        ].each do |url|
          response = client.get(consent_url.call(id, "?return_url=#{URI.encode_www_form(url)}"), headers: Spec::Authentication.headers)
          response.status_code.should eq 400
        end
      end

      it "normalises allowed origins and the return_url before comparing them" do
        TenantConsent.origin_of("HTTPS://Portal.Example.com:443/a?b=c#d").should eq portal
        TenantConsent.origin_of("http://localhost:4200/").should eq "http://localhost:4200"
        TenantConsent.origin_of("ftp://portal.example.com/").should be_nil
        TenantConsent.origin_of("https:///nohost").should be_nil
      end

      it "stores an allowed return_url in the state and registers only the fixed callback" do
        TenantConsent.return_origins = [portal]
        TenantConsent.callback_host = callback_host
        patches = [] of String
        stub_graph.call(["https://other.example.com/api/engine/v2/admin_consent/callback"], patches)
        id = authority.call.id.as(String)

        return_url = "#{portal}/domains?tab=auth"
        response = client.get(consent_url.call(id, "?return_url=#{URI.encode_www_form(return_url)}"), headers: Spec::Authentication.headers)
        response.status_code.should eq 200

        url = URI.parse(JSON.parse(response.body)["url"].as_s)
        url.query_params["redirect_uri"].should eq fixed_callback

        # the request host (localhost) is never registered with the app
        patches.size.should eq 1
        registered = JSON.parse(patches.first)["web"]["redirectUris"].as_a.map(&.as_s)
        registered.should contain(fixed_callback)
        registered.none?(&.includes?("localhost")).should be_true

        grant = ConsentState.consume(url.query_params["state"]).not_nil!
        grant.authority_id.should eq id
        grant.return_url.should eq return_url
      end

      it "leaves the app alone once the fixed callback is registered" do
        TenantConsent.callback_host = callback_host
        patches = [] of String
        stub_graph.call([fixed_callback], patches)
        id = authority.call.id.as(String)

        response = client.get(consent_url.call(id, ""), headers: Spec::Authentication.headers)
        response.status_code.should eq 200
        patches.should be_empty
        URI.parse(JSON.parse(response.body)["url"].as_s).query_params["redirect_uri"].should eq fixed_callback
      end

      it "uses the request host for the callback when no fixed host is set" do
        patches = [] of String
        stub_graph.call([] of String, patches)
        id = authority.call.id.as(String)

        response = client.get(consent_url.call(id, ""), headers: Spec::Authentication.headers)
        response.status_code.should eq 200
        local_callback = "https://localhost#{TenantConsent.base_route}/callback"
        URI.parse(JSON.parse(response.body)["url"].as_s).query_params["redirect_uri"].should eq local_callback
        JSON.parse(patches.first)["web"]["redirectUris"].as_a.map(&.as_s).should eq [local_callback]
      end

      it "returns a declined consent to the return_url from the state" do
        id = authority.call.id.as(String)
        state = ConsentState.issue(id, "#{portal}/domains?tab=auth")

        response = client.get("#{TenantConsent.base_route}/callback?error=access_denied&error_description=declined&state=#{state}",
          headers: HTTP::Headers{"Host" => callback_host})
        response.status_code.should eq 303
        location = URI.parse(response.headers["Location"])
        "#{location.scheme}://#{location.host}#{location.path}".should eq "#{portal}/domains"
        location.query_params["tab"].should eq "auth"
        location.query_params["consent"].should eq "declined"
        location.query_params["authority_id"].should eq id
        location.query_params["error"].should eq "access_denied"

        # the decline redeemed the state
        ConsentState.consume(state).should be_nil
      end

      it "returns a declined consent to Backoffice without a return_url" do
        id = authority.call.id.as(String)
        state = ConsentState.issue(id)
        response = client.get("#{TenantConsent.base_route}/callback?error=access_denied&state=#{state}",
          headers: HTTP::Headers{"Host" => callback_host})
        response.status_code.should eq 303
        response.headers["Location"].should eq "/backoffice/#/domains/"

        response = client.get("#{TenantConsent.base_route}/callback?error=access_denied",
          headers: HTTP::Headers{"Host" => callback_host})
        response.headers["Location"].should eq "/backoffice/#/domains/"
      end

      it "sends the flow's outcome to the return_url" do
        TenantConsent.flow_redirect("auth-1", nil).should eq "/backoffice/#/domains/auth-1/authentication"
        TenantConsent.flow_redirect("auth-1", "#{portal}/domains?tab=auth").should eq(
          "#{portal}/domains?tab=auth&consent=complete&authority_id=auth-1")
      end

      it "runs the flow from the fixed callback host for the state's authority" do
        # the authority is on localhost, the browser is on the callback host
        id = authority.call.id.as(String)
        state = ConsentState.issue(id, "#{portal}/domains")
        # Graph is unreachable, so the flow fails at its first step
        WebMock.allow_net_connect = false

        response = client.get("#{TenantConsent.base_route}/callback?admin_consent=True&tenant=#{UUID.random}&state=#{state}",
          headers: HTTP::Headers{"Host" => callback_host})
        response.status_code.should eq 200
        response.body.should contain("return to PlaceOS")
        response.body.should_not contain("Backoffice")
        flow_id = response.body.match!(/admin_consent\/flow\/([0-9a-f-]+)/)[1]

        # the page polls the flow relative to the callback host
        flow = nil
        50.times do
          status = client.get("#{TenantConsent.base_route}/flow/#{flow_id}", headers: HTTP::Headers{"Host" => callback_host})
          status.status_code.should eq 200
          flow = AdminConsentFlow.from_json(status.body)
          break unless flow.state == "running"
          sleep 100.milliseconds
        end

        flow = flow.not_nil!
        flow.state.should eq "failed"
        flow.authority_id.should eq id
        location = URI.parse(flow.redirect)
        "#{location.scheme}://#{location.host}#{location.path}".should eq "#{portal}/domains"
        location.query_params["consent"].should eq "failed"
        location.query_params["authority_id"].should eq id
        location.query_params["error"].should_not be_empty
      end
    end

    describe ".upsert_calendar_tenant" do
      app = {client_id: UUID.v4.to_s, client_secret: "sup3r-s3cret"}
      azure_tenant = UUID.v4.to_s

      it "creates a staff-api tenant holding the app-only credential when the domain has none" do
        domain = "consent-create-#{Random::Secure.hex(4)}.example.com"
        begin
          tenant = TenantConsent.upsert_calendar_tenant(domain, azure_tenant, app, "Test Org")

          tenant.persisted?.should be_true
          tenant.name.should eq "Test Org"
          tenant.platform.should eq "office365"
          tenant.delegated.should be_false

          stored = ::PlaceOS::Model::Tenant.find_by?(domain: domain).not_nil!
          # encrypted at rest, and decrypts back to exactly the credential written
          stored.credentials.starts_with?('\e').should be_true
          creds = JSON.parse(PlaceOS::Encryption.decrypt(string: stored.credentials, id: domain, level: :never_display))
          creds["tenant"].as_s.should eq azure_tenant
          creds["client_id"].as_s.should eq app[:client_id]
          creds["client_secret"].as_s.should eq app[:client_secret]

          # the app-only calendar client builds from the stored credential
          stored.place_calendar_client.should be_a(PlaceCalendar::Client)
        ensure
          ::PlaceOS::Model::Tenant.find_by?(domain: domain).try &.destroy
        end
      end

      # the flow can be driven from Backoffice on any host, so it must key off
      # the authority being integrated, never the host in the request
      it "writes to the authority's own domain, leaving another domain's tenant alone" do
        authority_domain = "consent-authority-#{Random::Secure.hex(4)}.example.com"
        other_domain = "consent-bystander-#{Random::Secure.hex(4)}.example.com"
        begin
          bystander = ::PlaceOS::Model::Tenant.create!(
            name: "Bystander", domain: other_domain, platform: "office365",
            delegated: true, credentials: {conference_type: "teamsForBusiness"}.to_json,
          )
          before = ::PlaceOS::Model::Tenant.find!(bystander.id).credentials

          TenantConsent.upsert_calendar_tenant(authority_domain, azure_tenant, app, "Authority Org")

          ::PlaceOS::Model::Tenant.find_by?(domain: authority_domain).should_not be_nil
          untouched = ::PlaceOS::Model::Tenant.find!(bystander.id)
          untouched.delegated.should be_true
          untouched.credentials.should eq before
        ensure
          ::PlaceOS::Model::Tenant.find_by?(domain: authority_domain).try &.destroy
          ::PlaceOS::Model::Tenant.find_by?(domain: other_domain).try &.destroy
        end
      end

      it "switches an existing delegated tenant onto the app-only credential" do
        domain = "consent-update-#{Random::Secure.hex(4)}.example.com"
        begin
          existing = ::PlaceOS::Model::Tenant.create!(
            name: "Existing", domain: domain, platform: "office365",
            delegated: true, credentials: {conference_type: "teamsForBusiness"}.to_json,
          )

          tenant = TenantConsent.upsert_calendar_tenant(domain, azure_tenant, app, "ignored - tenant exists")

          # same row updated, not a duplicate
          tenant.id.should eq existing.id
          ::PlaceOS::Model::Tenant.where(domain: domain).count.should eq 1

          stored = ::PlaceOS::Model::Tenant.find_by?(domain: domain).not_nil!
          stored.name.should eq "Existing"
          stored.delegated.should be_false
          creds = JSON.parse(PlaceOS::Encryption.decrypt(string: stored.credentials, id: domain, level: :never_display))
          creds["client_id"].as_s.should eq app[:client_id]
          stored.place_calendar_client.should be_a(PlaceCalendar::Client)
        ensure
          ::PlaceOS::Model::Tenant.find_by?(domain: domain).try &.destroy
        end
      end
    end
  end
end
