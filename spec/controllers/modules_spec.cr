require "../helper"
require "timecop"

module PlaceOS::Api
  describe Modules do
    before_each do
      Model::Module.clear
      Model::ControlSystem.clear
    end

    Spec.test_404(Modules.base_route, model_name: Model::Module.table_name)

    describe "CRUD operations", tags: "crud" do
      Spec.test_crd(klass: Model::Module, controller_klass: Modules)

      it "update preserves logic module connection status" do
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver).save!

        mod.connected = false

        id = mod.id.as(String)
        path = File.join(Modules.base_route, id)

        result = client.patch(
          path: path,
          body: mod.to_json,
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        updated = Model::Module.from_trusted_json(result.body)
        updated.id.should eq mod.id
        updated.connected.should be_true
      end

      it "update" do
        driver = Model::Generator.driver(role: Model::Driver::Role::Service).save!
        mod = Model::Generator.module(driver: driver).save!

        connected = mod.connected
        mod.connected = !connected

        id = mod.id.as(String)
        path = File.join(Modules.base_route, id)

        result = client.patch(
          path: path,
          body: mod.to_json,
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        updated = Model::Module.from_trusted_json(result.body)
        updated.id.should eq mod.id
        updated.connected.should eq !connected
      end

      it "can update logic modules as a management user" do
        control_system = Model::Generator.control_system
        control_system.zones << Spec::Authentication.org_zone.id.as(String)
        control_system.zones_will_change!
        control_system.save!

        # ensure the user can't edit modules that are not logics
        ser_driver = Model::Generator.driver(role: Model::Driver::Role::Service).save!
        protected_mod = Model::Generator.module(driver: ser_driver).save!

        connected = protected_mod.connected
        protected_mod.connected = !connected

        id = protected_mod.id.as(String)
        path = File.join(Modules.base_route, id)

        result = client.patch(
          path: path,
          body: protected_mod.to_json,
          headers: Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"]),
        )
        result.status_code.should eq 403

        # ensure they can edit modules they have access to
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver, control_system: control_system).save!

        connected = mod.connected
        mod.connected = !connected

        id = mod.id.as(String)
        path = File.join(Modules.base_route, id)

        result = client.patch(
          path: path,
          body: mod.to_json,
          headers: Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"]),
        )

        result.status_code.should eq 200
        updated = Model::Module.from_trusted_json(result.body)
        updated.id.should eq mod.id
      end

      it "POST endpoint should discard read-only field updates" do
        mod = PlaceOS::Model::Generator.module
        mod_json = JSON.parse(mod.to_json)
        mod_json.as_h["has_runtime_error"] = JSON::Any.new(true)
        mod_json.as_h["error_timestamp"] = JSON::Any.new(0)

        groups = [] of String
        result = client.post(Modules.base_route, body: mod_json.to_json,
          headers: Spec::Authentication.headers(sys_admin: true, support: true, groups: groups))
        result.status_code.should eq 201
        mod1 = PlaceOS::Model::Module.from_trusted_json(result.body)

        result = client.get(path: File.join(Modules.base_route, mod1.id.as(String)),
          headers: Spec::Authentication.headers)

        result.status_code.should eq 200

        mod2 = PlaceOS::Model::Module.from_json(result.body)
        mod2.has_runtime_error.should be_false
        mod2.error_timestamp.should be_nil
      end
    end

    describe "POST / with system_id" do
      # `Generator.module` picks a random driver role, and logic modules come with their own parent system
      non_logic_driver = -> { Model::Generator.driver(role: Model::Driver::Role::Service).save! }
      it "creates the module and adds it to the system" do
        sys = Model::Generator.control_system.save!
        mod = Model::Generator.module(driver: non_logic_driver.call)

        params = HTTP::Params{"system_id" => sys.id.as(String)}
        result = client.post("#{Modules.base_route}?#{params}", body: mod.to_json, headers: Spec::Authentication.headers)
        result.status_code.should eq 201

        created = Model::Module.from_trusted_json(result.body)
        Model::Module.find?(created.id.as(String)).should_not be_nil

        sys = Model::ControlSystem.find!(sys.id.as(String))
        sys.modules.should eq [created.id]
      end

      it "doesn't add a logic module to its parent system twice" do
        sys = Model::Generator.control_system.save!
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver, control_system: sys)

        params = HTTP::Params{"system_id" => sys.id.as(String)}
        result = client.post("#{Modules.base_route}?#{params}", body: mod.to_json, headers: Spec::Authentication.headers)
        result.status_code.should eq 201

        created = Model::Module.from_trusted_json(result.body)
        sys = Model::ControlSystem.find!(sys.id.as(String))
        sys.modules.should eq [created.id]
      end

      it "rejects a logic module whose control_system_id doesn't match system_id" do
        parent = Model::Generator.control_system.save!
        other = Model::Generator.control_system.save!
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver, control_system: parent)

        params = HTTP::Params{"system_id" => other.id.as(String)}
        result = client.post("#{Modules.base_route}?#{params}", body: mod.to_json, headers: Spec::Authentication.headers)
        result.status_code.should eq 422

        Model::Module.count.should eq 0
        Model::ControlSystem.find!(parent.id.as(String)).modules.should be_empty
        Model::ControlSystem.find!(other.id.as(String)).modules.should be_empty
      end

      it "returns 404 and doesn't create the module when the system doesn't exist" do
        mod = Model::Generator.module(driver: non_logic_driver.call)

        params = HTTP::Params{"system_id" => "sys-does-not-exist"}
        result = client.post("#{Modules.base_route}?#{params}", body: mod.to_json, headers: Spec::Authentication.headers)
        result.status_code.should eq 404

        Model::Module.count.should eq 0
      end

      it "leaves the system unchanged when the module is invalid" do
        sys = Model::Generator.control_system.save!
        version = sys.version
        mod = Model::Generator.module(driver: non_logic_driver.call)
        mod.uri = "not-a-uri"

        params = HTTP::Params{"system_id" => sys.id.as(String)}
        result = client.post("#{Modules.base_route}?#{params}", body: mod.to_json, headers: Spec::Authentication.headers)
        result.status_code.should eq 422

        Model::Module.count.should eq 0
        sys = Model::ControlSystem.find!(sys.id.as(String))
        sys.modules.should be_empty
        sys.version.should eq version
      end

      it "forbids users without access to the system" do
        sys = Model::Generator.control_system.save!
        mod = Model::Generator.module(driver: non_logic_driver.call)

        params = HTTP::Params{"system_id" => sys.id.as(String)}
        result = client.post(
          "#{Modules.base_route}?#{params}",
          body: mod.to_json,
          headers: Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"]),
        )
        result.status_code.should eq 403

        Model::Module.count.should eq 0
        Model::ControlSystem.find!(sys.id.as(String)).modules.should be_empty
      end
    end

    describe "index", tags: "search" do
      it "queries by parent driver" do
        name = random_name

        driver = Model::Generator.driver
        driver.name = name
        driver.save!

        # Module name is dependent on the driver's name
        doc = Model::Generator.module(driver: driver).save!
        doc.persisted?.should be_true

        params = HTTP::Params.encode({"q" => name})
        path = "#{Modules.base_route.rstrip('/')}?#{params}"
        response = client.get(path, headers: Spec::Authentication.headers)
        response.status_code.should eq 200
        ids = Array(Hash(String, JSON::Any)).from_json(response.body).map(&.["id"].as_s)
        ids.should contain(doc.id)
      end

      it "looks up by system_id" do
        mod = Model::Generator.module.save!
        sys = Model::Generator.control_system
        sys.modules = [mod.id.as(String)]
        sys.save!

        # Call the index method of the controller
        params = HTTP::Params{"control_system_id" => sys.id.as(String)}
        response = client.get(
          "#{Modules.base_route}?#{params}",
          headers: Spec::Authentication.headers,
        )

        response.status_code.should eq 200
        response.headers["X-Total-Count"].should eq("1")
        Array(Hash(String, JSON::Any)).from_json(response.body.to_s).map(&.["id"].as_s).first?.should eq(mod.id)
      end

      it "ensures management users can only see the modules they have access to" do
        Model::Generator.module.save!
        Model::Generator.module.save!
        Model::Generator.module.save!
        # The scoped whole-list deliberately excludes logic modules
        # (`mod.role <> 99` in the zone-scope CTE, inherited from the
        # group-permissions work) — and Generator.module rolls a RANDOM driver
        # role, so the visible module must be pinned to a non-logic role or
        # this example fails ~1 run in 5.
        service_driver = Model::Generator.driver(role: Model::Driver::Role::Service).save!
        mod = Model::Generator.module(driver: service_driver).save!
        sys = Model::Generator.control_system
        sys.zones << Spec::Authentication.org_zone.id.as(String)
        sys.zones_will_change!
        sys.modules = [mod.id.as(String)]
        sys.save!

        # ensure regular users can't use the route
        params = HTTP::Params{"control_system_id" => sys.id.as(String)}
        response = client.get(
          "#{Modules.base_route}?#{params}",
          headers: Spec::Authentication.headers(sys_admin: false, support: false),
        )
        response.status_code.should eq 403

        # management users can see the list of modules in a control system
        params = HTTP::Params{"control_system_id" => sys.id.as(String)}
        response = client.get(
          "#{Modules.base_route}?#{params}",
          headers: Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"]),
        )
        response.status_code.should eq 200

        # Admins can see everything
        response = client.get(Modules.base_route, headers: Spec::Authentication.headers)
        response.status_code.should eq 200
        response.headers["X-Total-Count"].to_i.should be > 1

        # Management can only see the one
        response = client.get(
          Modules.base_route,
          headers: Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"]),
        )
        response.status_code.should eq 200
        response.headers["X-Total-Count"].should eq("1")
        Array(Hash(String, JSON::Any)).from_json(response.body.to_s).map(&.["id"].as_s).first?.should eq(mod.id)
      end

      context "query parameter" do
        it "as_of" do
          mod1 = Model::Generator.module
          mod1.connected = true
          Timecop.freeze(2.days.ago) do
            mod1.save!
          end
          mod1.persisted?.should be_true

          mod2 = Model::Generator.module
          mod2.connected = true
          mod2.save!
          mod2.persisted?.should be_true

          params = HTTP::Params.encode({"as_of" => (mod1.updated_at.try &.to_unix).to_s})
          path = "#{Modules.base_route}?#{params}"

          response = client.get(path, headers: Spec::Authentication.headers)
          response.status_code.should eq 200
          results = Array(Hash(String, JSON::Any)).from_json(response.body).map(&.["id"].as_s)
          results.should contain(mod1.id)
          results.should_not contain(mod2.id)
        end

        it "no_logic" do
          driver = Model::Generator.driver(role: Model::Driver::Role::Service).save!
          mod = Model::Generator.module(driver: driver)
          mod.role = Model::Driver::Role::Service
          mod.save!

          params = HTTP::Params.encode({"no_logic" => "true"})
          path = "#{Modules.base_route}?#{params}"

          response = client.get(path, headers: Spec::Authentication.headers)
          response.status_code.should eq 200
          results = Array(Hash(String, JSON::Any)).from_json(response.body)
          results.should_not be_empty
          results.all? { |r| r["role"].as_i != Model::Driver::Role::Logic.to_i }.should be_true
          results.any? { |r| r["id"].as_s == mod.id }.should be_true
        end
      end

      it "only returns matches" do
        name_one = random_name
        driver_one = Model::Generator.driver
        driver_one.name = name_one
        driver_one.save!
        doc_one = Model::Generator.module(driver: driver_one).save!
        doc_one.persisted?.should be_true

        name_two = random_name
        driver_two = Model::Generator.driver
        driver_two.name = name_two
        driver_two.save!
        doc_two = Model::Generator.module(driver: driver_two).save!
        doc_two.persisted?.should be_true

        params = HTTP::Params.encode({"q" => name_one})
        path = "#{Modules.base_route.rstrip('/')}?#{params}"

        response = client.get(path, headers: Spec::Authentication.headers)
        response.status_code.should eq 200
        ids = Array(Hash(String, JSON::Any)).from_json(response.body).map(&.["id"].as_s)
        ids.should contain(doc_one.id)
        ids.should_not contain(doc_two.id)
      end
    end

    describe "GET /modules/:id/state/:key" do
      it "returns the value as serialised JSON" do
        mod = Model::Generator.module.save!
        PlaceOS::Driver::RedisStorage.new(mod.id.as(String))["power"] = %({"on":true})

        response = client.get(File.join(Modules.base_route, "#{mod.id}/state/power"), headers: Spec::Authentication.headers)
        response.status_code.should eq 200
        String.from_json(response.body).should eq %({"on":true})

        value = client.get(File.join(Modules.base_route, "#{mod.id}/state/power/value"), headers: Spec::Authentication.headers)
        value.status_code.should eq 200
        JSON.parse(value.body).should eq JSON.parse(%({"on":true}))
        mod.destroy
      end

      it "returns null when the key isn't set" do
        mod = Model::Generator.module.save!

        response = client.get(File.join(Modules.base_route, "#{mod.id}/state/unset_status"), headers: Spec::Authentication.headers)
        response.status_code.should eq 200
        String.from_json(response.body).should eq "null"

        value = client.get(File.join(Modules.base_route, "#{mod.id}/state/unset_status/value"), headers: Spec::Authentication.headers)
        value.status_code.should eq 200
        JSON.parse(value.body).raw.should be_nil
        mod.destroy
      end
    end

    describe "GET /modules/:id/settings" do
      it "collates Module settings" do
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        driver_settings_string = %(value: 0\nscreen: 0\nfrangos: 0\nchop: 0)
        Model::Generator.settings(driver: driver, settings_string: driver_settings_string).save!

        control_system = Model::Generator.control_system.save!
        control_system_settings_string = %(frangos: 1)
        Model::Generator.settings(control_system: control_system, settings_string: control_system_settings_string).save!

        zone = Model::Generator.zone.save!
        zone_settings_string = %(screen: 1)
        Model::Generator.settings(zone: zone, settings_string: zone_settings_string).save!

        control_system.zones = [zone.id.as(String)]
        control_system.update!

        mod = Model::Generator.module(driver: driver, control_system: control_system).save!
        module_settings_string = %(value: 2\n)
        Model::Generator.settings(mod: mod, settings_string: module_settings_string).save!

        expected_settings_ids = [
          mod.settings,
          control_system.settings,
          zone.settings,
          driver.settings,
        ].flat_map(&.compact_map(&.id)).reverse!

        path = File.join(Modules.base_route, "#{mod.id}/settings")
        result = client.get(
          path: path,
          headers: Spec::Authentication.headers,
        )

        result.success?.should be_true

        settings = Array(Hash(String, JSON::Any)).from_json(result.body)
        settings_hierarchy_ids = settings.map &.["id"].to_s

        settings_hierarchy_ids.should eq expected_settings_ids
        {mod, control_system, zone, driver}.each &.destroy
      end

      it "returns an empty array for a logic module without associated settings" do
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!

        control_system = Model::Generator.control_system.save!

        zone = Model::Generator.zone.save!

        control_system.zones = [zone.id.as(String)]
        control_system.update!

        mod = Model::Generator.module(driver: driver, control_system: control_system).save!
        path = File.join(Modules.base_route, "#{mod.id}/settings")

        result = client.get(
          path: path,
          headers: Spec::Authentication.headers,
        )

        unless result.success?
          puts "\ncode: #{result.status_code} body: #{result.body}"
        end

        result.success?.should be_true
        Array(JSON::Any).from_json(result.body).should be_empty
      end

      it "returns an empty array for a module without associated settings" do
        driver = Model::Generator.driver(role: Model::Driver::Role::Service).save!
        mod = Model::Generator.module(driver: driver).save!
        path = File.join(Modules.base_route, "#{mod.id}/settings")

        result = client.get(
          path: path,
          headers: Spec::Authentication.headers,
        )

        unless result.success?
          puts "\ncode: #{result.status_code} body: #{result.body}"
        end

        result.success?.should be_true
        Array(JSON::Any).from_json(result.body).should be_empty
      end

      describe "POST /:id/ping" do
        it "fails for logic module" do
          driver = Model::Generator.driver(role: Model::Driver::Role::Logic)
          mod = Model::Generator.module(driver: driver).save!
          path = File.join(Modules.base_route, "#{mod.id}/ping")
          result = client.post(
            path: path,
            headers: Spec::Authentication.headers,
          )

          result.success?.should be_false
          result.status_code.should eq 422
        end

        it "pings a module" do
          driver = Model::Generator.driver(role: Model::Driver::Role::Device)
          driver.default_port = 8080
          driver.save!
          mod = Model::Generator.module(driver: driver)
          mod.ip = "127.0.0.1"
          mod.save!

          path = File.join(Modules.base_route, "#{mod.id}/ping")
          result = client.post(
            path: path,
            headers: Spec::Authentication.headers,
          )

          body = JSON.parse(result.body)
          result.success?.should be_true
          body["pingable"].should be_true
        end

        describe "scopes" do
          Spec.test_controller_scope(Modules)

          it "requires the read scope for collated settings" do
            parent = Model::Generator.module.save!
            path = File.join(Modules.base_route, "#{parent.id}/settings")

            _, unscoped = Spec::Authentication.authentication(scope: [PlaceOS::Model::UserJWT::Scope.new("zones", :read)])
            client.get(path, headers: unscoped).status_code.should eq 403

            _, write_only = Spec::Authentication.authentication(scope: [PlaceOS::Model::UserJWT::Scope.new("modules", :write)])
            client.get(path, headers: write_only).status_code.should eq 403

            _, scoped = Spec::Authentication.authentication(scope: [PlaceOS::Model::UserJWT::Scope.new("modules", :read)])
            client.get(path, headers: scoped).status_code.should eq 200
          end

          it "checks scope on update" do
            _, scoped_headers = Spec::Authentication.authentication(scope: [PlaceOS::Model::UserJWT::Scope.new("modules", PlaceOS::Model::UserJWT::Scope::Access::Write)])
            driver = Model::Generator.driver(role: Model::Driver::Role::Service).save!
            mod = Model::Generator.module(driver: driver).save!

            connected = mod.connected
            mod.connected = !connected

            id = mod.id.as(String)
            path = File.join(Modules.base_route, id)

            result = Scopes.update(path, mod, scoped_headers)

            result.status_code.should eq 200
            updated = Model::Module.from_trusted_json(result.body)
            updated.id.should eq mod.id
            updated.connected.should eq !connected

            _, scoped_headers = Spec::Authentication.authentication(scope: [PlaceOS::Model::UserJWT::Scope.new("modules", PlaceOS::Model::UserJWT::Scope::Access::Read)])
            result = Scopes.update(path, mod, scoped_headers)

            result.success?.should be_false
            result.status_code.should eq 403
          end
        end
      end
    end

    describe "POST /:id/start and POST /:id/stop" do
      it "allows support users to start and stop modules" do
        control_system = Model::Generator.control_system
        control_system.zones << Spec::Authentication.org_zone.id.as(String)
        control_system.zones_will_change!
        control_system.save!

        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver, control_system: control_system)
        mod.running = false
        mod.save!

        id = mod.id.as(String)
        start_path = File.join(Modules.base_route, id, "start")
        stop_path = File.join(Modules.base_route, id, "stop")

        # Test that admin user can start a module
        result = client.post(
          path: start_path,
          headers: Spec::Authentication.headers(sys_admin: false, support: true),
        )

        result.status_code.should eq 200
        mod.reload!
        mod.running.should be_true

        # Test that admin user can stop a module
        result = client.post(
          path: stop_path,
          headers: Spec::Authentication.headers(sys_admin: false, support: true),
        )

        result.status_code.should eq 200
        mod.reload!
        mod.running.should be_false
      end
    end

    describe "support-subsystem permissions" do
      # Build a logic module attached to a control system whose only zone is
      # `zone`. The module derives its zones from that system, so granting on
      # `zone` (via a "support" GroupZone) gates access to the module.
      support_setup = ->(zone : Model::Zone) {
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        control_system = Model::Generator.control_system
        control_system.zones = [zone.id.as(String)]
        control_system.save!
        mod = Model::Generator.module(driver: driver, control_system: control_system)
        mod.running = false
        mod.save!
        mod
      }

      it "allows POST create for a user granted Create on the module's system zone" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!

        zone = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Create).save!

        # a system the new logic module attaches to, scoped to `zone`
        control_system = Model::Generator.control_system
        control_system.zones = [zone.id.as(String)]
        control_system.save!

        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver, control_system: control_system)
        mod.running = false

        result = client.post(Modules.base_route, body: mod.to_json, headers: headers)
        result.status_code.should eq 201

        created = Model::Module.from_trusted_json(result.body)
        created.destroy
        zone.destroy
      end

      it "rejects POST create when the user has only Read on the system zone" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!

        zone = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        control_system = Model::Generator.control_system
        control_system.zones = [zone.id.as(String)]
        control_system.save!

        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver, control_system: control_system)
        mod.running = false

        result = client.post(Modules.base_route, body: mod.to_json, headers: headers)
        result.status_code.should eq 403
        zone.destroy
      end

      it "allows PATCH update with Update on both sides, rejects with only Read" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, update_headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        path = File.join(Modules.base_route, mod.id.as(String))

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Update).save!

        result = client.patch(path: path, body: mod.to_json, headers: update_headers)
        result.status_code.should eq 200

        # downgrade both sides to Read only => denied
        gu.permissions = Model::Permissions::Read.to_i
        gu.save!
        gz.permissions = Model::Permissions::Read.to_i
        gz.save!

        result = client.patch(path: path, body: mod.to_json, headers: update_headers)
        result.status_code.should eq 403

        mod.destroy
        zone.destroy
      end

      it "allows DELETE with Delete on both sides, rejects without" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        # Only Read => destroy denied
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        mod = support_setup.call(zone)
        path = File.join(Modules.base_route, mod.id.as(String))

        result = client.delete(path: path, headers: headers)
        result.status_code.should eq 403
        Model::Module.find?(mod.id.as(String)).should_not be_nil

        # grant Delete on both sides => allowed
        gu.permissions = Model::Permissions::Delete.to_i
        gu.save!
        gz.permissions = Model::Permissions::Delete.to_i
        gz.save!

        result = client.delete(path: path, headers: headers)
        result.success?.should be_true
        Model::Module.find?(mod.id.as(String)).should be_nil

        zone.destroy
      end

      it "rejects mutation of a module whose zones the user has no GroupZone reach for" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        # user has Manage on the group/zone A, but the module lives in zone B
        zone_a = Model::Generator.zone.save!
        zone_b = Model::Generator.zone.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!
        Model::Generator.group_zone(group: group, zone: zone_a, permissions: Model::Permissions::Manage).save!

        mod = support_setup.call(zone_b)
        path = File.join(Modules.base_route, mod.id.as(String))

        result = client.delete(path: path, headers: headers)
        result.status_code.should eq 403
        Model::Module.find?(mod.id.as(String)).should_not be_nil

        mod.destroy
        zone_a.destroy
        zone_b.destroy
      end

      it "gates start/stop on the Operate bit" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        start_path = File.join(Modules.base_route, mod.id.as(String), "start")
        stop_path = File.join(Modules.base_route, mod.id.as(String), "stop")

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        # Delete bit is present but Operate is not => start denied
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Delete).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Delete).save!

        result = client.post(path: start_path, headers: headers)
        result.status_code.should eq 403
        mod.reload!
        mod.running.should be_false

        # grant Operate on both sides => start allowed
        gu.permissions = Model::Permissions::Operate.to_i
        gu.save!
        gz.permissions = Model::Permissions::Operate.to_i
        gz.save!

        result = client.post(path: start_path, headers: headers)
        result.status_code.should eq 200
        mod.reload!
        mod.running.should be_true

        result = client.post(path: stop_path, headers: headers)
        result.status_code.should eq 200
        mod.reload!
        mod.running.should be_false

        mod.destroy
        zone.destroy
      end

      it "lets a support-JWT user start regardless of group grants" do
        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        start_path = File.join(Modules.base_route, mod.id.as(String), "start")

        result = client.post(
          path: start_path,
          headers: Spec::Authentication.headers(sys_admin: false, support: true),
        )
        result.status_code.should eq 200
        mod.reload!
        mod.running.should be_true

        mod.destroy
        zone.destroy
      end

      it "lets admin and support JWT users create and destroy without any group" do
        zone = Model::Generator.zone.save!

        control_system = Model::Generator.control_system
        control_system.zones = [zone.id.as(String)]
        control_system.save!

        # support JWT create
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver, control_system: control_system)
        mod.running = false

        result = client.post(
          Modules.base_route,
          body: mod.to_json,
          headers: Spec::Authentication.headers(sys_admin: false, support: true),
        )
        result.status_code.should eq 201
        created = Model::Module.from_trusted_json(result.body)

        # admin JWT destroy
        result = client.delete(
          path: File.join(Modules.base_route, created.id.as(String)),
          headers: Spec::Authentication.headers(sys_admin: true, support: true),
        )
        result.success?.should be_true
        Model::Module.find?(created.id.as(String)).should be_nil

        zone.destroy
      end

      # ---- read scoping ----

      # A non-logic (device) module referenced by a control system scoped to
      # `zone`. Device modules are reachable via the system's `modules` array,
      # so the module derives its zones from that system.
      device_in_zone = ->(zone : Model::Zone) {
        driver = Model::Generator.driver(role: Model::Driver::Role::Device).save!
        mod = Model::Generator.module(driver: driver).save!
        cs = Model::Generator.control_system
        cs.zones = [zone.id.as(String)]
        cs.modules = [mod.id.as(String)]
        cs.save!
        {cs, mod}
      }

      it "allows show for a support user with Read on the module's zone" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        cs, mod = device_in_zone.call(zone)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        result = client.get(path: "#{Modules.base_route}#{mod.id}", headers: headers)
        result.status_code.should eq 200

        mod.destroy
        cs.destroy
        zone.destroy
      end

      it "rejects show for a support user without a grant on the module's zone" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        cs, mod = device_in_zone.call(zone)

        # group exists but has no GroupZone reach to the module's zone
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!

        result = client.get(path: "#{Modules.base_route}#{mod.id}", headers: headers)
        result.status_code.should eq 403

        mod.destroy
        cs.destroy
        zone.destroy
      end

      it "allows index?control_system_id= with Read on the system zones and lists the modules" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        cs, mod = device_in_zone.call(zone)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        result = client.get(path: "#{Modules.base_route}?control_system_id=#{cs.id}", headers: headers)
        result.status_code.should eq 200
        JSON.parse(result.body).as_a.map(&.["id"].as_s).should contain(mod.id.as(String))

        mod.destroy
        cs.destroy
        zone.destroy
      end

      it "rejects index?control_system_id= for a support user without a grant" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        cs, mod = device_in_zone.call(zone)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!

        result = client.get(path: "#{Modules.base_route}?control_system_id=#{cs.id}", headers: headers)
        result.status_code.should eq 403

        mod.destroy
        cs.destroy
        zone.destroy
      end

      it "gates the whole module list: 403 with no accessible zones, 200 (scoped) with a grant" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        cs, mod = device_in_zone.call(zone)

        # no group/grant => no accessible zones => 403
        client.get(path: Modules.base_route, headers: headers).status_code.should eq 403

        # grant a reachable zone => allowed (result set is zone-scoped; contents
        # depend on ES indexing, so we only assert the gate opens)
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        client.get(path: Modules.base_route, headers: headers).status_code.should eq 200

        mod.destroy
        cs.destroy
        zone.destroy
      end

      it "requires the Read bit specifically for scoped module listing" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        cs, mod = device_in_zone.call(zone)

        # Create|Update qualifies the zone for writes, but listing needs Read
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create | Model::Permissions::Update).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Create | Model::Permissions::Update).save!

        client.get(path: Modules.base_route, headers: headers).status_code.should eq 403
        client.get(path: "#{Modules.base_route}?control_system_id=#{cs.id}", headers: headers).status_code.should eq 403

        mod.destroy
        cs.destroy
        zone.destroy
      end

      # ---- runtime routes (state / ping / exec / load / settings / error) ----

      it "gates GET state and state lookup on the Read bit" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        state_path = File.join(Modules.base_route, mod.id.as(String), "state")

        # seed some status state for the module in redis
        driver_proxy = PlaceOS::Driver::RedisStorage.new mod.id.as(String)
        driver_proxy["power"] = 1

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        # Update alone is not enough — state reads require the Read bit
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Update).save!

        client.get(path: state_path, headers: headers).status_code.should eq 403
        client.get(path: File.join(state_path, "power"), headers: headers).status_code.should eq 403

        # Read on both sides => allowed
        gu.permissions = Model::Permissions::Read.to_i
        gu.save!
        gz.permissions = Model::Permissions::Read.to_i
        gz.save!

        result = client.get(path: state_path, headers: headers)
        result.status_code.should eq 200
        Hash(String, String).from_json(result.body)["power"].should eq "1"

        result = client.get(path: File.join(state_path, "power"), headers: headers)
        result.status_code.should eq 200
        result.body.should contain "1"

        mod.destroy
        zone.destroy
      end

      it "gates POST ping on the Operate bit" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!

        driver = Model::Generator.driver(role: Model::Driver::Role::Device)
        driver.default_port = 8080
        driver.save!
        mod = Model::Generator.module(driver: driver)
        mod.ip = "127.0.0.1"
        mod.save!

        cs = Model::Generator.control_system
        cs.zones = [zone.id.as(String)]
        cs.modules = [mod.id.as(String)]
        cs.save!

        path = File.join(Modules.base_route, mod.id.as(String), "ping")

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        # Read alone is not enough — ping requires Operate
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        client.post(path: path, headers: headers).status_code.should eq 403

        # Operate on both sides => allowed
        gu.permissions = Model::Permissions::Operate.to_i
        gu.save!
        gz.permissions = Model::Permissions::Operate.to_i
        gz.save!

        result = client.post(path: path, headers: headers)
        result.status_code.should eq 200
        JSON.parse(result.body)["pingable"].should be_true

        mod.destroy
        cs.destroy
        zone.destroy
      end

      it "gates POST exec and load on the Operate bit" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        exec_path = File.join(Modules.base_route, mod.id.as(String), "exec", "some_method")
        load_path = File.join(Modules.base_route, mod.id.as(String), "load")

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        # Read alone is not enough — exec / load require Operate
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        client.post(path: exec_path, body: "[]", headers: headers).status_code.should eq 403
        client.post(path: load_path, headers: headers).status_code.should eq 403

        # Operate on both sides => past the auth gate. Core is not running in
        # the spec environment so only the auth outcome is asserted.
        gu.permissions = Model::Permissions::Operate.to_i
        gu.save!
        gz.permissions = Model::Permissions::Operate.to_i
        gz.save!

        client.post(path: exec_path, body: "[]", headers: headers).status_code.should_not eq 403
        client.post(path: load_path, headers: headers).status_code.should_not eq 403

        mod.destroy
        zone.destroy
      end

      it "gates GET settings on the Read bit, as the settings records themselves" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        settings = Model::Generator.settings(mod: mod, settings_string: %(value: 2\n)).save!
        path = File.join(Modules.base_route, mod.id.as(String), "settings")

        # no grant on the module's zones
        client.get(path: path, headers: headers).status_code.should eq 403

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        # a bit other than Read is not enough
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Operate).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Operate).save!

        client.get(path: path, headers: headers).status_code.should eq 403

        # Read on both sides => allowed
        gu.permissions = Model::Permissions::Read.to_i
        gu.save!
        gz.permissions = Model::Permissions::Read.to_i
        gz.save!

        result = client.get(path: path, headers: headers)
        result.status_code.should eq 200
        Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].to_s).should contain(settings.id.as(String))

        mod.destroy
        zone.destroy
      end

      it "gates GET state value on the Read bit, returning the stored JSON as is" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        state_path = File.join(Modules.base_route, mod.id.as(String), "state")
        PlaceOS::Driver::RedisStorage.new(mod.id.as(String))["power"] = %({"on":true,"level":2})

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Update).save!

        client.get(path: File.join(state_path, "power", "value"), headers: headers).status_code.should eq 403

        gu.permissions = Model::Permissions::Read.to_i
        gu.save!
        gz.permissions = Model::Permissions::Read.to_i
        gz.save!

        result = client.get(path: File.join(state_path, "power", "value"), headers: headers)
        result.status_code.should eq 200
        result.headers["Content-Type"].should start_with "application/json"
        JSON.parse(result.body).should eq JSON.parse(%({"on":true,"level":2}))

        # the existing lookup still returns the value encoded as a string
        String.from_json(client.get(path: File.join(state_path, "power"), headers: headers).body).should eq %({"on":true,"level":2})

        missing = client.get(path: File.join(state_path, "missing", "value"), headers: headers)
        missing.status_code.should eq 200
        missing.body.should eq "null"

        mod.destroy
        zone.destroy
      end

      it "gates GET logs on the Operate and Read bits" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        logs_path = File.join(Modules.base_route, mod.id.as(String), "logs?seconds=1")

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        gu = Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        gz = Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        # Read alone is not enough
        client.get(path: logs_path, headers: headers).status_code.should eq 403

        # nor is Operate alone
        gu.permissions = Model::Permissions::Operate.to_i
        gu.save!
        gz.permissions = Model::Permissions::Operate.to_i
        gz.save!
        client.get(path: logs_path, headers: headers).status_code.should eq 403

        # Operate and Read => past the auth gate. Only the auth outcome is asserted,
        # as core may not be running the module
        both = (Model::Permissions::Operate | Model::Permissions::Read).to_i
        gu.permissions = both
        gu.save!
        gz.permissions = both
        gz.save!
        client.get(path: logs_path, headers: headers).status_code.should_not eq 403

        # support users can always capture logs
        client.get(path: logs_path, headers: Spec::Authentication.headers(sys_admin: false, support: true)).status_code.should_not eq 403

        mod.destroy
        zone.destroy
      end

      it "validates the GET logs params" do
        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)
        logs_path = File.join(Modules.base_route, mod.id.as(String), "logs")
        headers = Spec::Authentication.headers

        client.get(path: "#{logs_path}?seconds=0", headers: headers).status_code.should eq 400
        client.get(path: "#{logs_path}?seconds=#{Modules::LOGS_MAX_SECONDS + 1}", headers: headers).status_code.should eq 400
        client.get(path: "#{logs_path}?seconds=1&level=loud", headers: headers).status_code.should eq 400
        client.get(path: "#{logs_path}?seconds=1&level=none", headers: headers).status_code.should eq 400

        mod.destroy
        zone.destroy
      end

      it "keeps GET error support-JWT only, even for Manage grants" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        mod = support_setup.call(zone)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Manage).save!

        result = client.get(path: File.join(Modules.base_route, mod.id.as(String), "error"), headers: headers)
        result.status_code.should eq 403

        mod.destroy
        zone.destroy
      end
    end
  end
end
