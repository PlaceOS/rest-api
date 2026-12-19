require "./application"

module PlaceOS::Api
  # Settings, configuration (optionally encrypted) applied to drivers, modules, systems and zones
  class Settings < Application
    include Utils::Permissions
    include Utils::GroupPermissions

    base "/api/engine/v2/settings/"

    # Scopes
    ###############################################################################################

    before_action :can_read, only: [:index, :show, :history]
    before_action :can_write, only: [:create, :update, :destroy, :remove]

    # permissions are checked as part of the route
    before_action :check_admin, except: [:index, :show, :create, :update, :destroy]

    ###############################################################################################

    @[AC::Route::Filter(:before_action, except: [:index, :create])]
    def find_current_settings(id : String)
      Log.context.set(settings_id: id)
      # Find will raise a 404 (not found) if there is an error
      @current_settings = ::PlaceOS::Model::Settings.find!(id)
    end

    getter! current_settings : ::PlaceOS::Model::Settings

    # Permissions
    ###############################################################################################

    def can_view?(parent_id)
      ensure_parent_reach!(parent_id)
      raise Error::Forbidden.new unless settings_viewable?(parent_id)
    end

    # Admins write every level. The support subsystem (the verb's bit on the
    # parent's zones) and zone admins write None and Support, the levels they
    # can read.
    def can_modify?(setting)
      parent_id = setting.parent_id.as(String)
      ensure_parent_reach!(parent_id)
      ensure_parent_reach!(parent_id, required: ::PlaceOS::Model::Permissions::Manage) if Utils::Tenancy.enforce? && !setting.encryption_level.none?
      # driver settings are shared by every organisation
      check_cluster_admin if parent_id.starts_with?(::PlaceOS::Model::Driver.table_name)
      return if user_admin?
      level = setting.encryption_level
      raise Error::Forbidden.new("can only modify unencrypted and support level settings") unless level.none? || level.support?
      # A parent with no derivable zones (e.g. a driver) stays admin-only.
      return if support_subsystem_grants?(support_zones_for_parent(parent_id), verb_permission)
      raise Error::Forbidden.new unless settings_legacy_access?(parent_id, admin_required: true)
    end

    # Clients are never sent stored ciphertext, and it is stored as it is when
    # sent back, where it would decrypt at whatever level the record claims.
    private def reject_encrypted!(setting : ::PlaceOS::Model::Settings)
      return unless ::PlaceOS::Encryption.is_encrypted?(setting.settings_string)
      raise Error::ModelValidation.new([Error::Field.new(:settings_string, "must not be encrypted")])
    end

    ###############################################################################################

    # list the settings associated with the provided parent object
    @[AC::Route::GET("/", converters: {parent_id: ConvertStringArray})]
    def index(
      parent_id : Array(String)? = nil,
    ) : Array(::PlaceOS::Model::Settings)
      if parents = parent_id
        parents.each { |pid| can_view?(pid) }

        # Directly search for model's settings
        parent_settings = ::PlaceOS::Model::Settings.for_parent(parents)
        parent_settings.each { |setting| reveal_settings(setting) }
        parent_settings
      else
        raise Error::Forbidden.new unless user_support?
        # the unscoped list spans every organisation
        check_cluster_admin

        # PG full-text search (PPT-2644): `q` matches the settings keys (and
        # id) — the settings body itself is deliberately not searchable.
        # No name column — order by id.
        results = paginate_search(::PlaceOS::Model::Settings.all, ::PlaceOS::Model::Settings.table_name, order: "id")
        results.each { |setting| reveal_settings(setting) }
        results
      end
    end

    # return the requested setting details
    @[AC::Route::GET("/:id")]
    def show : ::PlaceOS::Model::Settings
      can_view?(current_settings.parent_id.as(String))
      reveal_settings(current_settings)
    end

    # udpate a setting
    @[AC::Route::PATCH("/:id", body: :setting)]
    @[AC::Route::PUT("/:id", body: :setting)]
    def update(setting : ::PlaceOS::Model::Settings) : ::PlaceOS::Model::Settings
      current = current_settings
      can_modify?(current)
      reject_encrypted!(setting)

      # The level picks the encryption key, so it is fixed once a record exists
      if setting.encryption_level_assigned? && setting.encryption_level != current.encryption_level
        raise Error::BadRequest.new("encryption_level cannot be changed")
      end

      # A level the caller can't read comes back empty, sending that back leaves it as it is
      level = current.encryption_level
      hidden = level.never_display? || level > settings_visible_level(current.parent_id.as(String))
      setting.settings_string = current.settings_string if hidden && setting.settings_string.blank?

      current.assign_attributes(setting)
      current.modified_by = current_user
      can_modify?(current)

      raise Error::ModelValidation.new(current.errors) unless current.save
      reveal_settings(current)
    end

    # add a new setting
    @[AC::Route::POST("/", body: :setting, status_code: HTTP::Status::CREATED)]
    def create(setting : ::PlaceOS::Model::Settings) : ::PlaceOS::Model::Settings
      can_modify?(setting)
      reject_encrypted!(setting)
      setting.modified_by = current_user
      raise Error::ModelValidation.new(setting.errors) unless setting.save
      reveal_settings(setting)
    end

    # remove a setting
    @[AC::Route::DELETE("/:id", status_code: HTTP::Status::ACCEPTED)]
    def destroy : Nil
      can_modify?(current_settings)
      current_settings.destroy
    end

    # Returns the version history for a Settings model
    @[AC::Route::GET("/:id/history")]
    def history(
      @[AC::Param::Info(description: "the maximum number of results to return", example: "10000")]
      limit : Int32 = 15,
      @[AC::Param::Info(description: "the starting offset of the result set. Used to implement pagination")]
      offset : Int32 = 0,
    ) : Array(::PlaceOS::Model::Settings)
      can_view?(current_settings.parent_id.as(String))
      history = current_settings.history(offset: offset, limit: limit).to_a
      history.each { |version| reveal_settings(version) }

      total = current_settings.history_count
      range_start = offset
      range_end = history.size + range_start

      response.headers["X-Total-Count"] = total.to_s
      response.headers["Content-Range"] = "sets #{range_start}-#{range_end}/#{total}"

      # Set link
      if range_end < total
        query_params["offset"] = (range_end + 1).to_s
        query_params["limit"] = limit.to_s
        path = File.join(base_route, "/#{current_settings.id}/history")
        response.headers["Link"] = %(<#{path}?#{query_params}>; rel="next")
      end

      history
    end
  end
end
