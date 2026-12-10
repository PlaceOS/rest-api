require "../helper"

module PlaceOS::Api
  describe "write scope on mutating routes" do
    read_only = -> { Spec::Authentication.authentication(scope: [Model::UserJWT::Scope.new("public", :read)])[1] }
    full = -> { Spec::Authentication.authentication(scope: [Model::UserJWT::Scope::PUBLIC])[1] }

    # routes that resolve a record first, so a full-scope request for a missing id
    # gets past the scope check and stops at 404
    {
      {"POST", "/api/engine/v2/modules/mod-missing/start", nil},
      {"POST", "/api/engine/v2/modules/mod-missing/stop", nil},
      {"POST", "/api/engine/v2/modules/mod-missing/exec/power", "[]"},
      {"POST", "/api/engine/v2/modules/mod-missing/ping", nil},
      {"POST", "/api/engine/v2/modules/mod-missing/load", nil},
      {"POST", "/api/engine/v2/drivers/driver-missing/recompile", nil},
      {"POST", "/api/engine/v2/drivers/driver-missing/reload", nil},
      {"POST", "/api/engine/v2/repositories/repo-missing/pull", nil},
      {"PUT", "/api/engine/v2/systems/sys-missing/module/mod-missing", nil},
      {"PATCH", "/api/engine/v2/schema/schema-missing", %({"name":"x","schema":{}})},
      {"DELETE", "/api/engine/v2/schema/schema-missing", nil},
      {"DELETE", "/api/engine/v2/chatgpt/chats-missing", nil},
      {"POST", "/api/engine/v2/signage/playlists/playlist-missing/media/request_approval?group_id=4a1f3c9e-0000-4000-8000-000000000001", %({"message":"x"})},
    }.each do |method, path, body|
      it "#{method} #{path} requires write access" do
        client.exec(method, path, headers: read_only.call, body: body).status_code.should eq 403
        client.exec(method, path, headers: full.call, body: body).status_code.should_not eq 403
      end
    end

    # routes that act on the cluster straight away; their own specs cover full scope
    {
      {"POST", "/api/engine/v2/schema/", %({"name":"x","schema":{}})},
      {"POST", "/api/engine/v2/cluster/rebalance", nil},
      {"POST", "/api/engine/v2/source/resync", nil},
      {"POST", "/api/engine/v2/edges/monitoring/cleanup", nil},
    }.each do |method, path, body|
      it "#{method} #{path} requires write access" do
        client.exec(method, path, headers: read_only.call, body: body).status_code.should eq 403
      end
    end

    it "lets a read-only token read a module but not start it" do
      driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
      mod = Model::Generator.module(driver: driver).save!
      headers = read_only.call

      client.get("/api/engine/v2/modules/#{mod.id}", headers: headers).status_code.should eq 200
      client.post("/api/engine/v2/modules/#{mod.id}/start", headers: headers).status_code.should eq 403
      Model::Module.find!(mod.id.as(String)).running.should eq mod.running
    end
  end
end
