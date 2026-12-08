require "../helper"

module PlaceOS::Api
  describe Zones do
    Spec.test_404(Zones.base_route, model_name: Model::Zone.table_name)

    describe "index", tags: "search" do
      Spec.test_base_index(klass: Model::Zone, controller_klass: Zones)

      it "filters by single parent_id" do
        parent = Model::Generator.zone.save!
        child1 = Model::Generator.zone
        child1.parent_id = parent.id
        child1.save!
        child2 = Model::Generator.zone
        child2.parent_id = parent.id
        child2.save!

        params = HTTP::Params.encode({"parent_id" => parent.id.as(String)})
        path = "#{Zones.base_route}?#{params}"
        result = client.get(path, headers: Spec::Authentication.headers)

        result.success?.should be_true
        zones = Array(Hash(String, JSON::Any)).from_json(result.body)
        zone_ids = zones.map(&.["id"].as_s)
        zone_ids.should contain(child1.id)
        zone_ids.should contain(child2.id)

        parent.destroy
        child1.destroy
        child2.destroy
      end

      it "filters by video wall configuration" do
        tag = "wall-filter-#{Random.rand(1_000_000)}"
        wall = Model::Generator.zone
        wall.tags = Set{tag}
        wall.sign_layout = "11\n11"
        wall.save!
        plain = Model::Generator.zone
        plain.tags = Set{tag}
        plain.save!

        listed = ->(video_wall : String?) do
          params = {"tags" => tag}
          params["video_wall"] = video_wall if video_wall
          result = client.get("#{Zones.base_route}?#{HTTP::Params.encode(params)}", headers: Spec::Authentication.headers)
          result.success?.should be_true
          Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s).sort!
        end

        listed.call("true").should eq [wall.id.as(String)]
        listed.call("false").should eq [plain.id.as(String)]
        listed.call(nil).should eq [wall.id.as(String), plain.id.as(String)].sort!

        wall.destroy
        plain.destroy
      end

      it "filters by multiple parent_ids (comma-separated)" do
        parent1 = Model::Generator.zone.save!
        parent2 = Model::Generator.zone.save!
        parent3 = Model::Generator.zone.save!

        child1 = Model::Generator.zone
        child1.parent_id = parent1.id
        child1.save!

        child2 = Model::Generator.zone
        child2.parent_id = parent2.id
        child2.save!

        child3 = Model::Generator.zone
        child3.parent_id = parent3.id
        child3.save!

        # Query for children of parent1 and parent2 (should not include child3)
        parent_ids = "#{parent1.id},#{parent2.id}"
        params = HTTP::Params.encode({"parent_id" => parent_ids})
        path = "#{Zones.base_route}?#{params}"
        result = client.get(path, headers: Spec::Authentication.headers)

        result.success?.should be_true
        zones = Array(Hash(String, JSON::Any)).from_json(result.body)
        zone_ids = zones.map(&.["id"].as_s)
        zone_ids.should contain(child1.id)
        zone_ids.should contain(child2.id)
        zone_ids.should_not contain(child3.id)

        parent1.destroy
        parent2.destroy
        parent3.destroy
        child1.destroy
        child2.destroy
        child3.destroy
      end

      it "gets root zones with parent_id=root" do
        tag = "root-filter-#{random_name}"
        zone = -> { Model::Generator.zone.tap(&.tags = Set{tag}) }
        root1 = zone.call.save!
        root2 = zone.call.save!

        child = zone.call
        child.parent_id = root1.id
        child.save!

        params = HTTP::Params.encode({"parent_id" => "root", "tags" => tag})
        path = "#{Zones.base_route}?#{params}"
        result = client.get(path, headers: Spec::Authentication.headers)

        result.success?.should be_true
        zones = Array(Hash(String, JSON::Any)).from_json(result.body)
        zone_ids = zones.map(&.["id"].as_s)

        zone_ids.should contain(root1.id)
        zone_ids.should contain(root2.id)
        zone_ids.should_not contain(child.id)

        root1.destroy
        root2.destroy
        child.destroy
      end

      it "treats zones with parent_id='' as root for ?parent_id=root" do
        tag = "root-filter-#{random_name}"
        zone = -> { Model::Generator.zone.tap(&.tags = Set{tag}) }
        nil_root = zone.call.save!

        empty_root = zone.call.save!
        empty_root.parent_id = ""
        empty_root.save!

        child = zone.call
        child.parent_id = nil_root.id
        child.save!

        params = HTTP::Params.encode({"parent_id" => "root", "tags" => tag})
        path = "#{Zones.base_route}?#{params}"
        result = client.get(path, headers: Spec::Authentication.headers)

        result.success?.should be_true
        zone_ids = Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s)

        zone_ids.should contain(nil_root.id)
        zone_ids.should contain(empty_root.id)
        zone_ids.should_not contain(child.id)

        nil_root.destroy
        empty_root.destroy
        child.destroy
      end

      it "returns both empty-string roots and named-parent children when mixing root with explicit parent_ids" do
        tag = "root-filter-#{random_name}"
        zone = -> { Model::Generator.zone.tap(&.tags = Set{tag}) }
        nil_root = zone.call.save!

        empty_root = zone.call.save!
        empty_root.parent_id = ""
        empty_root.save!

        anchor = zone.call.save!
        anchor_child = zone.call
        anchor_child.parent_id = anchor.id
        anchor_child.save!

        unrelated = zone.call.save!

        params = HTTP::Params.encode({"parent_id" => "root,#{anchor.id}", "tags" => tag})
        path = "#{Zones.base_route}?#{params}"
        result = client.get(path, headers: Spec::Authentication.headers)

        result.success?.should be_true
        zone_ids = Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s)

        zone_ids.should contain(nil_root.id)
        zone_ids.should contain(empty_root.id)
        zone_ids.should contain(anchor_child.id)
        # anchor itself is a root, so it appears too
        zone_ids.should contain(anchor.id)
        zone_ids.should contain(unrelated.id)

        nil_root.destroy
        empty_root.destroy
        anchor.destroy
        anchor_child.destroy
        unrelated.destroy
      end

      it "includes children_count when requested" do
        parent = Model::Generator.zone.save!

        child1 = Model::Generator.zone
        child1.parent_id = parent.id
        child1.save!

        child2 = Model::Generator.zone
        child2.parent_id = parent.id
        child2.save!

        grandchild = Model::Generator.zone
        grandchild.parent_id = child1.id
        grandchild.save!

        params = HTTP::Params.encode({"parent_id" => parent.id.as(String), "include_children_count" => "true"})
        path = "#{Zones.base_route}?#{params}"
        result = client.get(path, headers: Spec::Authentication.headers)

        result.success?.should be_true
        zones = Array(Hash(String, JSON::Any)).from_json(result.body)

        child1_data = zones.find { |z| z["id"].as_s == child1.id }
        child2_data = zones.find { |z| z["id"].as_s == child2.id }

        child1_data.should_not be_nil
        child2_data.should_not be_nil

        child1_data.not_nil!["children_count"].as_i.should eq 1
        child2_data.not_nil!["children_count"].as_i.should eq 0

        parent.destroy
        child1.destroy
        child2.destroy
        grandchild.destroy
      end

      it "preserves include_children_count across paginated requests" do
        parent = Model::Generator.zone.save!

        children = Array(Model::Zone).new
        5.times do
          child = Model::Generator.zone
          child.parent_id = parent.id
          child.save!
          children << child
        end

        params = HTTP::Params.encode({
          "parent_id"              => parent.id.as(String),
          "include_children_count" => "true",
          "limit"                  => "2",
        })
        path = "#{Zones.base_route}?#{params}"
        result = client.get(path, headers: Spec::Authentication.headers)

        result.success?.should be_true

        link_header = result.headers["Link"]?
        link_header.should_not be_nil
        link_header.not_nil!.should contain("include_children_count=true")

        zones = Array(Hash(String, JSON::Any)).from_json(result.body)
        zones.size.should eq 2
        zones.each do |zone|
          zone["children_count"]?.should_not be_nil
        end

        parent.destroy
        children.each(&.destroy)
      end

      it "filters by group_id and forces children_count" do
        clear_group_tables
        authority = Model::Authority.find_by_domain("localhost").not_nil!

        anchor = Model::Generator.zone.save!
        descendant = Model::Generator.zone
        descendant.parent_id = anchor.id
        descendant.save!
        unrelated = Model::Generator.zone.save!

        group = Model::Generator.group(authority: authority).save!
        Model::Generator.group_zone(group: group, zone: anchor, permissions: Model::Permissions::Read).save!

        params = HTTP::Params.encode({"group_id" => group.id.to_s})
        result = client.get("#{Zones.base_route}?#{params}", headers: Spec::Authentication.headers)
        result.success?.should be_true

        zones = Array(Hash(String, JSON::Any)).from_json(result.body)
        ids = zones.map(&.["id"].as_s)
        ids.should eq [anchor.id]
        ids.should_not contain(descendant.id)
        ids.should_not contain(unrelated.id)
        zones.first["children_count"].as_i.should eq 1

        anchor.destroy
        descendant.destroy
        unrelated.destroy
      end

      it "rejects ?group_id= for non-support callers without Read on the group" do
        clear_group_tables
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        _, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority).save!

        params = HTTP::Params.encode({"group_id" => group.id.to_s})
        result = client.get("#{Zones.base_route}?#{params}", headers: headers)
        result.status_code.should eq 403
      end
      it "lists and searches only the user's signage group reach" do
        clear_group_tables
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        anchor = Model::Generator.zone.save!
        child = Model::Generator.zone
        child.name = "ReachSearchMatch"
        child.parent_id = anchor.id
        child.save!
        grandchild = Model::Generator.zone
        grandchild.parent_id = child.id
        grandchild.save!
        unrelated = Model::Generator.zone
        unrelated.name = "ReachSearchMatch Outside"
        unrelated.save!
        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: anchor, permissions: Model::Permissions::Read).save!

        params = HTTP::Params.encode({"limit" => "1000", "include_children_count" => "true"})
        result = client.get("#{Zones.base_route}?#{params}", headers: headers)
        result.status_code.should eq 200
        zones = Array(Hash(String, JSON::Any)).from_json(result.body)
        zones.map(&.["id"].as_s).sort!.should eq [anchor.id, child.id, grandchild.id].compact.sort!
        zones.find! { |z| z["id"].as_s == anchor.id }["children_count"].as_i.should eq 1

        params = HTTP::Params.encode({"q" => "ReachSearchMatch", "limit" => "1000"})
        result = client.get("#{Zones.base_route}?#{params}", headers: headers)
        result.status_code.should eq 200
        Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s).should eq [child.id]
      ensure
        grandchild.try(&.destroy)
        child.try(&.destroy)
        anchor.try(&.destroy)
        unrelated.try(&.destroy)
      end

      it "lists and searches only the user's support group reach" do
        clear_group_tables
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        anchor = Model::Generator.zone.save!
        child = Model::Generator.zone
        child.name = "ReachSearchMatch"
        child.parent_id = anchor.id
        child.save!
        grandchild = Model::Generator.zone
        grandchild.parent_id = child.id
        grandchild.save!
        unrelated = Model::Generator.zone
        unrelated.name = "ReachSearchMatch Outside"
        unrelated.save!
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: anchor, permissions: Model::Permissions::Read).save!

        params = HTTP::Params.encode({"limit" => "1000", "include_children_count" => "true"})
        result = client.get("#{Zones.base_route}?#{params}", headers: headers)
        result.status_code.should eq 200
        zones = Array(Hash(String, JSON::Any)).from_json(result.body)
        zones.map(&.["id"].as_s).sort!.should eq [anchor.id, child.id, grandchild.id].compact.sort!
        zones.find! { |z| z["id"].as_s == anchor.id }["children_count"].as_i.should eq 1

        params = HTTP::Params.encode({"q" => "ReachSearchMatch", "limit" => "1000"})
        result = client.get("#{Zones.base_route}?#{params}", headers: headers)
        result.status_code.should eq 200
        Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s).should eq [child.id]
      ensure
        grandchild.try(&.destroy)
        child.try(&.destroy)
        anchor.try(&.destroy)
        unrelated.try(&.destroy)
      end

      it "removes denied subtrees from unfiltered group reach" do
        clear_group_tables
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        anchor = Model::Generator.zone.save!
        denied = Model::Generator.zone
        denied.parent_id = anchor.id
        denied.save!
        descendant = Model::Generator.zone
        descendant.parent_id = denied.id
        descendant.save!
        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: anchor, permissions: Model::Permissions::Read).save!
        deny_row = Model::Generator.group_zone(group: group, zone: denied, permissions: Model::Permissions::Read)
        deny_row.deny = true
        deny_row.save!

        result = client.get(Zones.base_route, headers: headers)
        result.status_code.should eq 200
        Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s).should eq [anchor.id]
      ensure
        descendant.try(&.destroy)
        denied.try(&.destroy)
        anchor.try(&.destroy)
      end

      it "rejects unfiltered callers with no group reach, including unrelated subsystems" do
        clear_group_tables
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        client.get(Zones.base_route, headers: headers).status_code.should eq 403
        client.get("#{Zones.base_route}?descendants=true", headers: headers).status_code.should eq 403

        anchor = Model::Generator.zone.save!
        group = Model::Generator.group(authority: authority, subsystems: ["bookings"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: anchor, permissions: Model::Permissions::Read).save!
        client.get(Zones.base_route, headers: headers).status_code.should eq 403
      ensure
        anchor.try(&.destroy)
      end

      it "keeps support listings unscoped and ignores descendants without a group" do
        clear_group_tables
        first = Model::Generator.zone.save!
        unrelated = Model::Generator.zone.save!
        params = HTTP::Params.encode({"limit" => "1000", "descendants" => "true"})
        result = client.get("#{Zones.base_route}?#{params}", headers: Spec::Authentication.headers)
        result.status_code.should eq 200
        ids = Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s)
        ids.should contain(first.id)
        ids.should contain(unrelated.id)
      ensure
        first.try(&.destroy)
        unrelated.try(&.destroy)
      end

      it "expands group anchors in SQL and excludes denied subtrees" do
        clear_group_tables
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        anchor = Model::Generator.zone.save!
        child = Model::Generator.zone
        child.parent_id = anchor.id
        child.save!
        grandchild = Model::Generator.zone
        grandchild.parent_id = child.id
        grandchild.save!
        denied = Model::Generator.zone
        denied.parent_id = anchor.id
        denied.save!
        denied_child = Model::Generator.zone
        denied_child.parent_id = denied.id
        denied_child.save!
        unrelated = Model::Generator.zone.save!
        group = Model::Generator.group(authority: authority).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!
        Model::Generator.group_zone(group: group, zone: anchor, permissions: Model::Permissions::Read).save!
        deny_row = Model::Generator.group_zone(group: group, zone: denied, permissions: Model::Permissions::Read)
        deny_row.deny = true
        deny_row.save!

        params = HTTP::Params.encode({"group_id" => group.id.to_s, "descendants" => "true", "limit" => "1000"})
        result = client.get("#{Zones.base_route}?#{params}", headers: headers)
        result.status_code.should eq 200
        zones = Array(Hash(String, JSON::Any)).from_json(result.body)
        zones.map(&.["id"].as_s).sort!.should eq [anchor.id, child.id, grandchild.id].compact.sort!
        zones.all? { |z| z["children_count"]?.try(&.as_i?) }.should be_true

        params = HTTP::Params.encode({"group_id" => group.id.to_s})
        result = client.get("#{Zones.base_route}?#{params}", headers: headers)
        result.status_code.should eq 200
        Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s).sort!.should eq [anchor.id, denied.id].compact.sort!

        params = HTTP::Params.encode({"parent_id" => anchor.id.as(String), "descendants" => "true"})
        result = client.get("#{Zones.base_route}?#{params}", headers: headers)
        result.status_code.should eq 200
        Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s).sort!.should eq [child.id, denied.id].compact.sort!
      ensure
        grandchild.try(&.destroy)
        child.try(&.destroy)
        denied_child.try(&.destroy)
        denied.try(&.destroy)
        anchor.try(&.destroy)
        unrelated.try(&.destroy)
      end
    end

    describe "tags", tags: "search" do
      result = client.get(path: "#{Zones.base_route}tags", headers: Spec::Authentication.headers)
      result.success?.should be_true
      list = JSON.parse(result.body)
      list.as_a?.should_not be_nil
      list.as_a.size.should be > 0
    end

    describe "CRUD operations", tags: "crud" do
      Spec.test_crd(klass: Model::Zone, controller_klass: Zones)

      it "update" do
        zone = Model::Generator.zone.save!
        original_name = zone.name
        zone.name = random_name

        id = zone.id.as(String)
        path = File.join(Zones.base_route, id)
        result = client.patch(
          path: path,
          body: zone.to_json,
          headers: Spec::Authentication.headers,
        )

        result.success?.should be_true
        updated = Model::Zone.from_trusted_json(result.body)

        updated.id.should eq zone.id
        updated.name.should_not eq original_name
        updated.destroy
      end

      it "fails to create if a regular user" do
        org_zone_id = Spec::Authentication.org_zone.id.as(String)
        zone = PlaceOS::Model::Generator.zone
        zone.parent_id = org_zone_id
        result = client.post(
          Zones.base_route,
          body: zone.to_json,
          headers: Spec::Authentication.headers(sys_admin: false, support: false)
        )
        result.status_code.should eq 403
      end

      it "fails to delete if a concierge user" do
        org_zone_id = Spec::Authentication.org_zone.id.as(String)
        auth_headers = Spec::Authentication.headers(sys_admin: false, support: false, groups: ["concierge"])

        zone = PlaceOS::Model::Generator.zone
        zone.parent_id = org_zone_id
        result = client.post(
          Zones.base_route,
          body: zone.to_json,
          headers: auth_headers
        )
        result.success?.should be_true

        zone = Model::Zone.from_trusted_json result.body
        result = client.delete(
          path: "#{Zones.base_route}#{zone.id}",
          headers: auth_headers,
        )
        result.success?.should be_false
        result.status_code.should eq 403
      end

      it "management user can perform CRUD operations when in the org zone" do
        org_zone_id = Spec::Authentication.org_zone.id.as(String)
        auth_headers = Spec::Authentication.headers(sys_admin: false, support: false, groups: ["management"])

        zone = PlaceOS::Model::Generator.zone
        zone.parent_id = org_zone_id
        result = client.post(
          Zones.base_route,
          body: zone.to_json,
          headers: auth_headers
        )
        result.success?.should be_true

        zone = Model::Zone.from_trusted_json result.body
        result = client.delete(
          path: "#{Zones.base_route}#{zone.id}",
          headers: auth_headers,
        )
        result.success?.should be_true
      end

      it "patches playlists on an existing zone (sys_admin)" do
        zone = Model::Generator.zone.save!
        pl1 = Model::Generator.playlist.save!
        pl2 = Model::Generator.playlist.save!
        playlist_ids = [pl1.id.as(String), pl2.id.as(String)]

        result = client.patch(
          path: "#{Zones.base_route}#{zone.id}",
          body: {playlists: playlist_ids}.to_json,
          headers: Spec::Authentication.headers,
        )
        result.success?.should be_true

        zone.reload!
        zone.playlists.should eq playlist_ids

        zone.destroy
        pl1.destroy
        pl2.destroy
      end
    end

    describe "subsystem-based permissions" do
      it "allows update (PATCH playlists) for a user with Update in a 'signage' group" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!

        zone = Model::Generator.zone.save!
        pl = Model::Generator.playlist.save!
        playlist_ids = [pl.id.as(String)]

        result = client.patch(
          path: "#{Zones.base_route}#{zone.id}",
          body: {playlists: playlist_ids}.to_json,
          headers: headers,
        )
        result.success?.should be_true

        zone.reload!
        zone.playlists.should eq playlist_ids

        zone.destroy
        pl.destroy
      end

      it "rejects update for a user with only Read in a 'signage' group" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Read).save!

        zone = Model::Generator.zone.save!

        result = client.patch(
          path: "#{Zones.base_route}#{zone.id}",
          body: {playlists: ["x"]}.to_json,
          headers: headers,
        )
        result.status_code.should eq 403
        zone.destroy
      end

      it "allows 'support' subsystem to destroy a zone whose parent it can manage" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Manage).save!

        child = Model::Generator.zone
        child.parent_id = parent.id
        child.save!

        result = client.delete(path: "#{Zones.base_route}#{child.id}", headers: headers)
        result.success?.should be_true
        Model::Zone.find?(child.id.as(String)).should be_nil

        parent.destroy
      end

      it "rejects 'signage' subsystem from destroying a zone without the signage tag" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Manage).save!

        child = Model::Generator.zone
        child.parent_id = parent.id
        child.save!

        result = client.delete(path: "#{Zones.base_route}#{child.id}", headers: headers)
        result.status_code.should eq 403

        child.destroy
        parent.destroy
      end

      it "allows 'support' subsystem to create a zone under a parent it can manage" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Manage).save!

        new_zone = Model::Generator.zone
        new_zone.parent_id = parent.id

        result = client.post(Zones.base_route, body: new_zone.to_json, headers: headers)
        result.status_code.should eq 201

        created = Model::Zone.from_trusted_json(result.body)
        created.parent_id.should eq parent.id
        created.destroy
        parent.destroy
      end

      it "rejects 'support' subsystem create when user has no GroupZone reach to the parent" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!
        # Note: NO GroupZone — group has the right perm but zero zone reach.

        parent = Model::Generator.zone.save!
        new_zone = Model::Generator.zone
        new_zone.parent_id = parent.id

        result = client.post(Zones.base_route, body: new_zone.to_json, headers: headers)
        result.status_code.should eq 403

        parent.destroy
      end

      it "'support' Create perm on the parent permits POST but not DELETE" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        # Both bits must agree (user-side AND GroupZone-side) under the
        # resolver's AND semantics — so the user gets Create on both
        # sides.
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Create).save!

        # POST under the parent — allowed (Create matches verb).
        new_zone = Model::Generator.zone
        new_zone.parent_id = parent.id
        result = client.post(Zones.base_route, body: new_zone.to_json, headers: headers)
        result.status_code.should eq 201
        created = Model::Zone.from_trusted_json(result.body)

        # DELETE the same child — rejected (Create ≠ Delete, no Manage).
        result = client.delete(path: "#{Zones.base_route}#{created.id}", headers: headers)
        result.status_code.should eq 403

        created.destroy
        parent.destroy
      end

      it "'support' Delete perm on the parent permits DELETE of a child" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Delete).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Delete).save!

        child = Model::Generator.zone
        child.parent_id = parent.id
        child.save!

        result = client.delete(path: "#{Zones.base_route}#{child.id}", headers: headers)
        result.success?.should be_true
        Model::Zone.find?(child.id.as(String)).should be_nil

        parent.destroy
      end

      it "'support' Update perm on the zone permits PATCH" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!

        zone = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Update).save!

        result = client.patch(
          path: "#{Zones.base_route}#{zone.id}",
          body: {description: "updated via support"}.to_json,
          headers: headers,
        )
        result.success?.should be_true

        zone.reload!
        zone.description.should eq "updated via support"
        zone.destroy
      end

      it "'support' subsystem users may edit tags" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!

        zone = Model::Generator.zone
        zone.tags = Set{"signage"}
        zone.save!
        Model::Generator.group_zone(group: group, zone: zone, permissions: Model::Permissions::Update).save!

        result = client.patch(
          path: "#{Zones.base_route}#{zone.id}",
          body: {tags: ["display-group"]}.to_json,
          headers: headers,
        )
        result.success?.should be_true

        zone.reload!
        zone.tags.should eq Set{"display-group"}
        zone.destroy
      end

      it "silently reverts tag changes for a 'signage' subsystem update" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!

        zone = Model::Generator.zone
        zone.tags = Set{"signage", "existing"}
        zone.save!

        result = client.patch(
          path: "#{Zones.base_route}#{zone.id}",
          body: {description: "signage update", tags: ["hacked"]}.to_json,
          headers: headers,
        )
        result.success?.should be_true

        zone.reload!
        zone.description.should eq "signage update"
        zone.tags.should eq Set{"signage", "existing"}
        zone.destroy
      end

      it "allows 'signage' subsystem to create a zone under a parent it can manage" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Manage).save!

        new_zone = Model::Generator.zone
        new_zone.parent_id = parent.id
        new_zone.tags = Set{"signage"}

        result = client.post(Zones.base_route, body: new_zone.to_json, headers: headers)
        result.status_code.should eq 201

        created = Model::Zone.from_trusted_json(result.body)
        created.parent_id.should eq parent.id
        created.tags.should contain "signage"
        created.destroy
        parent.destroy
      end

      it "adds the signage tag when a 'signage' subsystem create omits it" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Manage).save!

        result = client.post(
          Zones.base_route,
          body: {name: "signage created #{UUID.random}", parent_id: parent.id}.to_json,
          headers: headers,
        )
        result.status_code.should eq 201

        created = Model::Zone.from_trusted_json(result.body)
        created.tags.should contain "signage"
        Model::Zone.find!(created.id.as(String)).tags.should contain "signage"
        created.destroy
        parent.destroy
      end

      it "rejects 'signage' subsystem create without Manage on the parent" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Update).save!

        new_zone = Model::Generator.zone
        new_zone.parent_id = parent.id
        new_zone.tags = Set{"signage"}

        result = client.post(Zones.base_route, body: new_zone.to_json, headers: headers)
        result.status_code.should eq 403

        parent.destroy
      end

      it "rejects 'signage' subsystem create when user has no GroupZone reach to the parent" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!
        # Note: NO GroupZone — group has the right perm but zero zone reach.

        parent = Model::Generator.zone.save!
        new_zone = Model::Generator.zone
        new_zone.parent_id = parent.id
        new_zone.tags = Set{"signage"}

        result = client.post(Zones.base_route, body: new_zone.to_json, headers: headers)
        result.status_code.should eq 403

        parent.destroy
      end

      it "rejects 'signage' subsystem creation of root zones" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!

        anchor = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: anchor, permissions: Model::Permissions::Manage).save!

        new_zone = Model::Generator.zone
        new_zone.tags = Set{"signage"}

        result = client.post(Zones.base_route, body: new_zone.to_json, headers: headers)
        result.status_code.should eq 403

        anchor.destroy
      end

      it "allows 'signage' subsystem to destroy a signage-tagged zone whose parent it can manage" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Manage).save!

        child = Model::Generator.zone
        child.parent_id = parent.id
        child.tags = Set{"signage"}
        child.save!

        result = client.delete(path: "#{Zones.base_route}#{child.id}", headers: headers)
        result.success?.should be_true
        Model::Zone.find?(child.id.as(String)).should be_nil

        parent.destroy
      end

      it "rejects 'signage' subsystem destroy without Manage on the parent" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["signage"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!

        parent = Model::Generator.zone.save!
        Model::Generator.group_zone(group: group, zone: parent, permissions: Model::Permissions::Update).save!

        child = Model::Generator.zone
        child.parent_id = parent.id
        child.tags = Set{"signage"}
        child.save!

        result = client.delete(path: "#{Zones.base_route}#{child.id}", headers: headers)
        result.status_code.should eq 403

        child.destroy
        parent.destroy
      end
    end

    describe "GET /zones/:id/metadata" do
      it "shows zone metadata" do
        zone = Model::Generator.zone.save!
        zone_id = zone.id.as(String)
        meta = Model::Generator.metadata(name: "special", parent: zone_id).save!

        result = client.get(
          path: Zones.base_route + "#{zone_id}/metadata",
          headers: Spec::Authentication.headers,
        )

        metadata = Hash(String, Model::Metadata::Interface).from_json(result.body)
        metadata.size.should eq 1
        metadata.first[1].parent_id.should eq zone_id
        metadata.first[1].name.should eq meta.name

        zone.destroy
        meta.destroy
      end
    end

    describe "GET /zones/:id/triggers access control" do
      it "returns 403 for non-admin / non-support callers" do
        zone = Model::Generator.zone.save!
        _, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        result = client.get(
          path: "#{Zones.base_route}#{zone.id}/triggers",
          headers: headers,
        )
        result.status_code.should eq 403

        zone.destroy
      end

      it "is allowed for support-only callers" do
        zone = Model::Generator.zone.save!
        _, headers = Spec::Authentication.authentication(sys_admin: false, support: true)

        result = client.get(
          path: "#{Zones.base_route}#{zone.id}/triggers",
          headers: headers,
        )
        result.success?.should be_true

        zone.destroy
      end
    end

    describe "scopes" do
      Spec.test_controller_scope(Zones)
      Spec.test_update_write_scope(Zones)
    end
  end
end
