require "placeos-core-client"
require "placeos-driver/proxy/system"

require "./application"
require "./url_proxy"
require "./modules"
require "./settings"
require "../websocket"

module PlaceOS::Api
  # Systems are typically rooms or spaces, they can represent digital signage endpoints and are a collection of modules (devices) placed in zones
  class Systems < Application
    include Utils::CoreHelper
    include Utils::Permissions
    include Utils::GroupPermissions

    base "/api/engine/v2/systems/"

    # Scopes
    ###############################################################################################

    # For access to the module runtime.
    generate_scope_check "control"

    # Allow unscoped access to details of a single `ControlSystem`
    before_action :can_read_guest, only: [:show, :sys_zones, :camera]

    before_action :can_read, only: [:index, :find_by_email, :settings]
    before_action :can_write, only: [:create, :update, :destroy, :add_module, :remove_module, :start, :stop]

    before_action :can_read_control, only: [:types, :functions, :state, :state_lookup]
    before_action :can_write_control, only: [:execute]
    before_action :can_open_control, only: [:control]

    # Each websocket command applies its own read/write scope check.
    protected def can_open_control
      allowed = {Access::Read, Access::Write}.any? do |access|
        Utils::Scopes.can_scope_access?(user_token, ROUTE_RESOURCE, access) || Utils::Scopes.can_scope_access?(user_token, "control", access)
      end
      raise Error::Forbidden.new("control access required") unless allowed
    end

    ###############################################################################################

    @[AC::Route::Filter(:before_action, only: [:show, :update, :destroy, :sys_zones, :settings, :add_module, :remove_module, :start, :stop, :camera])]
    def find_current_control_system(
      sys_id : String,
    )
      Log.context.set(control_system_id: sys_id)
      # Find will raise a 404 (not found) if there is an error
      system = if sys_id.includes?('@')
                 systems = find_by_email([sys_id])
                 raise Error::NotFound.new("no system with email: #{sys_id}") if systems.empty?
                 systems.first
               else
                 ::PlaceOS::Model::ControlSystem.find!(sys_id)
               end
      ensure_reach!(system)
      @current_control_system = system
    end

    # The lazily gated routes (execute, functions, state, state_lookup, types)
    # take the system id without loading the row; a system that exists must
    # be in reach.
    @[AC::Route::Filter(:before_action, only: [:execute, :functions, :state, :state_lookup, :types, :metadata])]
    def check_lazy_reach(sys_id : String)
      if system = ::PlaceOS::Model::ControlSystem.find?(sys_id)
        ensure_reach!(system)
      elsif Utils::Tenancy.enforce?
        raise Error::NotFound.new("system not found")
      end
    end

    getter! current_control_system : ::PlaceOS::Model::ControlSystem

    @[AC::Route::Filter(:before_action, only: [:update, :create], body: :control_system)]
    def parse_update_control_system(control_system : ::PlaceOS::Model::ControlSystem)
      # prevent bypass of email initialisation
      if email = control_system.email
        control_system.email = ::PlaceOS::Model::Email.new(email.to_s)
      end

      if !control_system.camera_feeds_assigned? && control_system.legacy_camera_snapshot_urls_assigned?
        existing_feeds = @current_control_system.try { |system| system.camera_feeds.group_by(&.url) }
        urls = control_system.legacy_camera_snapshot_urls || [] of String
        control_system.camera_feeds = urls.map do |url|
          existing_feeds.try(&.[url]?).try(&.shift?) || ::PlaceOS::Model::ControlSystem::CameraFeed.new(name: "", url: url)
        end
      end
      control_system.legacy_camera_snapshot_urls = nil
      @control_system_update = control_system
    end

    getter! control_system_update : ::PlaceOS::Model::ControlSystem

    # Permissions
    ###############################################################################################

    before_action :check_admin, except: [
      :index, :show, :find_by_email, :control, :execute, :types,
      :destroy, :update, :create, :add_module, :remove_module,
      :state, :state_lookup, :functions, :start, :stop, :camera, :settings,
    ]

    # The same readers as the system's own settings records, each inherited
    # setting is then judged against its own parent.
    @[AC::Route::Filter(:before_action, only: [:settings])]
    def check_settings_permissions
      raise Error::Forbidden.new unless settings_viewable?(current_control_system.id.as(String))
    end

    @[AC::Route::Filter(:before_action, only: [:destroy, :add_module, :remove_module])]
    def check_admin_permissions
      return if user_admin?
      return if has_legacy_access?(current_control_system.zones, admin_required: true)
      # "support" subsystem: needs the verb-appropriate bit (or Manage)
      # on the system's zones.
      return if support_subsystem_grants?(current_control_system.zones, verb_permission)
      raise Error::Forbidden.new
    end

    # Subsystems that may act on a system through the group-permissions
    # model: "support" always; "signage" only for signage displays.
    SYSTEM_SUBSYSTEMS         = ["support"]
    SIGNAGE_SYSTEM_SUBSYSTEMS = ["support", "signage"]

    @[AC::Route::Filter(:before_action, only: [:update])]
    def check_update_permissions
      return if user_support?

      current = current_control_system
      updated = control_system_update

      legacy_ok = has_legacy_access?(current.zones, admin_required: false) &&
                  has_legacy_access?(updated.zones, admin_required: false)
      return if legacy_ok

      # "signage" users may only touch systems that are (and remain)
      # signage displays; "support" covers any system.
      # NOTE: `Application`'s JSON parser rebuilds the model via
      # `assign_attributes_from_json`, so `*_assigned?` (not `*_present?`)
      # tells us which fields the request body actually supplied.
      stays_signage = current.signage && (!updated.signage_assigned? || updated.signage)
      subsystems = stays_signage ? SIGNAGE_SYSTEM_SUBSYSTEMS : SYSTEM_SUBSYSTEMS

      # Update (or Manage) on the existing system's zones.
      unless subsystem_grants_on_zones?(subsystems, current.zones, ::PlaceOS::Model::Permissions::Update)
        raise Error::Forbidden.new
      end

      # Any zones being *added* must be granted or sit above a granted
      # zone in the resulting zone set — unrelated zones can't be attached.
      # Zones already on the system are not re-checked.
      if updated.zones_assigned?
        added = updated.zones - current.zones
        unless added.empty? || subsystem_covers_zones?(subsystems, added, ::PlaceOS::Model::Permissions::Update, within: updated.zones)
          raise Error::Forbidden.new
        end
      end
    end

    @[AC::Route::Filter(:before_action, only: [:create])]
    def check_create_permissions
      return if user_support?
      sys = control_system_update
      return if has_legacy_access?(sys.zones, admin_required: false)

      # Create (or Manage) covering *every* proposed zone via "support"
      # (or "signage" when creating a signage display) — see
      # `subsystem_covers_zones?`.
      subsystems = sys.signage ? SIGNAGE_SYSTEM_SUBSYSTEMS : SYSTEM_SUBSYSTEMS
      return if subsystem_covers_zones?(subsystems, sys.zones, ::PlaceOS::Model::Permissions::Create)
      raise Error::Forbidden.new
    end

    # start, stop: control-plane operations on `current_control_system`,
    # which `find_current_control_system` has already loaded.
    @[AC::Route::Filter(:before_action, only: [:start, :stop])]
    def check_runtime_permissions
      return if user_support?
      return if support_subsystem_grants?(current_control_system.zones, ::PlaceOS::Model::Permissions::Operate)
      raise Error::Forbidden.new
    end

    # execute, functions: same gate as start/stop but the system isn't
    # pre-loaded. Look up zones lazily so admin/support short-circuit
    # avoids the DB round-trip (and so we don't break the state-spec
    # pattern of clearing ControlSystem and relying on Redis only).
    @[AC::Route::Filter(:before_action, only: [:execute, :functions])]
    def check_runtime_permissions_lazy(sys_id : String)
      return if user_support?
      return if support_subsystem_grants?(control_system_zones(sys_id), ::PlaceOS::Model::Permissions::Operate)
      raise Error::Forbidden.new
    end

    # state, state_lookup: read-only state queries gated by admin/support
    # OR the support subsystem with Read (or Manage) on the system's
    # zones. Same lazy-lookup pattern as execute/functions.
    @[AC::Route::Filter(:before_action, only: [:state, :state_lookup])]
    def check_state_permissions(sys_id : String)
      return if user_support?
      return if support_subsystem_grants?(control_system_zones(sys_id), ::PlaceOS::Model::Permissions::Read)
      raise Error::Forbidden.new
    end

    private def control_system_zones(sys_id : String) : Array(String)
      ::PlaceOS::Model::ControlSystem.find!(sys_id).zones
    end

    def check_access_level(zones : Array(String), admin_required : Bool = false)
      raise Error::Forbidden.new unless has_legacy_access?(zones, admin_required: admin_required)
    end

    # Response helpers
    ###############################################################################################

    # extend the ControlSystem model to handle our return values
    class ::PlaceOS::Model::ControlSystem
      protected def on_to_json(json : JSON::Builder)
        super
        json.field "camera_snapshot_urls", camera_feeds.map(&.url)
      end

      @[JSON::Field(key: "zone_data")]
      property zone_data_details : Array(::PlaceOS::Model::Zone)? = nil

      @[JSON::Field(key: "module_data")]
      property module_data_details : Array(::PlaceOS::Model::Module)? = nil

      # source => list of playlists
      # i.e. zone-xyz => ["playlist-1", "playlist-2"]
      @[JSON::Field(key: "playlist_mappings")]
      property playlist_mappings : Hash(String, Array(String))? = nil

      # playlist-1 => [configuration, media list]
      @[JSON::Field(key: "playlist_config")]
      property playlist_config : Hash(String, Tuple(::PlaceOS::Model::Playlist, Array(String)))? = nil

      # media details (for caching)
      @[JSON::Field(key: "playlist_media")]
      property playlist_media : Array(::PlaceOS::Model::Playlist::Item)? = nil

      # plugin details
      @[JSON::Field(key: "signage_plugins")]
      property signage_plugins : Array(::PlaceOS::Model::SignagePlugin)? = nil

      # signage template schedules
      @[JSON::Field(key: "template_schedules")]
      property signage_template_schedules : Array(::PlaceOS::Model::SignageTemplate::SystemTemplate)? = nil

      # video wall playback sync, only present for synchronised displays
      @[JSON::Field(key: "sync")]
      property signage_sync : ::PlaceOS::Api::Signage::Sync? = nil
    end

    ###############################################################################################

    # Websocket API session manager
    class_getter session_manager : WebSocket::Manager { WebSocket::Manager.new(RemoteDriver.default_discovery) }

    # list the systems in a cluster
    @[AC::Route::GET("/", converters: {features: ConvertStringArray, email: ConvertStringArray, zone_id: ConvertStringArray})]
    def index(
      @[AC::Param::Info(description: "return only bookable or non-bookable rooms (returns both when not specified)", example: "true")]
      bookable : Bool? = nil,
      @[AC::Param::Info(description: "return only rooms with capacity equal or greater than that provided", example: "5")]
      capacity : Int32? = nil,
      @[AC::Param::Info(description: "return only systems whos resource address match one of the emails provided", example: "room@org.com,room2@org.com")]
      email : Array(String)? = nil,
      @[AC::Param::Info(description: "return only rooms who have all of the features requested", example: "whiteboard,vidconf,display")]
      features : Array(String)? = nil,
      @[AC::Param::Info(description: "return only systems which have the module id provided", example: "mod-1234")]
      module_id : String? = nil,
      @[AC::Param::Info(description: "return systems which are using the trigger id provided", example: "trig-1234")]
      trigger_id : String? = nil,
      @[AC::Param::Info(description: "return systems which are in the zones provided", example: "zone-1234,zone-4567")]
      zone_id : Array(String)? = nil,
      @[AC::Param::Info(description: "return systems anchored by this group's GroupZone rows; non-support callers must have Read on the group")]
      group_id : UUID? = nil,
      @[AC::Param::Info(description: "return systems in any zone the caller can reach (transitively) within the given subsystem code, e.g. 'signage'")]
      subsystem : String? = nil,
      @[AC::Param::Info(description: "return systems which are public", example: "true")]
      public : Bool? = nil,
      @[AC::Param::Info(description: "return systems which are signage", example: "true")]
      signage : Bool? = nil,
      @[AC::Param::Info(description: "only rows owned by this organisation (must be within reach)", example: "0192f1c4-7a6b-7c4d-9f3e-1a2b3c4d5e6f")]
      organisation_id : UUID? = nil,
    ) : Array(::PlaceOS::Model::ControlSystem)
      # PG full-text search (PPT-2644)
      query = narrow_organisation(scope_organisations(::PlaceOS::Model::ControlSystem.all), organisation_id)

      # `zone_id` keeps its original AND semantics — a system must
      # contain *every* listed zone. The intended use is intersection
      # filters like "all meeting rooms on level 3", where each zone
      # tag narrows the result.
      if zone_id && !zone_id.empty?
        query = query.where("zones @> #{sql_array(zone_id)}", zone_id)
      end

      # `group_id` and `subsystem` build an OR scope — a system needs
      # to be in *any one* of the resolved zones (array overlap).
      # When both are supplied the lists union; when neither is, no
      # scope clause is added.
      scope_zones = [] of String

      if group_id
        unless user_support?
          perms = group_memberships(current_user)[group_id]? || ::PlaceOS::Model::Permissions::None
          raise Error::Forbidden.new unless perms.read?
        end
        scope_zones.concat(::PlaceOS::Model::GroupZone.where(group_id: group_id).to_a.map(&.zone_id))
      end

      if (sub = subsystem)
        authority_id = current_authority.as(::PlaceOS::Model::Authority).id.as(String)
        user_id = current_user.id.as(String)
        scope_zones.concat(::PlaceOS::Model::Group.accessible_zone_ids(authority_id, sub, user_id))
      end

      if group_id || subsystem
        if scope_zones.empty?
          # Caller asked for a scope but it resolved to nothing — no
          # systems can possibly match.
          set_collection_headers(0, ::PlaceOS::Model::ControlSystem.table_name)
          return [] of ::PlaceOS::Model::ControlSystem
        end
        scope_zones.uniq!
        query = query.where("zones && #{sql_array(scope_zones)}", scope_zones)
      end

      # Filter by module_id
      if module_id
        query = query.where("? = ANY(modules)", module_id)
      end

      # Filter by trigger_id — systems that have a TriggerInstance of
      # the given trigger.
      # NOTE: the Elasticsearch version combined a has_child clause with
      # a same-document type filter that no document could satisfy, so
      # `?trigger_id=` always returned an empty list — this implements
      # the intended semantics.
      if trigger_id
        query = query.where(
          "EXISTS (SELECT 1 FROM trig WHERE trig.control_system_id = sys.id AND trig.trigger_id = ?)",
          trigger_id
        )
      end

      # Filter by features — the system must have all of those requested
      if features && !features.empty?
        query = query.where("features @> #{sql_array(features)}", features)
      end

      # filter by capacity (equal or greater)
      if capacity
        query = query.where("capacity >= ?", capacity)
      end

      # filter by bookable
      unless bookable.nil?
        query = query.where(bookable: bookable)
      end

      # filter by emails — exact (case-insensitive) match on any of the
      # provided addresses.
      # NOTE: the Elasticsearch version placed email in an optional
      # `should` clause: on its own it filtered nothing and, combined
      # with `group_id`/`subsystem`, it OR-ed into (widened) the zone
      # scope. It is now a strict AND filter.
      if email && !email.empty?
        emails = email.map(&.strip.downcase)
        query = query.where("LOWER(email) = ANY(#{sql_array(emails)})", emails)
      end

      # filter by public (only filters when true, parity with the
      # previous behaviour — `?public=false` returns everything)
      if public
        query = query.where(public: true)
      end

      # filter by signage
      unless signage.nil?
        query = query.where(signage: signage)
      end

      paginate_search(query, ::PlaceOS::Model::ControlSystem.table_name)
    end

    # Finds all the systems with the specified email address
    @[AC::Route::GET("/with_emails", converters: {emails: ConvertStringArray})]
    def find_by_email(
      @[AC::Param::Info(name: "in", description: "comma seperated list of emails", example: "room1@org.com,room2@org.com")]
      emails : Array(String),
    ) : Array(::PlaceOS::Model::ControlSystem)
      systems = scope_organisations(::PlaceOS::Model::ControlSystem.where(email: emails.map(&.strip.downcase))).to_a
      set_collection_headers(systems.size, ::PlaceOS::Model::ControlSystem.table_name)
      systems
    end

    # Renders a control system
    @[AC::Route::GET("/:sys_id")]
    def show(
      @[AC::Param::Info(description: "return the system with the zone, module and driver information collected", example: "true")]
      complete : Bool = false,
    ) : ::PlaceOS::Model::ControlSystem
      # Guest JWTs include the control system id that they have access to
      if user_token.guest_scope?
        raise Error::Forbidden.new unless user_token.user.roles.includes?(current_control_system.id)
        return current_control_system
      end

      if complete
        sys = current_control_system
        sys.zone_data_details = current_control_system.zones.empty? ? [] of Model::Zone : scope_organisations(::PlaceOS::Model::Zone.where(id: current_control_system.zones), required: ::PlaceOS::Model::Permissions::Read).to_a

        # extend the module details with the driver details
        modules = current_control_system.modules.empty? ? [] of Model::Module : scope_organisations(::PlaceOS::Model::Module.where(id: current_control_system.modules), required: ::PlaceOS::Model::Permissions::Read).to_a
        drivers = Model::Driver.find_all modules.map(&.driver_id.as(String)).uniq!
        modules.select! do |mod|
          d_id = mod.driver_id.as(String)
          driver = drivers.find { |drive| drive.id == d_id }
          next unless driver

          mod.connected = if mod.running
                            storage = Driver::RedisStorage.new(mod.id.as(String))
                            storage["connected"]? != "false"
                          else
                            true
                          end

          mod.driver_details = Api::Modules::DriverDetails.new(driver.name, driver.description, driver.module_name)
        end
        sys.module_data_details = modules

        sys
      else
        current_control_system
      end
    end

    # Fetches a snapshot from the first camera feed with this exact name.
    # Feeds on the device proxy routes return a JPEG, PNG, GIF or WebP, others a JPEG or PNG.
    @[AC::Route::GET("/:sys_id/camera/:name")]
    def camera(
      @[AC::Param::Info(description: "the exact camera feed name from the system's camera_feeds. Use %20 or + for a space and %2B for a literal plus.", example: "Front")]
      name : String,
    ) : ImagePayload?
      if user_token.guest_scope? && !user_token.user.roles.includes?(current_control_system.id)
        raise Error::Forbidden.new
      end

      # Decode the raw segment when it contains a form-encoded space so %2B stays literal.
      encoded_name = request.path.rstrip('/').rpartition('/').last
      name = URI.decode_www_form(encoded_name) if encoded_name.includes?('+')
      feed = current_control_system.camera_feeds.find(&.name.==(name))
      raise Error::NotFound.new("camera feed not found") unless feed

      authority = current_authority.not_nil!

      # Feeds on this domain's device proxy routes are fetched in process, with
      # the device proxy's own access checks
      if target = UrlProxy.device_image_target(feed.url, authority.domain)
        bytes, mime_type = UrlProxy.new(context, :fetch_image).device_image(*target)
        return respond_with_image(bytes, mime_type)
      end

      # Anything else goes through the legacy external proxy with the caller's JWT
      token = acquire_token unless api_key
      raise Error::Unauthorized.new("a Bearer JWT is required for camera snapshots") unless token
      bytes, mime_type = CameraSnapshot.fetch(feed.url, authority.domain, token)
      respond_with_image(bytes, mime_type)
    end

    # Updates a control system
    @[AC::Route::PATCH("/:sys_id")]
    @[AC::Route::PUT("/:sys_id")]
    def update(
      @[AC::Param::Info(description: "must be provided to prevent overwriting newer config with old, in the case where multiple people might be editing a system", example: "3")]
      version : Int32,
    ) : ::PlaceOS::Model::ControlSystem
      if version != current_control_system.version
        raise Error::Conflict.new("Attempting to edit an old System version")
      end

      updated = control_system_update
      current = current_control_system
      current.assign_attributes(updated)
      current.version = version + 1
      if updated.zones_assigned?
        owner = organisation_for_zones(current.zones)
        if owner && current.organisation_id && owner != current.organisation_id
          raise Error::ModelValidation.new([Utils::Tenancy::Failure.new(:zones, "zones belong to another organisation")], "zones belong to another organisation")
        end
        current.organisation_id ||= owner
      end
      validate_sync_zone!(current)
      validate_module_references!(current)
      raise Error::ModelValidation.new(current.errors) unless current.save
      current
    end

    # adds a new system. The system belongs to its zones' organisation, or
    # the caller's when the zones are unowned.
    @[AC::Route::POST("/", status_code: HTTP::Status::CREATED)]
    def create : ::PlaceOS::Model::ControlSystem
      sys = control_system_update
      sys.organisation_id = organisation_for_zones(sys.zones)
      validate_sync_zone!(sys)
      validate_module_references!(sys)
      raise Error::ModelValidation.new(sys.errors) unless sys.save
      sys
    end

    private def validate_sync_zone!(system : ::PlaceOS::Model::ControlSystem)
      return unless Utils::Tenancy.enforce? && system.sign_sync_zone_id.presence
      return if signage_sync_zone(system)
      raise Error::ModelValidation.new([Utils::Tenancy::Failure.new(:sign_sync_zone_id, "does not exist")])
    end

    private def validate_module_references!(system : ::PlaceOS::Model::ControlSystem)
      return unless Utils::Tenancy.enforce?
      system.modules.each do |id|
        mod = ::PlaceOS::Model::Module.find!(id)
        ensure_reach!(mod)
      end
    end

    # removes a system, also destroys all the modules in the system that are not in any other systems
    @[AC::Route::DELETE("/:sys_id", status_code: HTTP::Status::ACCEPTED)]
    def destroy : Nil
      cs_id = current_control_system.id
      if Utils::Tenancy.enforce?
        validate_module_references!(current_control_system)
        current_control_system.modules.each do |id|
          ::PlaceOS::Model::ControlSystem.by_module_id(id).each { |system| ensure_reach!(system) }
        end
        current_control_system.system_triggers.each { |trigger| ensure_reach!(trigger) }
      end
      current_control_system.destroy
      publish_metadata_change(cs_id.as(String), :destroy_all, {parent_id: cs_id})
    end

    # Return all zones for this system
    @[AC::Route::GET("/:sys_id/zones")]
    def sys_zones : Array(::PlaceOS::Model::Zone)
      # Guest JWTs include the control system id that they have access to
      if user_token.guest_scope?
        raise Error::Forbidden.new unless user_token.user.roles.includes?(current_control_system.id)
      end

      # Save the DB hit if there are no zones on the system
      documents = if current_control_system.zones.empty?
                    [] of ::PlaceOS::Model::Zone
                  else
                    scope_organisations(::PlaceOS::Model::Zone.where(id: current_control_system.zones), required: ::PlaceOS::Model::Permissions::Read).to_a
                  end

      documents = documents.select { |zone| in_reach?(zone.organisation_id, ::PlaceOS::Model::Permissions::Read) } if Utils::Tenancy.enforce?
      set_collection_headers(documents.size, ::PlaceOS::Model::Zone.table_name)

      documents
    end

    # Return metadata for the system
    @[AC::Route::GET("/:sys_id/metadata")]
    def metadata(
      sys_id : String,
      name : String? = nil,
    ) : Hash(String, ::PlaceOS::Model::Metadata::Interface)
      ::PlaceOS::Model::Metadata.build_metadata(sys_id, name)
    end

    # Receive the collated settings for a system
    @[AC::Route::GET("/:sys_id/settings")]
    def settings : Array(::PlaceOS::Model::Settings)
      collated_settings_for(current_control_system)
    end

    # Adds the module to the system if it doesn't already exist
    @[AC::Route::PUT("/:sys_id/module/:module_id")]
    def add_module(
      module_id : String,
    ) : ::PlaceOS::Model::ControlSystem
      mod = ::PlaceOS::Model::Module.find?(module_id)
      raise Error::NotFound.new unless mod
      ensure_reach!(mod)
      # a cluster admin attaching an unowned module adopts it into the system's organisation
      if mod.organisation_id.nil? && (owner = current_control_system.organisation_id)
        mod.organisation_id = owner
        mod.save!
      end

      module_present = current_control_system.modules.includes?(module_id) || ::PlaceOS::Model::ControlSystem.add_module(current_control_system.id.as(String), module_id)
      raise "Failed to add ControlSystem Module" unless module_present

      # Return the latest version of the control system (read the primary so the
      # response reflects the module we just added, not a lagging replica).
      on_primary { ::PlaceOS::Model::ControlSystem.find!(current_control_system.id.as(String)) }
    end

    # Removes the module from the system and deletes it if not used elsewhere
    @[AC::Route::DELETE("/:sys_id/module/:module_id", status_code: HTTP::Status::ACCEPTED)]
    def remove_module(
      module_id : String,
    ) : ::PlaceOS::Model::ControlSystem
      if current_control_system.modules.includes?(module_id)
        current_control_system.remove_module(module_id)
        raise Error::ModelValidation.new(current_control_system.errors) unless current_control_system.save
      end

      current_control_system
    end

    # Module Functions
    ###########################################################################

    # Start modules
    @[AC::Route::POST("/:sys_id/start")]
    def start(
      @[AC::Param::Info(description: "start modules that only occur in the selected system", example: "false")]
      single_occurrence : Bool = true,
    ) : Nil
      Systems.module_running_state(running: true, control_system: current_control_system, single_occurrence: single_occurrence)
    end

    # Stop modules
    @[AC::Route::POST("/:sys_id/stop")]
    def stop(
      @[AC::Param::Info(description: "stop modules that only occur in the selected system", example: "false")]
      single_occurrence : Bool = true,
    ) : Nil
      Systems.module_running_state(running: false, control_system: current_control_system, single_occurrence: single_occurrence)
    end

    # Toggle the running state of ControlSystem's Module
    #
    protected def self.module_running_state(control_system : ::PlaceOS::Model::ControlSystem, running : Bool, single_occurrence : Bool = true)
      modules = single_occurrence ? control_system.modules_with_single_occurrence.map(&.id) : control_system.modules
      return if modules.empty?
      query = ::PlaceOS::Model::Module.where(id: modules, ignore_startstop: false)
      if Utils::Tenancy.enforce?
        owner = control_system.organisation_id
        return unless owner
        query = query.where(organisation_id: owner)
      end
      query.update_all(running: running)
    end

    # Driver Metadata, State and Status
    ###########################################################################

    # Runs a function in a system module
    @[AC::Route::POST("/:sys_id/:module_slug/:method", body: :args)]
    def execute(
      sys_id : String,
      @[AC::Param::Info(description: "the combined module class and index, index is optional and defaults to 1", example: "Display_2")]
      module_slug : String,
      @[AC::Param::Info(description: "the method to execute on the module", example: "power")]
      method : String,
      args : Array(JSON::Any),
    ) : Nil
      module_name, index = RemoteDriver.get_parts(module_slug)
      Log.context.set(module_name: module_name, index: index, method: method)

      edge_id = ->(module_id : String) { ::PlaceOS::Model::Module.find!(module_id).edge_id.as(String) }
      remote_driver = if Utils::Tenancy.enforce?
                        approved = approved_runtime_module!(sys_id, module_name, index)
                        RemoteDriver.new(module_id: approved.id.as(String), sys_id: sys_id, module_name: module_name, index: index, user_id: current_user.id, &edge_id)
                      else
                        RemoteDriver.new(sys_id: sys_id, module_name: module_name, index: index, user_id: current_user.id, &edge_id)
                      end

      response_text, status_code = remote_driver.exec(
        security: Utils::Tenancy.enforce? ? tenancy_policy.system_security(sys_id) : driver_clearance(user_token),
        function: method,
        args: args,
        request_id: request_id,
      )
      response.headers["Content-Type"] = "application/json"
      render text: response_text, status: status_code
    rescue error : Error
      raise error
    rescue e : RemoteDriver::Error
      handle_execute_error(e)
    rescue e
      render_error(HTTP::Status::INTERNAL_SERVER_ERROR, e.message, backtrace: e.backtrace)
    end

    # Look-up a module types in a system, returning a count of each type
    @[AC::Route::GET("/:sys_id/types")]
    def types(sys_id : String) : Hash(String, Int32)
      modules = ::PlaceOS::Model::Module.in_control_system(sys_id)
      if Utils::Tenancy.enforce?
        owner = ::PlaceOS::Model::ControlSystem.find!(sys_id).organisation_id
        modules.select! { |mod| !owner.nil? && mod.organisation_id == owner }
      end
      modules.tally_by(&.resolved_name)
    end

    # Returns the state of an associated module
    @[AC::Route::GET("/:sys_id/:module_slug")]
    def state(
      sys_id : String,
      @[AC::Param::Info(description: "the combined module class and index, index is optional and defaults to 1", example: "Display_2")]
      module_slug : String,
    ) : Hash(String, String)
      module_name, index = RemoteDriver.get_parts(module_slug)
      if Utils::Tenancy.enforce?
        return Modules.module_state(approved_runtime_module!(sys_id, module_name, index))
      end
      self.class.module_state(sys_id, module_name, index) || {} of String => String
    end

    # Returns the state lookup for a given key on a module.
    # Subscribe to the resource to be notified when the value changes
    @[AC::MCP(resource: "placeos://systems/{sys_id}/{module_slug}/{key}{?organisation_id}", mime_type: "application/json", subscribe: true, cache_ttl: 0)]
    @[AC::Route::GET("/:sys_id/:module_slug/:key")]
    def state_lookup(
      sys_id : String,
      @[AC::Param::Info(description: "the combined module class and index, index is optional and defaults to 1", example: "Display_2")]
      module_slug : String,
      @[AC::Param::Info(description: "the status key we are interested in", example: "power_state")]
      key : String,
    ) : JSON::Any
      module_name, index = RemoteDriver.get_parts(module_slug)
      module_id = if Utils::Tenancy.enforce?
                    approved_runtime_module!(sys_id, module_name, index).id
                  else
                    ::PlaceOS::Driver::Proxy::System.module_id?(system_id: sys_id, module_name: module_name, index: index)
                  end
      # `null` when the module or the key doesn't exist
      JSON.parse(module_id.try { |id| Driver::RedisStorage.new(id)[key]? } || "null")
    end

    record FunctionDetails, arity : Int32, params : Hash(String, JSON::Any), order : Array(String) do
      include JSON::Serializable
    end

    # Lists functions available on the driver
    # Filters higher privilege functions.
    @[AC::Route::GET("/:sys_id/functions/:module_slug")]
    def functions(
      sys_id : String,
      @[AC::Param::Info(description: "the combined module class and index, index is optional and defaults to 1", example: "Display_2")]
      module_slug : String,
    ) : Hash(String, FunctionDetails)
      module_name, index = RemoteDriver.get_parts(module_slug)
      metadata = if Utils::Tenancy.enforce?
                   approved = approved_runtime_module!(sys_id, module_name, index)
                   ::PlaceOS::Driver::Proxy::System.driver_metadata?(approved.id.as(String))
                 else
                   ::PlaceOS::Driver::Proxy::System.driver_metadata?(
                     system_id: sys_id,
                     module_name: module_name,
                     index: index,
                   )
                 end

      unless metadata
        message = "metadata not found for #{module_slug} on #{sys_id}"
        Log.debug { message }
        raise Error::NotFound.new(message)
      end

      hidden_functions = if user_token.is_admin?
                           # All functions available to admin
                           [] of String
                         elsif user_token.is_support?
                           # Admin functions hidden from support
                           metadata.security["administrator"]? || [] of String
                         else
                           # All privileged functions hidden from user without privileges
                           (metadata.security["support"]? || [] of String) + (metadata.security["administrator"]? || [] of String)
                         end

      # Delete keys to metadata for functions with higher privilege
      functions = metadata.interface.reject!(hidden_functions)

      # Transform function metadata
      functions.transform_values do |arguments|
        FunctionDetails.new(
          arity: arguments.size,
          params: arguments,
          order: arguments.keys,
        )
      end
    end

    private def approved_runtime_module!(sys_id : String, module_name : String, index : Int32) : ::PlaceOS::Model::Module
      mod = self.class.approved_runtime_module?(sys_id, module_name, index)
      raise Error::NotFound.new("module not found") unless mod
      ensure_reach!(mod)
      mod
    end

    # Runtime aliases are caches, so approve the ordered database membership first.
    def self.approved_runtime_module?(sys_id : String, module_name : String, index : Int32) : ::PlaceOS::Model::Module?
      return if index < 1
      system = ::PlaceOS::Model::ControlSystem.find?(sys_id)
      return unless system && system.organisation_id
      remaining = index
      system.modules.each do |module_id|
        mod = ::PlaceOS::Model::Module.find?(module_id)
        next unless mod && mod.resolved_name == module_name
        remaining -= 1
        next unless remaining.zero?
        return unless mod.organisation_id == system.organisation_id
        if parent_id = mod.control_system_id.presence
          parent = ::PlaceOS::Model::ControlSystem.find?(parent_id)
          return unless parent && parent.organisation_id == system.organisation_id && parent.modules.includes?(module_id)
        end
        runtime_id = ::PlaceOS::Driver::Proxy::System.module_id?(sys_id, module_name, index)
        return if runtime_id && runtime_id != module_id
        return mod
      end
      nil
    end

    def self.module_state(sys_id : String, module_name : String, index : Int32) : Hash(String, String)?
      if Utils::Tenancy.enforce?
        return approved_runtime_module?(sys_id, module_name, index).try { |mod| Modules.module_state(mod) }
      end
      # Look up module's id for module on system
      module_id = ::PlaceOS::Driver::Proxy::System.module_id?(
        system_id: sys_id,
        module_name: module_name,
        index: index
      )

      Modules.module_state(module_id) if module_id
    end

    # Websocket API
    ###########################################################################

    # the websocket API endpoint
    # use this to interact with systems and modules efficiently
    # Set `iface: true` on exec, bind, and unbind messages to address an interface
    @[AC::Route::WebSocket("/control")]
    def control(ws, fixed_device : Bool = false) : Nil
      Log.trace { "WebSocket API request" }
      Log.context.set(fixed_device: fixed_device)
      debug_authorizer = if Utils::Tenancy.enforce?
                           policy = tenancy_policy
                           ->(module_id : String) { policy.module_debug_access?(module_id) }
                         end
      Systems.session_manager.create_session(
        ws: ws,
        request_id: request_id,
        user: user_token,
        organisation_ids: tenancy.organisation_ids,
        authorizer: Utils::Tenancy.enforce? ? socket_tenancy_authorizer : nil,
        security_authorizer: Utils::Tenancy.enforce? ? socket_tenancy_security : nil,
        module_debug_authorizer: debug_authorizer,
      )
    end

    # Helpers
    ###########################################################################

    # Use consistent hashing to determine the location of the module
    def self.locate_module(module_id : String) : URI
      node = RemoteDriver.default_discovery.find?(module_id)
      raise "no core instances registered!" unless node
      node
    end

    # Determine URI for a system module
    def self.locate_module?(sys_id : String, module_name : String, index : Int32) : URI?
      module_id = ::PlaceOS::Driver::Proxy::System.module_id?(sys_id, module_name, index)
      module_id.try &->self.locate_module(String)
    end

    # Create a core client for given module id
    def self.core_for(module_id : String, request_id : String? = nil) : Core::Client
      Core::Client.new(uri: locate_module(module_id), request_id: request_id)
    end

    # Create a core client and yield it to a block
    def self.core_for(module_id : String, request_id : String? = nil, & : Core::Client -> V) forall V
      Core::Client.client(uri: locate_module(module_id), request_id: request_id) do |client|
        yield client
      end
    end
  end
end
