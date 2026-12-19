require "../helper"
require "timecop"

module PlaceOS::Api
  describe Settings do
    Spec.test_404(Settings.base_route, model_name: Model::Settings.table_name)

    describe "support user" do
      context "access" do
        it "index" do
          _, support_header = Spec::Authentication.authentication(sys_admin: false, support: true)
          sys = Model::Generator.control_system.save!
          setting = Model::Generator.settings(encryption_level: Encryption::Level::None, control_system: sys)
          setting.settings_string = "tree: 1"
          setting.save!
          result = client.get(
            path: File.join(Settings.base_route, "?parent_id=#{sys.id}"),
            headers: support_header,
          )

          result.status_code.should eq 200
        end

        it "show" do
          _, support_header = Spec::Authentication.authentication(sys_admin: false, support: true)
          sys = Model::Generator.control_system.save!
          setting = Model::Generator.settings(encryption_level: Encryption::Level::None, control_system: sys)
          setting.settings_string = "tree: 1"
          setting.save!
          result = client.get(
            path: File.join(Settings.base_route, setting.id.as(String)),
            headers: support_header,
          )

          result.status_code.should eq 200
        end
      end
    end

    describe "index", tags: "search" do
      it "searches on keys" do
        key = "skey#{Random.rand(99999)}"
        value = "sval#{Random.rand(99999)}"
        unencrypted = %({"#{key}": "#{value}"})
        settings = Model::Generator.settings(settings_string: unencrypted).save!

        params = HTTP::Params.encode({"q" => key})
        path = "#{Settings.base_route.rstrip('/')}?#{params}"

        result = client.get(
          path: path,
          headers: Spec::Authentication.headers
        )

        result.status_code.should eq 200

        returned = Array(Model::Settings).from_json(result.body)
        returned.map(&.id).should contain(settings.id)
        returned.first.keys.should contain(key)

        # only the keys are searchable — the settings body content is not
        params = HTTP::Params.encode({"q" => value})
        result = client.get(
          path: "#{Settings.base_route.rstrip('/')}?#{params}",
          headers: Spec::Authentication.headers
        )

        result.status_code.should eq 200
        Array(Model::Settings).from_json(result.body).map(&.id).should_not contain(settings.id)
      end

      it "decrypts what the caller may read in the search branch, never returning ciphertext" do
        key = "ekey#{Random.rand(99999)}"
        visible = Model::Generator.settings(
          settings_string: %({"#{key}": "value"}),
          encryption_level: Encryption::Level::Admin,
        ).save!
        hidden = Model::Generator.settings(
          settings_string: %({"#{key}": "hidden"}),
          encryption_level: Encryption::Level::NeverDisplay,
        ).save!

        params = HTTP::Params.encode({"q" => key})
        result = client.get(
          path: "#{Settings.base_route.rstrip('/')}?#{params}",
          headers: Spec::Authentication.headers
        )

        result.status_code.should eq 200
        result.body.should_not contain("\\u001b")
        returned = Array(Model::Settings).from_json(result.body)
        returned.find! { |s| s.id == visible.id }.settings_string.should eq %({"#{key}": "value"})
        returned.find! { |s| s.id == hidden.id }.settings_string.should eq ""
        returned.find! { |s| s.id == hidden.id }.keys.should eq [key]
      end

      it "rejects the search branch for non-support users" do
        _, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        result = client.get(path: Settings.base_route, headers: headers)
        result.status_code.should eq 403
      end

      it "returns settings for a set of parent ids" do
        systems = Array.new(2) { Model::Generator.control_system.save! }

        systems.map do |system|
          {Encryption::Level::None, Encryption::Level::Admin, Encryption::Level::NeverDisplay}.map do |level|
            Model::Generator.settings(encryption_level: level, control_system: system).save!
          end
        end

        sys, sys2 = systems

        result = client.get(
          path: File.join(Settings.base_route, "?parent_id=#{sys.id},#{sys2.id}"),
          headers: Spec::Authentication.headers
        )

        result.status_code.should eq 200

        returned_settings = Array(Model::Settings).from_json(result.body)

        returned_settings.size.should eq(6)

        never_displayed_settings, admin_settings, no_encryption_settings = returned_settings.in_groups_of(2).map(&.compact)

        never_displayed_settings.all?(&.encryption_level.never_display?).should be_true
        admin_settings.all?(&.encryption_level.admin?).should be_true
        no_encryption_settings.all?(&.encryption_level.none?).should be_true
      end

      it "returns settings for parent id" do
        sys = Model::Generator.control_system.save!
        settings = [
          Model::Generator.settings(encryption_level: Encryption::Level::None, control_system: sys),
          Model::Generator.settings(encryption_level: Encryption::Level::Admin, control_system: sys),
          Model::Generator.settings(encryption_level: Encryption::Level::NeverDisplay, control_system: sys),
        ]
        clear, admin, never_displayed = settings.map(&.save!)

        result = client.get(
          path: File.join(Settings.base_route, "?parent_id=#{sys.id}"),
          headers: Spec::Authentication.headers
        )

        result.status_code.should eq 200

        returned_settings = Array(JSON::Any)
          .from_json(result.body)
          .map { |j| Model::Settings.from_trusted_json(j.to_json) }
          .sort_by!(&.encryption_level)

        returned_clear, returned_admin, returned_never_displayed = returned_settings

        returned_clear.id.should eq clear.id
        returned_admin.id.should eq admin.id
        returned_never_displayed.id.should eq never_displayed.id

        returned_clear.is_encrypted?.should be_false
        returned_admin.is_encrypted?.should be_false
        # a level nobody reads back is emptied, the stored string is never returned
        returned_never_displayed.is_encrypted?.should be_false
        returned_never_displayed.settings_string.should eq ""
      end
    end

    describe "GET /settings/:id/history" do
      it "returns history for a master setting" do
        sys = Model::Generator.control_system.save!

        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, control_system: sys)
        setting.settings_string = "tree: 1"
        setting.save!

        Timecop.freeze(3.seconds.from_now) do
          setting.settings_string = "tree: 10"
          setting.save!
        end

        result = client.get(
          path: File.join(Settings.base_route, "/#{setting.id}/history"),
          headers: Spec::Authentication.headers
        )

        result.success?.should be_true
        result.headers["X-Total-Count"].should eq "2"
        result.headers["Content-Range"].should eq "sets 0-2/2"

        Array(JSON::Any).from_json(result.body).size.should eq 2

        result = client.get(
          path: File.join(Settings.base_route, "/#{setting.id}/history?limit=1"),
          headers: Spec::Authentication.headers
        )

        link = %(</api/engine/v2/settings/#{setting.id}/history?limit=1&offset=2>; rel="next")
        result.success?.should be_true
        result.headers["X-Total-Count"].should eq "2"
        result.headers["Content-Range"].should eq "sets 0-1/2"
        result.headers["Link"].should eq link

        {sys, setting}.each &.destroy
      end
    end

    describe "CRUD operations", tags: "crud" do
      Spec.test_crd(klass: Model::Settings, controller_klass: Settings)
      it "update" do
        settings = Model::Generator.settings(encryption_level: Encryption::Level::None).save!
        original_settings = settings.settings_string
        settings.settings_string = %(hello: "world"\n)

        id = settings.id.as(String)
        path = File.join(Settings.base_route, id)
        result = client.patch(
          path: path,
          body: settings.to_json,
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        updated = Model::Settings.from_trusted_json(result.body)

        updated.id.should eq settings.id
        updated.settings_string.should_not eq original_settings
        updated.destroy
      end
    end

    describe "support subsystem permissions" do
      # ----------------------------------------------------------------
      # 1. show / index(?parent_id=zone-…) gated on Read
      # ----------------------------------------------------------------

      it "allows show for a regular user with support Read on the parent zone" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        result = client.get(
          path: File.join(Settings.base_route, setting.id.as(String)),
          headers: headers,
        )
        result.status_code.should eq 200

        zone.destroy
      end

      it "allows index(?parent_id=zone-…) for a regular user with support Read on the parent zone" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        result = client.get(
          path: File.join(Settings.base_route, "?parent_id=#{zone.id}"),
          headers: headers,
        )
        result.status_code.should eq 200

        zone.destroy
      end

      it "rejects show for a regular user with no support grant on the parent zone" do
        _, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        result = client.get(
          path: File.join(Settings.base_route, setting.id.as(String)),
          headers: headers,
        )
        result.status_code.should eq 403

        zone.destroy
      end

      # ----------------------------------------------------------------
      # 2. create an UNENCRYPTED setting needs Create on both sides
      # ----------------------------------------------------------------

      it "allows create of an unencrypted setting with support Create on both sides" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Create).save!

        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"

        result = client.post(
          path: Settings.base_route,
          body: setting.to_json,
          headers: headers,
        )
        result.status_code.should eq 201

        created = Model::Settings.from_trusted_json(result.body)
        created.destroy
        zone.destroy
      end

      it "rejects create of an unencrypted setting when the user only has support Read" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"

        result = client.post(
          path: Settings.base_route,
          body: setting.to_json,
          headers: headers,
        )
        result.status_code.should eq 403

        zone.destroy
      end

      # ----------------------------------------------------------------
      # 3. update needs Update; destroy needs Delete (both sides)
      # ----------------------------------------------------------------

      it "allows update of an unencrypted setting with support Update on both sides" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Update).save!

        setting.settings_string = %(hello: "world"\n)
        result = client.patch(
          path: File.join(Settings.base_route, setting.id.as(String)),
          body: setting.to_json,
          headers: headers,
        )
        result.status_code.should eq 200

        zone.destroy
      end

      it "rejects update of an unencrypted setting when the user only has support Read" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save!

        setting.settings_string = %(hello: "world"\n)
        result = client.patch(
          path: File.join(Settings.base_route, setting.id.as(String)),
          body: setting.to_json,
          headers: headers,
        )
        result.status_code.should eq 403

        zone.destroy
      end

      it "allows destroy of an unencrypted setting with support Delete on both sides" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Delete).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Delete).save!

        result = client.delete(
          path: File.join(Settings.base_route, setting.id.as(String)),
          headers: headers,
        )
        result.status_code.should eq 202
        Model::Settings.find?(setting.id.as(String)).should be_nil

        zone.destroy
      end

      it "rejects destroy of an unencrypted setting when the user only has support Update" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Update).save!

        result = client.delete(
          path: File.join(Settings.base_route, setting.id.as(String)),
          headers: headers,
        )
        result.status_code.should eq 403

        zone.destroy
      end

      # ----------------------------------------------------------------
      # 4. ENCRYPTED settings: non-admin can never modify, admin can
      # ----------------------------------------------------------------

      it "rejects modify of an encrypted setting for a non-admin support-group user" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::Admin, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        # full support grant on both sides — still denied because encrypted
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Manage).save!

        result = client.delete(
          path: File.join(Settings.base_route, setting.id.as(String)),
          headers: headers,
        )
        result.status_code.should eq 403

        setting.destroy
        zone.destroy
      end

      it "allows an admin to modify an encrypted setting" do
        zone = Model::Generator.zone.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::Admin, zone: zone)
        setting.settings_string = "tree: 1"
        setting.save!

        result = client.delete(
          path: File.join(Settings.base_route, setting.id.as(String)),
          headers: Spec::Authentication.headers,
        )
        result.status_code.should eq 202
        Model::Settings.find?(setting.id.as(String)).should be_nil

        zone.destroy
      end

      # ----------------------------------------------------------------
      # 5. driver- parent: no zones => admin only
      # ----------------------------------------------------------------

      it "rejects modify of a driver- parent setting for a support-group user (no zones)" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        driver = Model::Generator.driver.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, driver: driver)
        setting.settings_string = "tree: 1"
        setting.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!

        result = client.delete(
          path: File.join(Settings.base_route, setting.id.as(String)),
          headers: headers,
        )
        result.status_code.should eq 403

        setting.destroy
        driver.destroy
      end

      it "allows an admin to modify a driver- parent setting" do
        driver = Model::Generator.driver.save!
        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, driver: driver)
        setting.settings_string = "tree: 1"
        setting.save!

        result = client.delete(
          path: File.join(Settings.base_route, setting.id.as(String)),
          headers: Spec::Authentication.headers,
        )
        result.status_code.should eq 202
        Model::Settings.find?(setting.id.as(String)).should be_nil

        driver.destroy
      end

      # ----------------------------------------------------------------
      # 6. sys- parent create, and admin bypass
      # ----------------------------------------------------------------

      it "allows create of an unencrypted setting on a sys- parent with support Create on both sides" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        zone = Model::Generator.zone.save!
        sys = Model::Generator.control_system
        sys.zones = [zone.id.as(String)]
        sys.save!

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Create).save!

        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, control_system: sys)
        setting.settings_string = "tree: 1"

        result = client.post(
          path: Settings.base_route,
          body: setting.to_json,
          headers: headers,
        )
        result.status_code.should eq 201

        created = Model::Settings.from_trusted_json(result.body)
        created.destroy
        sys.destroy
        zone.destroy
      end

      it "allows an admin to bypass support gating on create and destroy" do
        zone = Model::Generator.zone.save!

        setting = Model::Generator.settings(encryption_level: Encryption::Level::None, zone: zone)
        setting.settings_string = "tree: 1"

        result = client.post(
          path: Settings.base_route,
          body: setting.to_json,
          headers: Spec::Authentication.headers,
        )
        result.status_code.should eq 201
        created = Model::Settings.from_trusted_json(result.body)

        result = client.delete(
          path: File.join(Settings.base_route, created.id.as(String)),
          headers: Spec::Authentication.headers,
        )
        result.status_code.should eq 202

        zone.destroy
      end
    end

    describe "encryption levels" do
      levels = Encryption::Level.values
      plain = ->(level : Encryption::Level) { "secret_#{level.to_s.underscore}: value-#{level.to_s.underscore}\n" }

      # a zone under the org zone, with a setting at every level
      fixture = -> do
        zone = Model::Generator.zone
        zone.parent_id = Spec::Authentication.org_zone.id
        zone.save!
        settings = levels.to_h do |level|
          {level, Model::Generator.settings(settings_string: plain.call(level), encryption_level: level, zone: zone).save!}
        end
        {zone, settings}
      end

      # who reads the settings of that zone, and the highest level they see
      readers = -> do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        granted, granted_headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        # a member's bits are masked by each zone grant, so the grant decides
        Model::Generator.group_user(user: granted, group: group, permissions: Model::Permissions::All).save!
        {
          "admin"         => {Spec::Authentication.headers, Encryption::Level::Admin, group},
          "support"       => {Spec::Authentication.headers(sys_admin: false, support: true), Encryption::Level::Support, group},
          "zone admin"    => {Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"]), Encryption::Level::Support, group},
          "zone manager"  => {Spec::Authentication.headers(sys_admin: false, support: false, groups: ["concierge"]), Encryption::Level::Support, group},
          "support group" => {granted_headers, Encryption::Level::Support, group},
        }
      end

      expected = ->(level : Encryption::Level, highest : Encryption::Level) do
        !level.never_display? && level <= highest ? plain.call(level) : ""
      end

      it "returns what each reader may see and never the stored ciphertext" do
        zone, settings = fixture.call
        settings.each_value(&.is_encrypted?.should(be_true))

        readers.call.each do |name, (headers, highest, group)|
          Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Manage).save! if name == "support group"

          result = client.get(File.join(Settings.base_route, "?parent_id=#{zone.id}"), headers: headers)
          result.status_code.should eq(200), "index as #{name}"
          result.body.should_not contain("\\u001b")
          listed = Array(Model::Settings).from_json(result.body)
          listed.size.should eq levels.size
          listed.each do |setting|
            level = setting.encryption_level
            setting.settings_string.should eq(expected.call(level, highest)), "#{level} in index as #{name}"
            setting.keys.should eq ["secret_#{level.to_s.underscore}"]
          end

          settings.each do |level, setting|
            result = client.get(File.join(Settings.base_route, setting.id.as(String)), headers: headers)
            result.status_code.should eq(200), "show #{level} as #{name}"
            result.body.should_not contain("\\u001b")
            shown = Model::Settings.from_json(result.body)
            shown.settings_string.should eq(expected.call(level, highest)), "#{level} in show as #{name}"
            shown.keys.should eq ["secret_#{level.to_s.underscore}"]
          end
        end
      end

      it "returns history without ciphertext" do
        zone, settings = fixture.call
        readers.call.each do |name, (headers, highest, _group)|
          next if name == "support group"
          settings.each do |level, setting|
            result = client.get(File.join(Settings.base_route, "#{setting.id}/history"), headers: headers)
            # history is admin only
            unless name == "admin"
              result.status_code.should eq(403), "history as #{name}"
              next
            end
            result.status_code.should eq 200
            result.body.should_not contain("\\u001b")
            versions = Array(Model::Settings).from_json(result.body)
            versions.size.should eq 1
            versions.first.settings_string.should eq expected.call(level, highest)
          end
        end
        zone.destroy
      end

      it "returns the settings a system and module inherit without ciphertext" do
        zone, _settings = fixture.call
        system = Model::Generator.control_system
        system.zones = [Spec::Authentication.org_zone.id.as(String), zone.id.as(String)]
        system.save!
        driver = Model::Generator.driver(role: Model::Driver::Role::Logic).save!
        mod = Model::Generator.module(driver: driver, control_system: system).save!
        levels.each do |level|
          Model::Generator.settings(settings_string: plain.call(level), encryption_level: level, control_system: system).save!
          Model::Generator.settings(settings_string: plain.call(level), encryption_level: level, mod: mod).save!
          Model::Generator.settings(settings_string: plain.call(level), encryption_level: level, driver: driver).save!
        end

        # a user with no role, zone group or grant on the system's zones reads nothing
        # (the same spec user is given a grant on this zone below)
        outsider = Spec::Authentication.headers(sys_admin: false, support: false)
        client.get(File.join(Systems.base_route, "#{system.id}/settings"), headers: outsider).status_code.should eq 403
        client.get(File.join(Modules.base_route, "#{mod.id}/settings"), headers: outsider).status_code.should eq 403

        # system settings are read by everyone who may read the system's own settings
        readers.call.each do |name, (headers, highest, group)|
          Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Read).save! if name == "support group"

          result = client.get(File.join(Systems.base_route, "#{system.id}/settings"), headers: headers)
          result.status_code.should eq(200), "system settings as #{name}: #{result.status_code} #{result.body}"
          result.body.should_not contain("\\u001b")
          collated = Array(Model::Settings).from_json(result.body)
          collated.size.should eq levels.size * 2
          collated.each do |setting|
            setting.settings_string.should eq(expected.call(setting.encryption_level, highest)), "#{setting.encryption_level} of #{setting.parent_id} as #{name}"
          end

          # module settings have the same readers. Each inherited setting is
          # judged against its own parent: the shared driver has no zones, so
          # only support and admin users read past None on it
          driver_highest = name.in?("admin", "support") ? highest : Encryption::Level::None
          result = client.get(File.join(Modules.base_route, "#{mod.id}/settings"), headers: headers)
          result.status_code.should eq(200), "module settings as #{name}: #{result.status_code} #{result.body}"
          result.body.should_not contain("\\u001b")
          collated = Array(Model::Settings).from_json(result.body)
          collated.size.should eq levels.size * 4
          collated.each do |setting|
            reader = setting.parent_id == driver.id ? driver_highest : highest
            setting.settings_string.should eq(expected.call(setting.encryption_level, reader)), "#{setting.encryption_level} of #{setting.parent_id} as #{name}"
          end
        end

        # a device module is reached through the systems that list it
        device = Model::Generator.module(driver: Model::Generator.driver(role: Model::Driver::Role::Service).save!).save!
        Model::Generator.settings(settings_string: plain.call(Encryption::Level::Support), encryption_level: Encryption::Level::Support, mod: device).save!
        manager = Spec::Authentication.headers(sys_admin: false, support: false, groups: ["concierge"])
        client.get(File.join(Modules.base_route, "#{device.id}/settings"), headers: manager).status_code.should eq 403
        client.get(File.join(Settings.base_route, "?parent_id=#{device.id}"), headers: manager).status_code.should eq 403
        system.modules = system.modules + [device.id.as(String)]
        system.save!
        result = client.get(File.join(Settings.base_route, "?parent_id=#{device.id}"), headers: manager)
        result.status_code.should eq 200
        Array(Model::Settings).from_json(result.body).map(&.settings_string).should eq [plain.call(Encryption::Level::Support)]
        client.get(File.join(Modules.base_route, "#{device.id}/settings"), headers: manager).status_code.should eq 200
      end

      # A zone admin could read a Support record's ciphertext and store it in
      # a None record, which decrypts for everyone with the shared key.
      it "rejects ciphertext sent by a client" do
        zone, settings = fixture.call
        headers = Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"])
        stolen = Model::Settings.find!(settings[Encryption::Level::Admin].id.as(String)).settings_string
        stolen.should start_with("\e")

        before = Model::Settings.where(parent_id: zone.id.as(String)).count
        result = client.post(
          Settings.base_route,
          headers: headers,
          body: {parent_id: zone.id, encryption_level: 0, settings_string: stolen}.to_json,
        )
        result.status_code.should eq 422
        Model::Settings.where(parent_id: zone.id.as(String)).count.should eq before

        none = settings[Encryption::Level::None]
        {"patch", "put"}.each do |verb|
          result = client.exec(
            verb.upcase,
            File.join(Settings.base_route, none.id.as(String)),
            headers: headers,
            body: {settings_string: stolen}.to_json,
          )
          result.status_code.should eq 422
        end
        Model::Settings.find!(none.id.as(String)).decrypt_for(Encryption::Level::Admin).should eq plain.call(Encryption::Level::None)

        # admins are held to the same rule
        result = client.patch(
          File.join(Settings.base_route, none.id.as(String)),
          headers: Spec::Authentication.headers,
          body: {settings_string: stolen}.to_json,
        )
        result.status_code.should eq 422
      end

      it "lets zone admins and support group writers manage None and Support settings" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        granted, granted_headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: granted, group: group, permissions: Model::Permissions::Manage).save!

        [
          Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"]),
          granted_headers,
        ].each_with_index do |headers, index|
          zone = Model::Generator.zone
          zone.parent_id = Spec::Authentication.org_zone.id
          zone.save!
          Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Manage).save! if index == 1

          {Encryption::Level::None, Encryption::Level::Support}.each do |level|
            result = client.post(
              Settings.base_route,
              headers: headers,
              body: {parent_id: zone.id, encryption_level: level.value, settings_string: "door: open\n"}.to_json,
            )
            result.status_code.should eq(201), "create #{level}"
            created = Model::Settings.from_trusted_json(result.body)
            created.settings_string.should eq "door: open\n"
            path = File.join(Settings.base_route, created.id.as(String))

            result = client.patch(path, headers: headers, body: {settings_string: "door: closed\n"}.to_json)
            result.status_code.should eq(200), "update #{level}"
            Model::Settings.from_json(result.body).settings_string.should eq "door: closed\n"
            stored = Model::Settings.find!(created.id.as(String))
            stored.is_encrypted?.should be_true
            stored.decrypt_for(Encryption::Level::Support).should eq "door: closed\n"

            # sending the level it already has is not a change
            result = client.put(path, headers: headers, body: {encryption_level: level.value, settings_string: "door: ajar\n"}.to_json)
            result.status_code.should eq(200), "resend #{level}"
            Model::Settings.from_json(result.body).settings_string.should eq "door: ajar\n"

            client.delete(path, headers: headers).status_code.should eq(202), "destroy #{level}"
          end
        end
      end

      it "keeps Admin and NeverDisplay settings for admins" do
        zone, settings = fixture.call
        headers = Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"])

        {Encryption::Level::Admin, Encryption::Level::NeverDisplay}.each do |level|
          result = client.post(
            Settings.base_route,
            headers: headers,
            body: {parent_id: zone.id, encryption_level: level.value, settings_string: "door: open\n"}.to_json,
          )
          result.status_code.should eq(403), "create #{level}"

          path = File.join(Settings.base_route, settings[level].id.as(String))
          client.patch(path, headers: headers, body: {settings_string: "door: open\n"}.to_json).status_code.should eq 403
          client.delete(path, headers: headers).status_code.should eq 403
        end
      end

      it "rejects a change of level on an existing setting" do
        _zone, settings = fixture.call
        callers = {
          "admin"      => Spec::Authentication.headers,
          "zone admin" => Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"]),
        }

        callers.each do |name, headers|
          settings.each do |level, setting|
            path = File.join(Settings.base_route, setting.id.as(String))
            writable = name == "admin" || level <= Encryption::Level::Support

            (levels - [level]).each do |other|
              [
                {encryption_level: other.value}.to_json,
                {encryption_level: other.value, settings_string: "door: open\n"}.to_json,
              ].each do |body|
                {"PATCH", "PUT"}.each do |verb|
                  result = client.exec(verb, path, headers: headers, body: body)
                  # a record the caller cannot write is refused before its level is considered
                  result.status_code.should eq(writable ? 400 : 403), "#{verb} #{level} to #{other} as #{name}"
                  result.body.should contain("encryption_level cannot be changed") if writable
                end
              end
            end

            stored = Model::Settings.find!(setting.id.as(String))
            stored.encryption_level.should eq level
            stored.settings_string.should eq setting.settings_string
          end
        end
      end

      it "keeps zone managers and support users read only" do
        zone, settings = fixture.call
        [
          Spec::Authentication.headers(sys_admin: false, support: false, groups: ["concierge"]),
          Spec::Authentication.headers(sys_admin: false, support: true),
        ].each do |headers|
          result = client.post(
            Settings.base_route,
            headers: headers,
            body: {parent_id: zone.id, encryption_level: 0, settings_string: "door: open\n"}.to_json,
          )
          result.status_code.should eq 403

          {Encryption::Level::None, Encryption::Level::Support}.each do |level|
            path = File.join(Settings.base_route, settings[level].id.as(String))
            client.patch(path, headers: headers, body: {settings_string: "door: open\n"}.to_json).status_code.should eq 403
            client.delete(path, headers: headers).status_code.should eq 403
          end
        end
      end

      it "keeps a setting the caller cannot read when its empty value is sent back" do
        _zone, settings = fixture.call
        hidden = settings[Encryption::Level::NeverDisplay]
        path = File.join(Settings.base_route, hidden.id.as(String))

        [%(""), %("  ")].each do |blank|
          result = client.patch(path, headers: Spec::Authentication.headers, body: %({"settings_string": #{blank}}))
          result.status_code.should eq 200
          Model::Settings.from_json(result.body).settings_string.should eq ""
          Model::Settings.find!(hidden.id.as(String)).settings_json.should eq %({"secret_never_display":"value-never_display"})
        end

        # a new value still replaces it, and an empty object clears it
        result = client.patch(path, headers: Spec::Authentication.headers, body: {settings_string: "pin: 1234\n"}.to_json)
        result.status_code.should eq 200
        Model::Settings.from_json(result.body).settings_string.should eq ""
        Model::Settings.find!(hidden.id.as(String)).settings_json.should eq %({"pin":1234})

        result = client.patch(path, headers: Spec::Authentication.headers, body: {settings_string: "{}"}.to_json)
        result.status_code.should eq 200
        Model::Settings.find!(hidden.id.as(String)).keys.should be_empty

        # a level the caller can read is cleared by an empty value as before
        visible = settings[Encryption::Level::Support]
        result = client.patch(
          File.join(Settings.base_route, visible.id.as(String)),
          headers: Spec::Authentication.headers,
          body: {settings_string: ""}.to_json,
        )
        result.status_code.should eq 200
        Model::Settings.find!(visible.id.as(String)).keys.should be_empty
      end
    end

    describe "scopes" do
      Spec.test_controller_scope(Settings)

      it "checks scope on update" do
        _, scoped_headers = Spec::Authentication.authentication(scope: [PlaceOS::Model::UserJWT::Scope.new("settings", PlaceOS::Model::UserJWT::Scope::Access::Write)])
        settings = Model::Generator.settings(encryption_level: Encryption::Level::None).save!
        original_settings = settings.settings_string
        settings.settings_string = %(hello: "world"\n)

        id = settings.id.as(String)
        path = File.join(Settings.base_route, id)
        result = Scopes.update(path, settings, scoped_headers)

        result.status_code.should eq 200
        updated = Model::Settings.from_trusted_json(result.body)

        updated.id.should eq settings.id
        updated.settings_string.should_not eq original_settings
        updated.destroy

        _, scoped_headers = Spec::Authentication.authentication(scope: [PlaceOS::Model::UserJWT::Scope.new("settings", PlaceOS::Model::UserJWT::Scope::Access::Read)])
        result = Scopes.update(path, settings, scoped_headers)

        result.success?.should be_false
        result.status_code.should eq 403
      end
    end
  end
end
