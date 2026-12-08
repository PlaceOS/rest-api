require "promise"

require "./application"

module PlaceOS::Api
  # Zones, the hierarchy of places (organisation, region, building, level, area) that systems belong to
  class Zones < Application
    include Utils::CoreHelper
    include Utils::Permissions
    include Utils::GroupPermissions

    base "/api/engine/v2/zones/"

    # Scopes
    ###############################################################################################

    before_action :can_read, only: [:index, :show, :trigger_instances]
    before_action :can_write, only: [:create, :update, :destroy, :remove, :zone_execute]

    # Restrict zone trigger listing to admin/support — `:trigger_instances`
    # (GET /zones/:id/triggers) exposes internal automation/driver state.
    before_action :check_support, only: [:trigger_instances]

    # Response helpers
    ###############################################################################################

    # extend the Zone model for the show function
    class ::PlaceOS::Model::Zone
      @[JSON::Field(key: "trigger_data")]
      property trigger_data_details : Array(::PlaceOS::Model::Trigger)? = nil
      property children_count : Int32? = nil
    end

    ###############################################################################################

    @[AC::Route::Filter(:before_action, except: [:index, :tags, :create, :metadata])]
    def current_zone(id : String)
      Log.context.set(zone_id: id)
      # Find will raise a 404 (not found) if there is an error
      zone = ::PlaceOS::Model::Zone.find!(id)
      ensure_reach!(zone)
      @current_zone = zone
    end

    getter! current_zone : ::PlaceOS::Model::Zone

    @[AC::Route::Filter(:before_action, only: [:zone_execute])]
    def check_zone_execution_permissions
      return check_support unless Utils::Tenancy.enforce?
      # The reach gate already verified an explicit delegated Operate grant.
      return unless tenancy_policy.structural?(current_zone.organisation_id)
      ensure_support_access!([current_zone.id.as(String)], ::PlaceOS::Model::Permissions::Operate)
    end

    @[AC::Route::Filter(:before_action, only: [:update, :create], body: :zone_update)]
    def parse_update_zone(@zone_update : ::PlaceOS::Model::Zone)
    end

    getter! zone_update : ::PlaceOS::Model::Zone

    # Permissions
    ###############################################################################################

    SIGNAGE_SUBSYSTEM = "signage"
    SIGNAGE_TAG       = "signage"

    @[AC::Route::Filter(:before_action, only: [:destroy])]
    def check_delete_permissions
      return if user_support?
      return if has_legacy_access?(current_zone, admin_required: true)
      # "support" subsystem: needs Delete (or Manage) reach on the
      # parent zone — root zones (no parent) stay admin-only.
      parent_id = current_zone.parent_id
      return if parent_id && support_subsystem_grants?([parent_id], verb_permission)
      # "signage" subsystem: Manage on the parent covers signage-tagged
      # zones only.
      return if parent_id && current_zone.tags.includes?(SIGNAGE_TAG) && signage_manages_zone?(parent_id)
      raise Error::Forbidden.new
    end

    @[AC::Route::Filter(:before_action, only: [:update])]
    def check_update_permissions
      return if user_support?

      legacy_ok = has_legacy_access?(current_zone, admin_required: false)
      if legacy_ok && zone_update.parent_id != current_zone.parent_id
        legacy_ok = has_legacy_access?(zone_update, admin_required: false)
      end
      return if legacy_ok

      # Support subsystem: per-zone — needs Update (or Manage) reach on
      # the zone itself. Checked before the signage grant so users who
      # qualify here keep the ability to edit tags.
      return if support_subsystem_grants?([current_zone.id.as(String)], verb_permission)

      # Signage subsystem: any group with signage + Update/Manage allows
      # patching any zone (broad grant — used e.g. to set `playlists`),
      # but tags are off-limits — silently revert any change.
      if has_subsystem_write_grant?(current_user, [SIGNAGE_SUBSYSTEM])
        zone_update.tags = current_zone.tags if zone_update.tags_assigned?
        return
      end

      raise Error::Forbidden.new
    end

    @[AC::Route::Filter(:before_action, only: [:create])]
    def check_create_permissions
      return if user_support?
      return if has_legacy_access?(zone_update, admin_required: false)
      # "support" subsystem: needs Create (or Manage) reach on the
      # intended parent. Root creation stays admin-only.
      parent_id = zone_update.parent_id.presence
      return if parent_id && support_subsystem_grants?([parent_id], verb_permission)
      # "signage" subsystem: Manage on the parent allows creating zones
      # underneath it — they are always signage tagged.
      if parent_id && signage_manages_zone?(parent_id)
        zone_update.tags = zone_update.tags | Set{SIGNAGE_TAG}
        return
      end
      raise Error::Forbidden.new
    end

    def check_access_level(zone : ::PlaceOS::Model::Zone, admin_required : Bool = false)
      raise Error::Forbidden.new unless has_legacy_access?(zone, admin_required: admin_required)
    end

    # True if the legacy zone-based permission scheme (org_zone +
    # current_user.groups) grants the requested level on `zone`.
    private def has_legacy_access?(zone : ::PlaceOS::Model::Zone, admin_required : Bool = false) : Bool
      zone_legacy_access?(zone, admin_required: admin_required)
    end

    # True if the user has a Manage or Update grant in *any* group that
    # carries one of the supplied subsystem codes. Coarse-grained — does
    # not consider a specific zone.
    private def has_subsystem_write_grant?(user : ::PlaceOS::Model::User, subsystems : Array(String)) : Bool
      qualified = group_memberships(user).compact_map { |gid, perms| gid if perms.update? || perms.manage? }
      return false if qualified.empty?
      ::PlaceOS::Model::Group.where(id: qualified).each do |g|
        return true if subsystems.any? { |s| g.subsystems.includes?(s) }
      end
      false
    end

    # True if the "signage" subsystem grants Manage on the given zone
    # (directly or inherited from a GroupZone anchor above it).
    private def signage_manages_zone?(zone_id : String) : Bool
      subsystem_grants_on_zones?([SIGNAGE_SUBSYSTEM], [zone_id], ::PlaceOS::Model::Permissions::Manage)
    end

    ###############################################################################################

    # list the configured zones
    @[AC::Route::GET("/", converters: {tags: ConvertStringArray, parent_id: ConvertStringArray})]
    def index(
      @[AC::Param::Info(description: "only return zones who have this zone as a parent (supports comma-separated list). Use 'root' to get zones with no parent", example: "zone-1234,zone-5678")]
      parent_id : Array(String)? = nil,
      @[AC::Param::Info(description: "return zones with particular tags", example: "building,level")]
      tags : Array(String)? = nil,
      @[AC::Param::Info(description: "filter to zones a group has direct GroupZone anchors on; non-support callers must have Read on the group. Forces include_children_count=true so callers can drill down.")]
      group_id : UUID? = nil,
      @[AC::Param::Info(description: "include children_count for each zone (useful for tree views)", example: "true")]
      include_children_count : Bool = false,
      @[AC::Param::Info(description: "with group_id, include anchor zones and their descendants, excluding denied subtrees", example: "true")]
      descendants : Bool = false,
      @[AC::Param::Info(description: "only rows owned by this organisation (must be within reach)", example: "0192f1c4-7a6b-7c4d-9f3e-1a2b3c4d5e6f")]
      organisation_id : UUID? = nil,
      @[AC::Param::Info(description: "true: only zones configured as a video wall (sign_layout set), false: only zones that are not", example: "true")]
      video_wall : Bool? = nil,
    ) : Array(::PlaceOS::Model::Zone)
      group_zone_ids = nil
      if group_id
        unless user_support?
          perms = group_memberships(current_user)[group_id]? || ::PlaceOS::Model::Permissions::None
          raise Error::Forbidden.new unless perms.read?
        end
        group_zone_ids = ::PlaceOS::Model::GroupZone
          .where(group_id: group_id)
          .to_a
          .map(&.zone_id)
        if group_zone_ids.empty?
          set_collection_headers(0, ::PlaceOS::Model::Zone.table_name)
          return [] of ::PlaceOS::Model::Zone
        end
        # Force tree-friendly response: caller wants the initial set of
        # group anchors plus enough info to drill down.
        include_children_count = true
      end

      # PG full-text search (PPT-2644)
      # normalise an empty list to nil so the authorisation logic below reads
      # the same for `?parent_id=` as for no param at all
      parent_id = nil if parent_id.try(&.empty?)

      query = narrow_organisation(scope_organisations(::PlaceOS::Model::Zone.all), organisation_id)

      if group_id && descendants
        query = query.where("id IN (#{group_descendants_sql})", group_id.to_s)
      elsif group_zone_ids
        query = query.where(id: group_zone_ids)
      end

      # Handle tree view queries
      if parent_id
        # Special case: "root" means zones with no parent
        if parent_id.includes?("root")
          other_parents = parent_id.reject("root")
          if other_parents.empty?
            # Only root zones: parent_id is missing OR equals ""
            query = query.where("(parent_id IS NULL OR parent_id = ?)", "")
          else
            # Mix of root and specific parents (OR logic)
            query = query.where("(parent_id IS NULL OR parent_id = '' OR parent_id = ANY(#{sql_array(other_parents)}))", other_parents)
          end
        else
          # Limit results to the children of these parents (OR logic)
          query = query.where(parent_id: parent_id)
        end
      end

      # Video walls are the zones with a sign_layout
      case video_wall
      in true  then query = query.where("(sign_layout IS NOT NULL AND sign_layout <> '')", [] of ::PgORM::Value)
      in false then query = query.where("(sign_layout IS NULL OR sign_layout = '')", [] of ::PgORM::Value)
      in nil
      end

      # Limit results to zones containing ALL of the passed tags
      if (filter_tags = tags) && !filter_tags.empty?
        query = query.where("tags @> #{sql_array(filter_tags)}", filter_tags)
      elsif group_zone_ids.nil? && parent_id.nil? && !user_support?
        scope = accessible_zones_scope_sql([SIGNAGE_SUBSYSTEM, SUPPORT_SUBSYSTEM], ::PlaceOS::Model::Permissions::Read)
        raise Error::Forbidden.new unless scope
        query = query.where("id IN (SELECT zone_id FROM #{scope} AS v(zone_id))", [] of ::PgORM::Value)
      end

      results = paginate_search(query, ::PlaceOS::Model::Zone.table_name)

      # Add children count if requested
      if include_children_count
        results = add_children_counts(results)
      end

      results
    end

    private def group_descendants_sql : String
      <<-SQL
        WITH RECURSIVE anchors AS (
          SELECT zone_id, deny FROM group_zones WHERE group_id = ?::uuid
        ), denied(zone_id) AS (
          SELECT zone_id FROM anchors WHERE deny
          UNION
          SELECT z.id FROM "zone" z INNER JOIN denied d ON z.parent_id = d.zone_id
        ), reachable(zone_id) AS (
          SELECT zone_id FROM anchors WHERE NOT deny
          UNION
          SELECT z.id FROM "zone" z INNER JOIN reachable r ON z.parent_id = r.zone_id
        )
        SELECT zone_id FROM reachable EXCEPT SELECT zone_id FROM denied
        SQL
    end

    # Helper to add children counts to zones (GROUP BY over parent_id,
    # replacing the Elasticsearch terms aggregation)
    private def add_children_counts(zones : Array(::PlaceOS::Model::Zone))
      return zones if zones.empty?

      zone_ids = zones.map(&.id.as(String))

      count_map = Hash(String, Int32).new(0)
      PgORM::Database.connection do |db|
        db.query_each(
          "SELECT parent_id, COUNT(*)::int FROM zone WHERE parent_id = ANY($1) GROUP BY parent_id",
          args: [zone_ids]
        ) do |rs|
          parent = rs.read(String)
          count_map[parent] = rs.read(Int32)
        end
      end

      zones.each do |zone|
        zone.children_count = count_map[zone.id.as(String)]? || 0
      end

      zones
    end

    # returns unique zone tags
    @[AC::Route::GET("/tags")]
    def tags : Array(String)
      ids = permitted_organisation_ids
      return [] of String if ids && ids.empty?
      unique_tags = PgORM::Database.connection do |db|
        if ids
          db.query_one "select string_agg(distinct tag, ', ' order by tag) as types from ( select unnest(tags) as tag from zone where organisation_id = ANY($1::uuid[]) ) as unnested", args: [ids.to_a.map(&.to_s)], &.read(String)
        else
          db.query_one "select string_agg(distinct tag, ', ' order by tag) as types from ( select unnest(tags) as tag from zone ) as unnested", &.read(String)
        end
      end
      unique_tags.split(',')
    rescue DB::ColumnTypeMismatchError
      # handles case where there are no tagged zones at all
      [] of String
    end

    # return the details of the zone
    @[AC::Route::GET("/:id")]
    def show(
      @[AC::Param::Info(description: "also return any triggers associated with the zone", example: "true")]
      complete : Bool = false,
    ) : ::PlaceOS::Model::Zone
      # Include trigger data in response
      current_zone.trigger_data_details = current_zone.trigger_data if complete
      current_zone
    end

    # update the details of a zone
    @[AC::Route::PATCH("/:id")]
    @[AC::Route::PUT("/:id")]
    def update : ::PlaceOS::Model::Zone
      zone = zone_update
      current = current_zone
      current.assign_attributes(zone)
      if (parent_id = current.parent_id.presence) && current.parent_id_changed?
        parent = ::PlaceOS::Model::Zone.find!(parent_id)
        ensure_reach!(parent)
        raise Error::ModelValidation.new([Utils::Tenancy::Failure.new(:parent_id, "parent belongs to another organisation")], "parent belongs to another organisation") unless parent.organisation_id == current.organisation_id
      end
      raise Error::ModelValidation.new(current.errors) unless current.save
      current
    end

    # add a new zone. A child zone belongs to its parent's organisation; a
    # root zone belongs to the caller's, or to the organisation a cluster
    # admin names.
    @[AC::Route::POST("/", status_code: HTTP::Status::CREATED)]
    def create(
      @[AC::Param::Info(description: "the organisation that owns a new root zone (cluster admins only)", example: "0192f1c4-7a6b-7c4d-9f3e-1a2b3c4d5e6f")]
      organisation_id : UUID? = nil,
    ) : ::PlaceOS::Model::Zone
      zone = zone_update
      zone.organisation_id = if parent_id = zone.parent_id.presence
                               parent = ::PlaceOS::Model::Zone.find!(parent_id)
                               ensure_reach!(parent)
                               parent.organisation_id
                             else
                               organisation_for_new_row(organisation_id)
                             end
      raise Error::ModelValidation.new(zone.errors) unless zone.save
      zone
    end

    # remove a zone and any children zones
    private def validate_zone_deletion!
      ids = [] of String
      PgORM::Database.connection do |db|
        db.query_each(<<-SQL, args: [current_zone.id]) do |row|
          WITH RECURSIVE tree AS (
            SELECT id FROM zone WHERE id = $1
            UNION
            SELECT z.id FROM zone z INNER JOIN tree ON z.parent_id = tree.id
          ) SELECT id FROM tree
          SQL
          ids << row.read(String)
        end
      end
      ::PlaceOS::Model::Zone.find_all(ids).each do |zone|
        ensure_reach!(zone)
        zone.systems.try &.each { |system| ensure_reach!(system) }
        zone.trigger_instances.each do |instance|
          system = instance.control_system || raise Error::NotFound.new("system not found")
          ensure_reach!(system)
        end
        ::PlaceOS::Model::Asset.where("? = ANY(zones) OR zone_id = ?", zone.id, zone.id).each do |asset|
          ensure_authority_reach!(asset.asset_type.try(&.category).try(&.authority_id), "asset")
        end
        ::PlaceOS::Model::PendingMail.where("? = ANY(zones)", zone.id).each { |mail| ensure_authority_reach!(mail.authority_id, "mail") }
      end
    end

    @[AC::Route::DELETE("/:id", status_code: HTTP::Status::ACCEPTED)]
    def destroy : Nil
      zone_id = current_zone.id
      validate_zone_deletion! if Utils::Tenancy.enforce?
      current_zone.destroy
      publish_metadata_change(zone_id.as(String), :destroy_all, {parent_id: zone_id})
    end

    # return metadata associcated with the selected zone
    @[AC::Route::GET("/:id/metadata")]
    def metadata(
      id : String,
      @[AC::Param::Info(description: "only return the metadata key we are interested in", example: "workplace-config")]
      name : String? = nil,
    ) : Hash(String, ::PlaceOS::Model::Metadata::Interface)
      ensure_reach!(::PlaceOS::Model::Zone.find!(id))
      ::PlaceOS::Model::Metadata.build_metadata(id, name)
    end

    private enum ExecStatus
      Success
      Failure
      Missing
    end

    # Return triggers attached to current zone
    @[AC::Route::GET("/:id/triggers")]
    def trigger_instances : Array(::PlaceOS::Model::Trigger)
      triggers = current_zone.trigger_data
      set_collection_headers(triggers.size, ::PlaceOS::Model::Trigger.table_name)
      triggers
    end

    record(
      ZoneExecResponse,
      success : Array(String) = [] of String,
      failure : Array(String) = [] of String,
      module_missing : Array(String) = [] of String
    ) { include JSON::Serializable }

    # Execute a method on a module across all systems in a Zone
    @[AC::Route::POST("/:id/exec/:module_slug/:method", body: :args)]
    def zone_execute(
      args : Array(JSON::Any),
      id : String,
      @[AC::Param::Info(description: "the combined module class and index, index is optional and defaults to 1", example: "Display_2")]
      module_slug : String,
      @[AC::Param::Info(description: "the method to execute on the module", example: "power")]
      method : String,
    ) : ZoneExecResponse
      module_name, index = Driver::Proxy::RemoteDriver.get_parts(module_slug)
      scoped = Utils::Tenancy.enforce?
      owner = current_zone.organisation_id
      clearance = scoped ? tenancy_policy.resource_security(owner) : driver_clearance(user_token)

      results = Promise.map(current_zone.systems) do |system|
        system_id = system.id.as(String)
        Log.context.set(system_id: system_id, module_name: module_name, index: index)
        begin
          # Authorisation belongs to the addressed zone. These checks validate
          # ownership and runtime references, without requiring descendant grants.
          approved = if scoped
                       next {system_id, ExecStatus::Failure} unless owner && system.organisation_id == owner
                       mod = Systems.approved_runtime_module?(system_id, module_name, index)
                       next {system_id, ExecStatus::Missing} unless mod && mod.organisation_id == owner
                       mod
                     end
          edge_id = ->(module_id : String) { ::PlaceOS::Model::Module.find!(module_id).edge_id.as(String) }
          remote_driver = if approved
                            Driver::Proxy::RemoteDriver.new(module_id: approved.id.as(String), sys_id: system_id, module_name: module_name, index: index, &edge_id)
                          else
                            Driver::Proxy::RemoteDriver.new(sys_id: system_id, module_name: module_name, index: index, &edge_id)
                          end

          output, status_code = remote_driver.exec(
            security: clearance,
            function: method,
            args: args,
            request_id: request_id,
            user_id: current_user.id,
          )

          Log.debug { {message: "module exec success", method: method, status_code: status_code, output: output} }

          {system_id, ExecStatus::Success}
        rescue e : Driver::Proxy::RemoteDriver::Error
          handle_execute_error(e, respond: false)
          status = e.error_code.module_not_found? ? ExecStatus::Missing : ExecStatus::Failure
          {system_id, status}
        end
      end.get.not_nil!.to_a.compact

      results.each_with_object(ZoneExecResponse.new) do |(id, status), obj|
        case status
        in ExecStatus::Success then obj.success
        in ExecStatus::Failure then obj.failure
        in ExecStatus::Missing then obj.module_missing
        end << id
      end
    rescue e
      Log.error(exception: e) { {
        message:     "core execute request failed",
        zone_id:     id,
        module_name: module_name,
        index:       index,
        method:      method,
      } }
      raise e
    end
  end
end
