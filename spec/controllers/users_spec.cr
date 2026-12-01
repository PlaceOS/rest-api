require "../helper"

module PlaceOS::Api
  describe Users do
    Spec.test_404(Users.base_route, model_name: Model::User.table_name)

    describe "index", tags: "search" do
      Spec.test_base_index(klass: Model::User, controller_klass: Users)

      it "query via email" do
        model = Model::Generator.user.save!
        model.persisted?.should be_true
        id = model.id.as(String)

        # NOTE: previously sent `fields=email,` for a field-scoped
        # Elasticsearch phrase match — under PG full-text search the email
        # is tokenized into the user's search_vector so a plain `q` works
        params = HTTP::Params.encode({"q" => model.email.to_s})
        path = "#{Users.base_route}?#{params}"

        result = client.get(
          path: path,
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        response = Array(Model::User).from_json(result.body)
        response.size.should eq 1
        response.first.id.should eq id
      end

      it "excludes soft-deleted users unless include_deleted is passed" do
        model = Model::Generator.user
        name = random_name
        model.name = name
        model.save!
        model.deleted = true
        model.save!

        params = HTTP::Params.encode({"q" => name})
        result = client.get(
          path: "#{Users.base_route}?#{params}",
          headers: Spec::Authentication.headers,
        )
        result.status_code.should eq 200
        result.headers["X-Total-Count"].should eq "0"
        Array(JSON::Any).from_json(result.body).should be_empty

        params = HTTP::Params.encode({"q" => name, "include_deleted" => "true"})
        result = client.get(
          path: "#{Users.base_route}?#{params}",
          headers: Spec::Authentication.headers,
        )
        result.status_code.should eq 200
        ids = Array(Hash(String, JSON::Any)).from_json(result.body).map(&.["id"].as_s)
        ids.should contain(model.id)
      end

      it "filters by authority_id for admins" do
        other_authority = Model::Generator.authority("other-#{random_name}.example.com").save!

        name = random_name
        local_user = Model::Generator.user
        local_user.name = name
        local_user.save!
        other_user = Model::Generator.user(other_authority)
        other_user.name = name
        other_user.save!

        params = HTTP::Params.encode({"q" => name, "authority_id" => other_authority.id.as(String)})
        result = client.get(
          path: "#{Users.base_route}?#{params}",
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        users = Array(Hash(String, JSON::Any)).from_json(result.body)
        users.size.should eq 1
        users.first["id"].as_s.should eq other_user.id
        users.first["authority_id"].as_s.should eq other_authority.id
      end

      it "forces non-admin callers to their own authority (authority_id param ignored)" do
        non_admin, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        other_authority = Model::Generator.authority("other-#{random_name}.example.com").save!

        name = random_name
        own_domain_user = Model::Generator.user
        own_domain_user.name = name
        own_domain_user.save!
        foreign_user = Model::Generator.user(other_authority)
        foreign_user.name = name
        foreign_user.save!

        params = HTTP::Params.encode({"q" => name, "authority_id" => other_authority.id.as(String)})
        result = client.get(
          path: "#{Users.base_route}?#{params}",
          headers: headers,
        )

        result.status_code.should eq 200
        users = Array(Hash(String, JSON::Any)).from_json(result.body)
        users.size.should eq 1
        users.first["id"].as_s.should eq own_domain_user.id
        users.first["authority_id"].as_s.should eq non_admin.authority_id
      end
    end

    describe "GET /users/metadata/search" do
      it "links to the next page with the metadata filter and page size" do
        headers = Spec::Authentication.headers
        marker = random_name
        2.times do
          user = Model::Generator.user.save!
          metadata = Model::Generator.metadata(parent: user)
          metadata.details = JSON.parse({marker: marker}.to_json)
          metadata.save!
        end

        filter = %($.marker ? (@ == "#{marker}"))
        path = File.join(Users.base_route, "metadata/search")
        query = URI::Params{"filter" => filter, "limit" => "1"}
        first_page = client.get(path: "#{path}?#{query}", headers: headers)
        first_page.status_code.should eq 200
        first_page.headers["X-Total-Count"].should eq "2"
        Array(JSON::Any).from_json(first_page.body).size.should eq 1

        next_url = first_page.headers["Link"][/<([^>]+)>; rel="next"/, 1]
        target = URI.parse(next_url)
        target.path.should eq path
        target.query_params["filter"].should eq filter
        target.query_params["limit"].should eq "1"
        target.query_params["offset"].should eq "2"

        next_page = client.get(path: next_url, headers: headers)
        next_page.status_code.should eq 200
        next_page.headers["Link"]?.should be_nil
        Array(JSON::Any).from_json(next_page.body).size.should eq 1
      end
    end

    describe "CRUD operations", tags: "crud" do
      it "show" do
        model = Model::Generator.user.save!
        model.persisted?.should be_true
        id = model.id.as(String)
        result = client.get(
          path: File.join(Users.base_route, id),
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        response_model = Model::User.from_trusted_json(result.body)
        response_model.id.should eq id

        model.destroy
      end

      it "show via email" do
        model = Model::Generator.user.save!
        model.persisted?.should be_true
        id = model.id.as(String)
        result = client.get(
          path: Users.base_route + model.email.to_s,
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        response_model = Model::User.from_trusted_json(result.body)
        response_model.id.should eq id
        response_model.email.should eq model.email

        model.destroy
      end

      it "show via login_name" do
        login = random_name
        model = Model::Generator.user
        model.login_name = login
        model.save!
        model.persisted?.should be_true
        id = model.id.as(String)
        result = client.get(
          path: Users.base_route + login,
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        response_model = Model::User.from_trusted_json(result.body)
        response_model.id.should eq id

        model.destroy
      end

      it "show via staff_id" do
        staff_id = "12345678"
        model = Model::Generator.user
        model.staff_id = staff_id
        model.save!
        model.persisted?.should be_true
        id = model.id.as(String)
        result = client.get(
          path: Users.base_route + staff_id,
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        response_model = Model::User.from_trusted_json(result.body)
        response_model.id.should eq id

        model.destroy
      end

      describe "update" do
        it "updates groups" do
          initial_groups = ["public"]

          model = Model::Generator.user
          model.groups = initial_groups
          model.save!
          model.persisted?.should be_true

          updated_groups = ["admin", "public", "calendar"]

          id = model.id.as(String)
          result = client.patch(
            path: File.join(Users.base_route, id),
            body: {groups: updated_groups}.to_json,
            headers: Spec::Authentication.headers
          )

          result.status_code.should eq 200
          response_model = Model::User.from_trusted_json(result.body)
          response_model.id.should eq id
          response_model.groups.should eq updated_groups

          model.destroy
        end

        it "does not allow email to be updated" do
          model = Model::Generator.user.save!
          model.persisted?.should be_true
          original_email = model.email.to_s

          id = model.id.as(String)
          result = client.patch(
            path: File.join(Users.base_route, id),
            body: {email: "changed@example.com", name: "Updated Name"}.to_json,
            headers: Spec::Authentication.headers
          )

          result.status_code.should eq 200
          response_model = Model::User.from_trusted_json(result.body)
          response_model.id.should eq id
          response_model.email.to_s.should eq original_email
          response_model.name.should eq "Updated Name"

          model.destroy
        end

        it "does not allow last_login, login_count, or logged_out_at to be updated" do
          model = Model::Generator.user.save!
          model.persisted?.should be_true

          original_login_count = model.login_count
          original_last_login = model.last_login
          original_logged_out_at = model.logged_out_at

          id = model.id.as(String)
          result = client.patch(
            path: File.join(Users.base_route, id),
            body: {
              login_count:   999,
              last_login:    Time.utc.to_unix,
              logged_out_at: Time.utc.to_rfc3339,
              name:          "Still Updated",
            }.to_json,
            headers: Spec::Authentication.headers
          )

          result.status_code.should eq 200
          response_model = Model::User.from_trusted_json(result.body)
          response_model.id.should eq id
          response_model.login_count.should eq original_login_count
          response_model.last_login.should eq original_last_login
          response_model.logged_out_at.should eq original_logged_out_at
          response_model.name.should eq "Still Updated"

          model.destroy
        end
      end
    end

    describe "GET /users/current" do
      it "renders the current user" do
        result = client.get(
          path: File.join(Users.base_route, "/current"),
          headers: Spec::Authentication.headers,
        )

        result.status_code.should eq 200
        response_user = Model::User.from_trusted_json(result.body)
        response_user.id.should eq Spec::Authentication.user.id
      end
    end

    describe "POST /users/resource_token" do
      it "returns the current user's SSO resource token" do
        user = Model::User.find!(Spec::Authentication.user.id.as(String))
        user.access_token = "stored-access"
        user.expires = false
        user.save!

        begin
          result = client.post(
            path: File.join(Users.base_route, "/resource_token"),
            headers: Spec::Authentication.headers,
          )

          result.status_code.should eq 200
          token = Users::AccessToken.from_json(result.body)
          token.token.should eq "stored-access"
          token.expires.should be_nil
        ensure
          user.access_token = nil
          user.save!
        end
      end

      it "returns 404 when no resource token is available" do
        user = Model::User.find!(Spec::Authentication.user.id.as(String))
        user.access_token = nil
        user.refresh_token = nil
        user.save!

        result = client.post(
          path: File.join(Users.base_route, "/resource_token"),
          headers: Spec::Authentication.headers,
        )
        result.status_code.should eq 404
      end
    end

    describe "GET /users/:id/metadata" do
      it "shows user metadata" do
        user = Model::Generator.user.save!
        user_id = user.id.as(String)
        meta = Model::Generator.metadata(name: "special", parent: user_id).save!

        result = client.get(
          path: Users.base_route + "#{user_id}/metadata",
          headers: Spec::Authentication.headers,
        )

        metadata = Hash(String, Model::Metadata::Interface).from_json(result.body)
        metadata.size.should eq 1
        metadata.first[1].parent_id.should eq user_id
        metadata.first[1].name.should eq meta.name

        user.destroy
        meta.destroy
      end
    end

    describe "scopes" do
      Spec.test_controller_scope(Users)
    end

    describe "support subsystem permissions" do
      it "allows a support-subsystem user with Create grant to POST /users" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        org_zone = Spec::Authentication.org_zone

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!
        Model::Generator.group_zone(group: group, zone: org_zone, permissions: Model::Permissions::Create).save!

        new_user = Model::Generator.user(authority)
        result = client.post(
          path: Users.base_route,
          body: new_user.to_json,
          headers: headers,
        )
        result.status_code.should eq 201

        created = Model::User.from_trusted_json(result.body)
        created.authority_id.should eq authority.id
        Model::User.find?(created.id.as(String)).should_not be_nil
        created.destroy
      end

      it "rejects POST /users for a regular user without a support grant" do
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        authority = Model::Authority.find_by_domain("localhost").not_nil!

        new_user = Model::Generator.user(authority)
        result = client.post(
          path: Users.base_route,
          body: new_user.to_json,
          headers: headers,
        )
        result.status_code.should eq 403
      end

      it "rejects POST /users when the user-side has the bit but no GroupZone reach" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!
        # No GroupZone on the org zone — AND semantics deny.

        new_user = Model::Generator.user(authority)
        result = client.post(
          path: Users.base_route,
          body: new_user.to_json,
          headers: headers,
        )
        result.status_code.should eq 403
      end

      it "allows a support-subsystem user with Delete grant to DELETE a user" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        org_zone = Spec::Authentication.org_zone

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Delete).save!
        Model::Generator.group_zone(group: group, zone: org_zone, permissions: Model::Permissions::Delete).save!

        target = Model::Generator.user(authority).save!
        target_id = target.id.as(String)

        result = client.delete(
          path: File.join(Users.base_route, target_id),
          headers: headers,
        )
        result.success?.should be_true
        Model::User.find?(target_id).should be_nil
      end

      it "rejects DELETE for a support-subsystem user holding only Create (not Delete)" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        org_zone = Spec::Authentication.org_zone

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!
        Model::Generator.group_zone(group: group, zone: org_zone, permissions: Model::Permissions::Create).save!

        target = Model::Generator.user(authority).save!
        target_id = target.id.as(String)

        result = client.delete(
          path: File.join(Users.base_route, target_id),
          headers: headers,
        )
        result.status_code.should eq 403

        target.destroy
      end

      it "allows a support-subsystem user with Update grant to update another user" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        org_zone = Spec::Authentication.org_zone

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Update).save!
        Model::Generator.group_zone(group: group, zone: org_zone, permissions: Model::Permissions::Update).save!

        target = Model::Generator.user(authority).save!
        target_id = target.id.as(String)

        result = client.patch(
          path: File.join(Users.base_route, target_id),
          body: {name: "Support Updated"}.to_json,
          headers: headers,
        )
        result.status_code.should eq 200
        Model::User.from_trusted_json(result.body).name.should eq "Support Updated"

        target.destroy
      end

      it "allows the self-update path without any support grant" do
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        user_id = user.id.as(String)

        result = client.patch(
          path: File.join(Users.base_route, user_id),
          body: {name: "Self Updated"}.to_json,
          headers: headers,
        )
        result.status_code.should eq 200
        Model::User.from_trusted_json(result.body).name.should eq "Self Updated"
      end

      it "rejects updating another user with neither self, admin, nor a support grant" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)

        target = Model::Generator.user(authority).save!
        target_id = target.id.as(String)

        result = client.patch(
          path: File.join(Users.base_route, target_id),
          body: {name: "Should Fail"}.to_json,
          headers: headers,
        )
        result.status_code.should eq 403

        target.destroy
      end

      it "keeps resource-token routes admin-only (support subsystem denied)" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        org_zone = Spec::Authentication.org_zone

        # Full Manage support grant — still must not reach resource-token routes.
        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!
        Model::Generator.group_zone(group: group, zone: org_zone, permissions: Model::Permissions::Manage).save!

        target = Model::Generator.user(authority).save!
        target_id = target.id.as(String)

        result = client.delete(
          path: File.join(Users.base_route, target_id, "resource_token"),
          headers: headers,
        )
        result.status_code.should eq 403

        target.destroy
      end

      it "keeps resource-token routes admin-only (support JWT denied)" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        target = Model::Generator.user(authority).save!
        target_id = target.id.as(String)

        result = client.delete(
          path: File.join(Users.base_route, target_id, "resource_token"),
          headers: Spec::Authentication.headers(sys_admin: false, support: true),
        )
        result.status_code.should eq 403

        target.destroy
      end

      it "allows admins to use the delete resource-token route" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        target = Model::Generator.user(authority).save!
        target_id = target.id.as(String)

        result = client.delete(
          path: File.join(Users.base_route, target_id, "resource_token"),
          headers: Spec::Authentication.headers(sys_admin: true),
        )
        result.status_code.should eq 202

        target.destroy
      end

      it "allows a support JWT to create and destroy users (role bypass)" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        support_headers = Spec::Authentication.headers(sys_admin: false, support: true)

        new_user = Model::Generator.user(authority)
        result = client.post(
          path: Users.base_route,
          body: new_user.to_json,
          headers: support_headers,
        )
        result.status_code.should eq 201
        created = Model::User.from_trusted_json(result.body)
        created_id = created.id.as(String)

        result = client.delete(
          path: File.join(Users.base_route, created_id),
          headers: support_headers,
        )
        result.success?.should be_true
        Model::User.find?(created_id).should be_nil
      end

      it "allows an admin JWT to create and destroy users (role bypass)" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        admin_headers = Spec::Authentication.headers(sys_admin: true)

        new_user = Model::Generator.user(authority)
        result = client.post(
          path: Users.base_route,
          body: new_user.to_json,
          headers: admin_headers,
        )
        result.status_code.should eq 201
        created = Model::User.from_trusted_json(result.body)
        created_id = created.id.as(String)

        result = client.delete(
          path: File.join(Users.base_route, created_id),
          headers: admin_headers,
        )
        result.success?.should be_true
        Model::User.find?(created_id).should be_nil
      end

      it "ignores admin attributes in the body for a support-subsystem creator" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        org_zone = Spec::Authentication.org_zone

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!
        Model::Generator.group_zone(group: group, zone: org_zone, permissions: Model::Permissions::Create).save!

        body = JSON.parse(Model::Generator.user(authority).to_json).as_h
        body["sys_admin"] = JSON::Any.new(true)
        body["support"] = JSON::Any.new(true)

        result = client.post(
          path: Users.base_route,
          body: body.to_json,
          headers: headers,
        )
        result.status_code.should eq 201

        created = Model::User.from_trusted_json(result.body)
        persisted = Model::User.find?(created.id.as(String)).not_nil!
        persisted.sys_admin.should be_false
        persisted.support.should be_false
        persisted.destroy
      end

      it "forces a support-subsystem creator's users into their own authority" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        org_zone = Spec::Authentication.org_zone

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Create).save!
        Model::Generator.group_zone(group: group, zone: org_zone, permissions: Model::Permissions::Create).save!

        other_authority = Model::Generator.authority("other-#{random_name}.example.com").save!

        body = JSON.parse(Model::Generator.user(authority).to_json).as_h
        body["authority_id"] = JSON::Any.new(other_authority.id.as(String))

        result = client.post(
          path: Users.base_route,
          body: body.to_json,
          headers: headers,
        )
        result.status_code.should eq 201

        created = Model::User.from_trusted_json(result.body)
        persisted = Model::User.find?(created.id.as(String)).not_nil!
        persisted.authority_id.should eq authority.id
        persisted.authority_id.should_not eq other_authority.id
        persisted.destroy
      end

      it "still allows an admin JWT to set admin attributes on create" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        admin_headers = Spec::Authentication.headers(sys_admin: true)

        body = JSON.parse(Model::Generator.user(authority).to_json).as_h
        body["sys_admin"] = JSON::Any.new(true)
        body["support"] = JSON::Any.new(true)

        result = client.post(
          path: Users.base_route,
          body: body.to_json,
          headers: admin_headers,
        )
        result.status_code.should eq 201

        created = Model::User.from_trusted_json(result.body)
        persisted = Model::User.find?(created.id.as(String)).not_nil!
        persisted.sys_admin.should be_true
        persisted.support.should be_true
        persisted.destroy
      end

      it "returns 404 for another authority's user id even with full support grants" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        org_zone = Spec::Authentication.org_zone

        group = Model::Generator.group(authority: authority, subsystems: ["support"]).save!
        Model::Generator.group_user(user: user, group: group, permissions: Model::Permissions::Manage).save!
        Model::Generator.group_zone(group: group, zone: org_zone, permissions: Model::Permissions::Manage).save!

        other_authority = Model::Generator.authority("other-#{random_name}.example.com").save!
        foreign = Model::Generator.user(other_authority).save!
        foreign_id = foreign.id.as(String)

        result = client.get(
          path: File.join(Users.base_route, foreign_id),
          headers: headers,
        )
        result.status_code.should eq 404

        result = client.post(
          path: File.join(Users.base_route, foreign_id, "revive"),
          headers: headers,
        )
        result.status_code.should eq 404

        result = client.delete(
          path: File.join(Users.base_route, foreign_id),
          headers: headers,
        )
        result.status_code.should eq 404

        result = client.get(
          path: File.join(Users.base_route, foreign_id, "metadata"),
          headers: headers,
        )
        result.status_code.should eq 404

        # The foreign user must be untouched.
        Model::User.find?(foreign_id).should_not be_nil

        foreign.destroy
      end

      it "returns 404 for another authority's user id with a support JWT" do
        other_authority = Model::Generator.authority("other-#{random_name}.example.com").save!
        foreign = Model::Generator.user(other_authority).save!
        foreign_id = foreign.id.as(String)

        result = client.get(
          path: File.join(Users.base_route, foreign_id),
          headers: Spec::Authentication.headers(sys_admin: false, support: true),
        )
        result.status_code.should eq 404

        foreign.destroy
      end

      it "allows an admin JWT to resolve another authority's user id" do
        other_authority = Model::Generator.authority("other-#{random_name}.example.com").save!
        foreign = Model::Generator.user(other_authority).save!
        foreign_id = foreign.id.as(String)

        result = client.get(
          path: File.join(Users.base_route, foreign_id),
          headers: Spec::Authentication.headers(sys_admin: true),
        )
        result.status_code.should eq 200
        Model::User.from_trusted_json(result.body).id.should eq foreign_id

        foreign.destroy
      end
    end

    describe "GET /metadata/search" do
      it "renders the JSON path search results" do
        schema = <<-J
        { "address": {
            "city":"Sydney",
            "street": "Some street, 7A"
        },
        "lift": false,
        "floor": [
          {
            "level": 1,
            "apt": [
                        {"no": 1, "area": 40, "rooms": 1},
                        {"no": 2, "area": 80, "rooms": 3},
                        {"no": 3, "area": 50, "rooms": 2}
            ]
          },
          {
            "level": 2,
            "apt": [
                        {"no": 4, "area": 100, "rooms": 3},
                        {"no": 5, "area": 60, "rooms": 2}
            ]
          }
        ]
      }
      J
        user = Model::Generator.user.save!
        user_id = user.id
        name = random_name
        metadata = Model::Generator.metadata(name: name, parent: user_id)
        metadata.details = JSON.parse(schema)
        metadata.save!

        filters = [
          # Search for any string that contains the value of "Sydney"
          %($.** ? (@ == "Sydney")),
          # Search for any apartment on any floor with the area from 40 to 90
          %($.floor[*].apt[*] ? (@.area > 40 && @.area < 90)),
          # Search for apartments with the number greater than 3
          %($.floor.apt.no ? (@>3)),
        ]

        filters.each do |filter|
          resp = client.get(
            path: "#{Users.base_route}metadata/search?filter=#{URI.encode_path_segment(filter)}",
            headers: Spec::Authentication.headers,
          )

          resp.status_code.should eq 200
          users = Array(Model::User).from_json(resp.body)
          users.size.should eq(1)
          users.first.id.should eq(user_id)

          resp.headers["X-Total-Count"].should eq("1")
          resp.headers["Link"]?.should be_nil
        end
      end

      describe "sensitive fields" do
        secret_fields = %w(password password_digest access_token refresh_token expires_at expires)
        admin_only_fields = %w(sys_admin support misc login_name card_number ui_theme)

        # A user with a local password and Microsoft SSO tokens, tagged with
        # unique metadata so the search only returns this user
        searchable_secret_user = -> do
          tag = "leak-#{Random::Secure.hex(6)}"
          user = Model::Generator.user
          user.password = "s3cr3t-p@ssw0rd"
          user.access_token = "ms-access-token-#{tag}"
          user.refresh_token = "ms-refresh-token-#{tag}"
          user.expires_at = 1.hour.from_now.to_unix
          user.expires = true
          user.misc = "admin notes"
          user.login_name = "login-#{Random::Secure.hex(6)}"
          user.card_number = "card-#{Random::Secure.hex(6)}"
          user.save!
          user.password_digest.should_not be_nil

          metadata = Model::Generator.metadata(name: random_name, parent: user.id)
          metadata.details = JSON.parse({tag: tag}.to_json)
          metadata.save!

          {user, tag}
        end

        search = ->(tag : String, headers : HTTP::Headers) do
          filter = %($.tag ? (@ == "#{tag}"))
          resp = client.get(
            path: "#{Users.base_route}metadata/search?filter=#{URI.encode_path_segment(filter)}",
            headers: headers,
          )
          resp.status_code.should eq 200
          resp.body
        end

        assert_no_secrets = ->(body : String, user : Model::User) do
          results = JSON.parse(body).as_a
          results.size.should eq 1
          (results.first.as_h.keys & secret_fields).should be_empty
          body.should_not contain(user.password_digest.as(String))
          body.should_not contain(user.access_token.as(String))
          body.should_not contain(user.refresh_token.as(String))
          results.first.as_h
        end

        {
          {"non-admin", false, false},
          {"support", false, true},
          {"admin", true, false},
        }.each do |(role, sys_admin, support)|
          it "never returns password digests or SSO tokens to #{role} users" do
            user, tag = searchable_secret_user.call
            body = search.call(tag, Spec::Authentication.headers(sys_admin: sys_admin, support: support))
            assert_no_secrets.call(body, user)
            user.destroy
          end
        end

        it "hides admin only fields from non-admin users" do
          user, tag = searchable_secret_user.call
          body = search.call(tag, Spec::Authentication.headers(sys_admin: false, support: false))
          result = assert_no_secrets.call(body, user)
          (result.keys & admin_only_fields).should be_empty
          result["id"].should eq user.id
          user.destroy
        end

        {
          {"support", false, true},
          {"admin", true, false},
        }.each do |(role, sys_admin, support)|
          it "returns admin only fields to #{role} users" do
            user, tag = searchable_secret_user.call
            body = search.call(tag, Spec::Authentication.headers(sys_admin: sys_admin, support: support))
            result = assert_no_secrets.call(body, user)
            admin_only_fields.each { |field| result.has_key?(field).should be_true }
            result["misc"].should eq "admin notes"
            user.destroy
          end
        end
      end
    end

    describe "index / show views" do
      secret_fields = %w(password password_digest access_token refresh_token expires_at expires)
      admin_only_fields = %w(sys_admin support misc login_name card_number ui_theme)

      secret_user = -> do
        user = Model::Generator.user
        user.password = "s3cr3t-p@ssw0rd"
        user.access_token = "ms-access-token-#{Random::Secure.hex(6)}"
        user.refresh_token = "ms-refresh-token-#{Random::Secure.hex(6)}"
        user.misc = "admin notes"
        user.login_name = "login-#{Random::Secure.hex(6)}"
        user.card_number = "card-#{Random::Secure.hex(6)}"
        user.save!
        user
      end

      check_view = ->(result : JSON::Any, user : Model::User, admin_view : Bool) do
        keys = result.as_h.keys
        (keys & secret_fields).should be_empty
        result.to_json.should_not contain(user.access_token.as(String))
        result.to_json.should_not contain(user.refresh_token.as(String))
        result.to_json.should_not contain(user.password_digest.as(String))
        if admin_view
          admin_only_fields.each { |field| keys.includes?(field).should be_true }
        else
          (keys & admin_only_fields).should be_empty
        end
      end

      {
        {"non-admin", false, false, false},
        {"support", false, true, true},
        {"admin", true, false, true},
      }.each do |(role, sys_admin, support, admin_view)|
        it "renders the #{admin_view ? "admin" : "public"} view to #{role} users via show" do
          user = secret_user.call
          headers = Spec::Authentication.headers(sys_admin: sys_admin, support: support)

          {false, true}.each do |include_metadata|
            resp = client.get(
              path: "#{File.join(Users.base_route, user.id.as(String))}?include_metadata=#{include_metadata}",
              headers: headers,
            )
            resp.status_code.should eq 200
            check_view.call(JSON.parse(resp.body), user, admin_view)
          end

          user.destroy
        end

        it "renders the #{admin_view ? "admin" : "public"} view to #{role} users via index" do
          user = secret_user.call
          headers = Spec::Authentication.headers(sys_admin: sys_admin, support: support)

          {false, true}.each do |include_metadata|
            params = HTTP::Params.encode({"q" => user.email.to_s, "include_metadata" => include_metadata.to_s})
            resp = client.get(path: "#{Users.base_route}?#{params}", headers: headers)
            resp.status_code.should eq 200
            found = JSON.parse(resp.body).as_a.find { |entry| entry["id"] == user.id }
            found.should_not be_nil
            check_view.call(found.not_nil!, user, admin_view)
          end

          user.destroy
        end
      end
    end

    describe "create / update responses" do
      secret_fields = %w(password password_digest access_token refresh_token expires_at expires)

      it "does not return the password digest when creating a user" do
        authority = Model::Authority.find_by_domain("localhost").not_nil!
        body = JSON.parse(Model::Generator.user(authority).to_json).as_h
        body["password"] = JSON::Any.new("s3cr3t-p@ssw0rd")

        result = client.post(
          path: Users.base_route,
          body: body.to_json,
          headers: Spec::Authentication.headers,
        )
        result.status_code.should eq 201
        created = JSON.parse(result.body).as_h
        (created.keys & secret_fields).should be_empty
        created["sys_admin"]?.should_not be_nil

        Model::User.find!(created["id"].as_s).password_digest.should_not be_nil
        Model::User.find!(created["id"].as_s).destroy
      end

      it "does not return SSO tokens when a user updates their own profile" do
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        user.access_token = "ms-access-token-update"
        user.refresh_token = "ms-refresh-token-update"
        user.save!

        result = client.patch(
          path: File.join(Users.base_route, user.id.as(String)),
          body: {nickname: "nick-#{Random.rand(9999)}"}.to_json,
          headers: headers,
        )
        result.status_code.should eq 200
        (JSON.parse(result.body).as_h.keys & secret_fields).should be_empty
        result.body.should_not contain("ms-access-token-update")
        result.body.should_not contain("ms-refresh-token-update")
      ensure
        # the authentication user is shared across specs
        if user
          user.access_token = nil
          user.refresh_token = nil
          user.save!
        end
      end
    end
  end
end
