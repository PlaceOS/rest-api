require "../helper"

module PlaceOS::Api
  describe DeviceProxies, tags: "device_proxy" do
    localhost = -> { Model::Authority.find_by_domain("localhost").not_nil! }

    create_body = ->(slug : String) {
      {
        slug:        slug,
        name:        "Front door",
        description: "lobby camera",
        auth_type:   "digest",
        secrets:     {username: "admin", password: "s3cret"},
        verify_tls:  false,
      }.to_json
    }

    before_each do
      Spec::Authentication.headers
      Model::DeviceProxy.clear
    end

    it "creates, lists, shows, updates and destroys without exposing secrets" do
      headers = Spec::Authentication.headers

      created = client.post(DeviceProxies.base_route, headers: headers, body: create_body.call("Front-Door"))
      created.status_code.should eq 201
      created.body.should_not contain "s3cret"
      json = JSON.parse(created.body)
      id = json["id"].as_s
      json["slug"].should eq "front-door"
      json["auth_type"].should eq "digest"
      json["secret_keys"].should eq JSON.parse(%(["password", "username"]))
      json["verify_tls"].should be_false
      json["authority_id"].should eq localhost.call.id

      row = Model::DeviceProxy.find!(UUID.new(id))
      row.secrets_json["password"].should eq "s3cret"

      index = client.get(DeviceProxies.base_route, headers: headers)
      index.status_code.should eq 200
      JSON.parse(index.body).as_a.map(&.["id"].as_s).should eq [id]

      shown = client.get("#{DeviceProxies.base_route}#{id}", headers: headers)
      shown.status_code.should eq 200
      JSON.parse(shown.body)["name"].should eq "Front door"

      # secrets left out are kept
      renamed = client.patch("#{DeviceProxies.base_route}#{id}", headers: headers, body: {name: "Lobby"}.to_json)
      renamed.status_code.should eq 200
      JSON.parse(renamed.body)["name"].should eq "Lobby"
      Model::DeviceProxy.find!(UUID.new(id)).secrets_json["password"].should eq "s3cret"

      # secrets sent are replaced, and an empty script clears it
      switched = client.patch("#{DeviceProxies.base_route}#{id}", headers: headers, body: {
        auth_type: "bearer",
        secrets:   {token: "tok"},
        script:    "export default async () => ({})",
      }.to_json)
      switched.status_code.should eq 200
      JSON.parse(switched.body)["secret_keys"].should eq JSON.parse(%(["token"]))
      JSON.parse(switched.body)["script"].should eq "export default async () => ({})"

      cleared = client.patch("#{DeviceProxies.base_route}#{id}", headers: headers, body: {script: ""}.to_json)
      JSON.parse(cleared.body)["script"].raw.should be_nil

      client.delete("#{DeviceProxies.base_route}#{id}", headers: headers).status_code.should eq 202
      Model::DeviceProxy.find?(UUID.new(id)).should be_nil
    end

    it "clears the cached script output when a proxy changes or is removed" do
      headers = Spec::Authentication.headers
      id = JSON.parse(client.post(DeviceProxies.base_route, headers: headers, body: create_body.call("cached")).body)["id"].as_s
      row = Model::DeviceProxy.find!(UUID.new(id))
      key = DeviceProxyRequest.cache_key(row)

      ::PlaceOS::Driver::RedisStorage.with_redis(&.set(key, "{}", ex: 60))
      client.patch("#{DeviceProxies.base_route}#{id}", headers: headers, body: {name: "Renamed"}.to_json).status_code.should eq 200
      ::PlaceOS::Driver::RedisStorage.with_redis(&.get(key)).should be_nil

      ::PlaceOS::Driver::RedisStorage.with_redis(&.set(key, "{}", ex: 60))
      client.delete("#{DeviceProxies.base_route}#{id}", headers: headers).status_code.should eq 202
      ::PlaceOS::Driver::RedisStorage.with_redis(&.get(key)).should be_nil
    end

    it "validates the definition" do
      headers = Spec::Authentication.headers

      bad_type = client.post(DeviceProxies.base_route, headers: headers, body: {slug: "a", name: "A", auth_type: "kerberos"}.to_json)
      bad_type.status_code.should eq 422
      bad_type.body.should contain "auth_type"

      missing = client.post(DeviceProxies.base_route, headers: headers, body: {slug: "a", name: "A", auth_type: "basic", secrets: {username: "u"}}.to_json)
      missing.status_code.should eq 422
      missing.body.should contain "password"

      not_object = client.post(DeviceProxies.base_route, headers: headers, body: {slug: "a", name: "A", secrets: ["x"]}.to_json)
      not_object.status_code.should eq 422

      client.post(DeviceProxies.base_route, headers: headers, body: create_body.call("dup")).status_code.should eq 201
      client.post(DeviceProxies.base_route, headers: headers, body: create_body.call("dup")).status_code.should eq 422
    end

    it "lets support read but only admins write" do
      admin = Spec::Authentication.headers
      id = JSON.parse(client.post(DeviceProxies.base_route, headers: admin, body: create_body.call("cam")).body)["id"].as_s

      support = Spec::Authentication.headers(sys_admin: false, support: true)
      client.get(DeviceProxies.base_route, headers: support).status_code.should eq 200
      client.get("#{DeviceProxies.base_route}#{id}", headers: support).status_code.should eq 200
      client.post(DeviceProxies.base_route, headers: support, body: create_body.call("other")).status_code.should eq 403
      client.patch("#{DeviceProxies.base_route}#{id}", headers: support, body: {name: "x"}.to_json).status_code.should eq 403
      client.delete("#{DeviceProxies.base_route}#{id}", headers: support).status_code.should eq 403

      user = Model::Generator.user(localhost.call, support: false, admin: false).save!
      client.get(DeviceProxies.base_route, headers: Spec::Tenancy.headers(user)).status_code.should eq 403
    end

    it "hides other domains' proxies" do
      other = Model::Generator.authority(domain: "http://proxies-#{Random.new.hex(4)}.test").save!
      row = Model::DeviceProxy.new
      row.authority_id = other.id.as(String)
      row.slug = "elsewhere"
      row.name = "Elsewhere"
      row.save!

      headers = Spec::Authentication.headers
      JSON.parse(client.get(DeviceProxies.base_route, headers: headers).body).as_a.should be_empty
      client.get("#{DeviceProxies.base_route}#{row.id}", headers: headers).status_code.should eq 404
      client.delete("#{DeviceProxies.base_route}#{row.id}", headers: headers).status_code.should eq 404
      Model::DeviceProxy.find?(row.id.as(UUID)).should_not be_nil
    ensure
      other.try &.destroy
    end
  end
end
