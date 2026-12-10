require "placeos-models/device_proxy"

require "./application"
require "../utilities/device_proxy_request"

module PlaceOS::Api
  # Device proxy definitions: how to authenticate against an AV/IoT device or
  # vendor API, addressed by a slug that is unique within the domain. Used by
  # `/api/engine/v2/proxy/device/:slug/...` and `/api/engine/v2/proxy/image/:slug/...`
  #
  # sys_admin writes, support reads. Responses never carry the secrets, only
  # their keys, so every route renders `as_json` rather than the row.
  class DeviceProxies < Application
    base "/api/engine/v2/device_proxies/"

    # Scopes
    ###############################################################################################

    before_action :can_read, only: [:index, :show]
    before_action :can_write, only: [:create, :update, :destroy]

    before_action :check_admin, only: [:create, :update, :destroy]
    before_action :check_support, only: [:index, :show]

    ###############################################################################################

    @[AC::Route::Filter(:before_action, except: [:index, :create])]
    def find_current_device_proxy(id : UUID)
      Log.context.set(device_proxy_id: id.to_s)
      row = ::PlaceOS::Model::DeviceProxy.find!(id)

      # the admin flag on a JWT is per domain: another domain's proxies don't exist
      authority_for_resource!(row.authority_id, "device proxy") if Utils::Tenancy.enforce?
      raise Error::NotFound.new("device proxy not found") unless row.authority_id == resource_authority.try(&.id)

      @current_device_proxy = row
    end

    getter! current_device_proxy : ::PlaceOS::Model::DeviceProxy

    # What a client may send. `secrets` is a JSON object whose keys depend on the
    # auth type: replaced when present, kept when left out. Send an empty
    # `script` to remove it.
    struct DeviceProxyParams
      include JSON::Serializable

      getter slug : String? = nil
      getter name : String? = nil
      getter description : String? = nil
      getter auth_type : String? = nil
      getter secrets : JSON::Any? = nil
      getter script : String? = nil
      getter verify_tls : Bool? = nil
    end

    alias DeviceProxyJSON = NamedTuple(
      id: String?,
      authority_id: String,
      slug: String,
      name: String,
      description: String,
      auth_type: String,
      secret_keys: Array(String),
      script: String?,
      verify_tls: Bool,
      created_at: Int64,
      updated_at: Int64)

    # list the device proxies of this domain
    @[AC::Route::GET("/")]
    def index : Array(DeviceProxyJSON)
      rows = scope_resource_authorities(::PlaceOS::Model::DeviceProxy.all).order(slug: :asc).to_a
      set_collection_headers(rows.size, ::PlaceOS::Model::DeviceProxy.table_name)
      rows.map(&.as_json)
    end

    # show a device proxy
    @[AC::Route::GET("/:id")]
    def show : DeviceProxyJSON
      current_device_proxy.as_json
    end

    # add a device proxy to this domain
    @[AC::Route::POST("/", body: :params, status_code: HTTP::Status::CREATED)]
    def create(params : DeviceProxyParams) : DeviceProxyJSON
      row = ::PlaceOS::Model::DeviceProxy.new
      # the caller's own domain, whatever the body says
      row.authority_id = resource_authority!.id.as(String)
      row.slug = params.slug || ""
      row.name = params.name || ""
      apply(row, params)

      raise Error::ModelValidation.new(row.errors) unless row.save
      row.as_json
    end

    # update a device proxy, fields left out are kept
    @[AC::Route::PATCH("/:id", body: :params)]
    @[AC::Route::PUT("/:id", body: :params)]
    def update(params : DeviceProxyParams) : DeviceProxyJSON
      row = current_device_proxy
      params.slug.try { |slug| row.slug = slug }
      params.name.try { |name| row.name = name }
      apply(row, params)

      raise Error::ModelValidation.new(row.errors) unless row.save
      # a changed script or secrets must not be answered from the cache
      DeviceProxyRequest.clear_cache(row)
      row.as_json
    end

    # remove a device proxy
    @[AC::Route::DELETE("/:id", status_code: HTTP::Status::ACCEPTED)]
    def destroy : Nil
      current_device_proxy.destroy
      DeviceProxyRequest.clear_cache(current_device_proxy)
    end

    private def apply(row : ::PlaceOS::Model::DeviceProxy, params : DeviceProxyParams) : Nil
      params.description.try { |description| row.description = description }
      params.verify_tls.try { |verify| row.verify_tls = verify }
      params.script.try { |script| row.script = script.presence }

      if auth_type = params.auth_type
        parsed = ::PlaceOS::Model::DeviceProxy::AuthType.parse?(auth_type)
        raise Error::ModelValidation.new([Error::Field.new(:auth_type, "must be one of #{::PlaceOS::Model::DeviceProxy::AuthType.names.map(&.underscore).join(", ")}")]) unless parsed
        row.auth_type = parsed
      end

      if secrets = params.secrets
        hash = secrets.as_h? || raise Error::ModelValidation.new([Error::Field.new(:secrets, "must be a JSON object")])
        row.secrets_json = hash
      end
    end
  end
end
