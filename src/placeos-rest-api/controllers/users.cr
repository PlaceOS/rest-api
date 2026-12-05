require "oauth2"
require "CrystalEmail"

require "./application"
require "./metadata"

module PlaceOS::Api
  # Users of the platform, their profiles and permissions
  class Users < Application
    include Utils::Permissions
    include Utils::GroupPermissions

    base "/api/engine/v2/users/"

    # Scopes
    ###############################################################################################

    before_action :can_read, only: [:index, :show, :search]
    before_action :can_write, only: [:create, :update, :destroy, :remove, :revive]

    # Resource tokens stay strictly admin-only.
    before_action :check_admin, only: [:delete_resource_token, :user_resource_token]

    # User CRUD: admin, or a "support" subsystem user with the verb's bit on
    # the org zone (mirrors short_url). `find_user`/`create` keep everything
    # scoped to the caller's own authority.
    @[AC::Route::Filter(:before_action, only: [:create, :destroy, :revive])]
    def check_user_management
      return if user_admin?
      ensure_support_access!([support_org_zone_id].compact, verb_permission)
    end

    ###############################################################################################

    @[AC::Route::Filter(:before_action, except: [:index, :create, :current, :resource_token, :groups, :search])]
    def find_user(
      @[AC::Param::Info(name: "id", description: "the id of the user", example: "user-1234")]
      lookup : String,
    )
      # Index ordering to use for resolving the user.
      ordering = if lookup.is_email?
                   {:email, :login_name}
                 else
                   {:id, :login_name, :staff_id}
                 end

      if Utils::Tenancy.enforce? && ordering.includes?(:id)
        id_lookup = lookup.starts_with?("user-") ? lookup : "user-#{lookup}"
        if by_id = ::PlaceOS::Model::User.find?(id_lookup)
          authority_for_resource!(by_id.authority_id, "user")
        end
      end
      authority = resource_authority!.id.as(String)

      ordering.each.compact_map { |id_type|
        case id_type
        when :id
          # TODO: Remove user id query prefixing.
          # Remove after June 2023, added to help with 2022 user id migration
          id_lookup = lookup.starts_with?("#{Model::User.table_name}-") ? lookup : "#{Model::User.table_name}-#{lookup}"
          ::PlaceOS::Model::User.find?(id_lookup)
        when :email
          ::PlaceOS::Model::User.find_by_email(authority_id: authority, email: lookup)
        when :login_name
          ::PlaceOS::Model::User.find_by_login_name(authority_id: authority, login_name: lookup)
        when :staff_id
          ::PlaceOS::Model::User.find_by_staff_id(authority_id: authority, staff_id: lookup)
        end
      }.first {
        # 404 if the `User` was not found
        raise PgORM::Error::RecordNotFound.new
      }.tap do |found|
        # The `:id` lookup above is not authority scoped — only admins may
        # resolve users belonging to other authorities, and only within their
        # reach. 404 (not 403) so foreign ids are indistinguishable from
        # unknown ones.
        raise PgORM::Error::RecordNotFound.new unless user_admin? || found.authority_id == authority
        ensure_authority_reach!(found.authority_id, "user")
        Log.context.set(user_id: found.id)
        @user = found
      end
    end

    getter! user : ::PlaceOS::Model::User

    # Check the user has access to the model
    @[AC::Route::Filter(:before_action, only: [:update])]
    protected def check_authorization
      # Self-service and admins always allowed.
      return if user.id == current_user.id || user_admin?
      # Otherwise a "support" subsystem user may manage users within their
      # own authority (Update on the org zone).
      raise Error::Forbidden.new unless user.authority_id == current_user.authority_id
      ensure_support_access!([support_org_zone_id].compact, ::PlaceOS::Model::Permissions::Update)
    end

    ###############################################################################################

    # Render the current user
    @[AC::Route::GET("/current")]
    def current : ::PlaceOS::Model::User::AdminMetadataResponse
      current_user.to_admin_metadata_struct
    rescue e : PgORM::Error::RecordNotFound
      raise Error::Unauthorized.new("user not found")
    end

    alias AccessToken = ::PlaceOS::Model::User::ResourceToken

    # Obtain a token to the current users SSO resources
    # this token is used for delegated access to things like MS Graph API or Google API in the context of the user
    # we only make this token available to the current user (admin users don't have access)
    @[AC::Route::POST("/resource_token")]
    def resource_token : AccessToken
      get_user_token(current_user)
    end

    # Obtain a token to the specified users SSO resources
    # requires the PlaceOS 'users' scope to be specified explicity for access
    @[AC::Route::POST("/:id/resource_token")]
    def user_resource_token : AccessToken
      raise Error::Forbidden.new("Explicitly requires 'users' scope") unless user_token.scope.find { |s| s.resource == "users" }
      get_user_token(user)
    end

    # removes the saved resource token of a user
    # a new one can be obtained via SSO authentication
    @[AC::Route::DELETE("/:id/resource_token", status_code: HTTP::Status::ACCEPTED)]
    def delete_resource_token : Nil
      user.access_token = nil
      user.refresh_token = nil
      user.expires_at = nil
      user.expires = false
      user.save!
    end

    protected def get_user_token(user : Model::User) : AccessToken
      authority = user.authority
      raise Error::NotFound.new("no valid authority") unless authority

      user.resource_token(authority)
    rescue error : Model::Error::NoResourceToken
      raise Error::NotFound.new(error.message || "no resource token available")
    end

    # CRUD
    ###############################################################################################

    alias UserDetails = ::PlaceOS::Model::User::AdminResponse | ::PlaceOS::Model::User::PublicResponse | ::PlaceOS::Model::User::AdminMetadataResponse | ::PlaceOS::Model::User::PublicMetadataResponse

    # Never render a raw `Model::User`: its default JSON includes the password
    # digest and SSO access / refresh tokens. The admin view adds fields such
    # as `sys_admin` and `support` to the public view, neither includes secrets.
    protected def user_details(user : ::PlaceOS::Model::User, admin_view : Bool, include_metadata : Bool = false) : UserDetails
      if admin_view
        include_metadata ? user.to_admin_metadata_struct : user.to_admin_struct
      else
        include_metadata ? user.to_public_metadata_struct : user.to_public_struct
      end
    end

    # returns a list of users
    @[AC::Route::GET("/")]
    def index(
      @[AC::Param::Info(description: "include soft deleted users in the results", example: "true")]
      include_deleted : Bool = false,
      @[AC::Param::Info(description: "include user metadata in the response", example: "true")]
      include_metadata : Bool = false,
      @[AC::Param::Info(description: "admin users can view other domains, ignored for other users", example: "auth-12345")]
      authority_id : String? = nil,
      @[AC::Param::Info(description: "admin users can list the users of every domain owned by this organisation (must be within reach)", example: "0192f1c4-7a6b-7c4d-9f3e-1a2b3c4d5e6f")]
      organisation_id : UUID? = nil,
    ) : Array(UserDetails)
      # PG full-text search (PPT-2644)
      # NOTE: email-shaped queries used to be quote-wrapped for an
      # Elasticsearch phrase match; the user table's search_vector tokenizes
      # email addresses on [@._] and also keeps the whole address as a
      # lexeme, so `q` passes straight through `paginate_search`
      query = scope_authorities(::PlaceOS::Model::User.all)

      query = query.where(deleted: false) unless include_deleted

      if !user_admin?
        # regular users can only see their own domain
        query = query.where(authority_id: resource_authority!.id.as(String))
      elsif authority = authority_id
        ensure_authority_reach!(authority, "domain")
        query = query.where(authority_id: authority)
      else
        # admins see every domain within reach, narrowed to one organisation on request
        query = narrow_authorities(scope_authorities(query), organisation_id)
      end

      results = paginate_search(query, ::PlaceOS::Model::User.table_name)

      admin_view = user_support?
      results.map { |found| user_details(found, admin_view, include_metadata) }
    end

    # returns the profile of the selected user
    @[AC::Route::GET("/:id")]
    def show(
      @[AC::Param::Info(description: "include user metadata in the response", example: "true")]
      include_metadata : Bool = false,
    ) : UserDetails
      # Regular users only see limited "public" information
      user_details(user, user_support?, include_metadata)
    end

    # add a new local user
    @[AC::Route::POST("/", body: :new_user, status_code: HTTP::Status::CREATED)]
    def create(new_user : JSON::Any) : UserDetails
      body = new_user.to_json
      new_user = ::PlaceOS::Model::User.from_json(body)

      if user_admin?
        new_user.authority ||= resource_authority!
        # Admin attributes (sys_admin, support, groups, login_name, ...) may
        # only be set by admins — support-subsystem creators would otherwise
        # be able to mint sys-admins.
        new_user.assign_admin_attributes_from_json(body)
        # allow sys-admins to create users on other domains within reach
        new_user.authority ||= resource_authority!
        ensure_authority_reach!(new_user.authority_id, "domain")
      else
        # non-admins always create users in their own authority
        new_user.authority = resource_authority!
      end

      ensure_privilege_fields!(new_user.authority_id, JSON.parse(body))
      raise Error::ModelValidation.new(new_user.errors) unless new_user.save
      user_details(new_user, admin_view: user_support?)
    end

    # udpate a users profile
    @[AC::Route::PATCH("/:id", body: :new_user)]
    @[AC::Route::PUT("/:id", body: :new_user)]
    def update(new_user : JSON::Any) : UserDetails
      # Prevent modification of user email via this endpoint - [PPT-2459]
      new_user.as_h?.try &.delete("email")

      # Allow additional attributes to be applied by admins
      # (the users themselves should not have access to these)
      body = new_user.to_json
      with_organisation_admin_lock(user) do |the_user|
        was_active_admin = the_user.sys_admin && !the_user.deleted
        original_authority = the_user.authority_id
        ensure_privilege_fields!(original_authority, new_user)
        the_user.assign_admin_attributes_from_json(body) if user_admin?
        the_user.assign_attributes_from_json(body)
        ensure_authority_reach!(the_user.authority_id, "user")
        if Utils::Tenancy.enforce? && the_user.authority_id != original_authority
          raise Error::ModelValidation.new([Utils::Tenancy::Failure.new(:authority_id, "user ownership cannot be changed")])
        end
        if was_active_admin && (!the_user.sys_admin || the_user.deleted)
          ensure_organisation_admin_remains!(the_user, was_active_admin)
        end
        raise Error::ModelValidation.new(the_user.errors) unless the_user.save
        user_details(the_user, admin_view: user_support? || the_user.id == current_user.id)
      end
    end

    private def ensure_privilege_fields!(authority_id : String?, attributes : JSON::Any)
      if fields = attributes.as_h?
        protected_fields = {"password", "sys_admin", "support", "groups", "login_name", "staff_id", "card_number"}
        ensure_credential_management!(authority_id) if protected_fields.any? { |field| fields.has_key?(field) }
      end
    end

    # Destroy user, revoke authentication.
    @[AC::Route::DELETE("/:id", status_code: HTTP::Status::ACCEPTED)]
    def destroy(
      force_removal : Bool = false,
    ) : Nil
      with_organisation_admin_lock(user) do |target|
        ensure_organisation_admin_remains!(target, target.sys_admin && !target.deleted)
        if !force_removal && target.authority.try &.internals["soft_delete"]? == true
          target.deleted = true
          raise Error::ModelValidation.new(target.errors) unless target.save
        else
          user_id = target.id.as(String)
          authority_id = target.authority_id.as(String)
          target.destroy
          publish_metadata_change(user_id, :destroy_all, {parent_id: user_id}, [authority_id])
        end
      end
    end

    private def with_organisation_admin_lock(target : ::PlaceOS::Model::User, & : ::PlaceOS::Model::User -> T) : T forall T
      return yield target if !Utils::Tenancy.enforce? || accessible_tenancy.cluster?
      owner = target.authority.try(&.organisation_id)
      return yield target unless owner
      result = nil.as(T?)
      PgORM::Database.transaction do |tx|
        tx.connection.exec("SELECT pg_advisory_xact_lock(hashtext($1))", args: ["placeos:organisation-admin:#{owner}"])
        fresh = ::PlaceOS::Model::User.find!(target.id.as(String))
        ensure_authority_reach!(fresh.authority_id, "user")
        result = yield fresh
      end
      result.as(T)
    end

    # An organisation admin cannot remove their organisation's last admin.
    # Cluster admins may, which is how a whole domain gets torn down.
    protected def ensure_organisation_admin_remains!(target : ::PlaceOS::Model::User, active_admin : Bool = target.sys_admin) : Nil
      return unless active_admin
      return if accessible_tenancy.cluster?
      organisation_id = ::PlaceOS::Model::Authority.find?(target.authority_id.as(String)).try(&.organisation_id)
      return unless organisation_id
      remaining = ::PlaceOS::Model::User
        .where(sys_admin: true, deleted: false)
        .where("authority_id IN (SELECT id FROM authority WHERE organisation_id = ?::uuid)", organisation_id.to_s)
        .where("id <> ?", target.id.as(String))
        .count
      raise Error::Forbidden.new("at least one organisation admin must remain") if remaining == 0
    end

    # undelete a user
    @[AC::Route::POST("/:id/revive")]
    def revive
      user.deleted = false
      raise Error::ModelValidation.new(user.errors) unless user.save
    end

    ###############################################################################################

    # return a users metadata
    @[AC::Route::GET("/:id/metadata")]
    def metadata(
      @[AC::Param::Info(description: "filter metadata by a particular entry", example: "department")]
      name : String? = nil,
    ) : Hash(String, ::PlaceOS::Model::Metadata::Interface)
      parent_id = user.id.not_nil!
      ::PlaceOS::Model::Metadata.build_metadata(parent_id, name)
    end

    # Returns the groups these users are in
    @[AC::Route::GET("/groups", converters: {emails: ConvertStringArray})]
    def groups(
      @[AC::Param::Info(description: "the user emails whos group membership we are interested", example: "user1@org.com,user2@org.com")]
      emails : Array(String),
    ) : Array(::PlaceOS::Model::User::GroupResponse)
      unless (errors = self.class.validate_emails(emails)).empty?
        raise Error::ModelValidation.new(errors, "not all provided emails were valid")
      end

      ::PlaceOS::Model::User
        .find_by_emails(authority_id: current_user.authority_id.as(String), emails: emails)
        .map &.to_group_struct
    end

    def self.validate_emails(emails) : Array(Error::Field)
      emails.each_with_object([] of Error::Field) do |email, errors|
        errors << Error::Field.new(:emails, "#{email} is an invalid email") unless email.is_email?
      end
    end

    # Search User metadata with provided JSON Path query.
    # query need to follow JSONPath query expression as described in
    # https://www.ietf.org/archive/id/draft-ietf-jsonpath-base-14.html
    @[AC::Route::GET("/metadata/search")]
    def search(
      @[AC::Param::Info(description: "filter expression in JSONPath format", example: "$.bookings.allowed_daily_desk_count ? (@>0)")]
      filter : String,
      @[AC::Param::Info(description: "the maximum number of results to return", example: "10000")]
      limit : Int32 = 100,
      @[AC::Param::Info(description: "the starting offset of the result set. Used to implement pagination")]
      offset : Int32 = 0,
    ) : Array(UserDetails)
      authority_ids = Utils::Tenancy.enforce? ? resource_authority_ids(required: ::PlaceOS::Model::Permissions::Read) : [current_user.authority_id.as(String)]
      authority_filter = authority_ids.empty? ? "1 = 0" : "u.authority_id IN (#{authority_ids.map_with_index { |_, index| "$#{index + 2}" }.join(", ")})"
      sql = <<-SQL
        from "user" u INNER JOIN "metadata" m ON m.parent_id = u.id AND
        jsonb_path_exists(m.details, $1) and #{authority_filter}
      SQL
      args = [filter] + authority_ids

      total = PgORM::Database.connection do |db|
        db.query_one "SELECT COUNT(DISTINCT u.id) #{sql}", args: args, &.read(Int64)
      end

      range_start = offset > 0 ? offset - 1 : 0

      result = ::PlaceOS::Model::User.find_all_by_sql(<<-SQL, args: args)
        SELECT DISTINCT u.* #{sql} ORDER BY u.id LIMIT #{limit} OFFSET #{range_start}
      SQL

      range_end = result.size + range_start

      response.headers["X-Total-Count"] = total.to_s
      response.headers["Content-Range"] = "users #{offset + 1}-#{range_end}/#{total}"

      if range_end < total
        next_query = query_params.dup
        next_query["offset"] = (range_end + 1).to_s
        next_query["limit"] = limit.to_s
        path = File.join(base_route, "metadata/search")
        response.headers["Link"] = %(<#{path}?#{next_query}>; rel="next")
      end

      admin_view = user_support?
      result.map { |found| user_details(found, admin_view) }
    end
  end
end
