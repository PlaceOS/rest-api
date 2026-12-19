require "action-controller"
require "placeos-models"
require "uuid"

require "../error"
require "../utilities/*"

module PlaceOS::Api
  alias RemoteDriver = ::PlaceOS::Driver::Proxy::RemoteDriver

  abstract class Application < ActionController::Base
    macro inherited
      Log = ::PlaceOS::Api::Log.for(self)
    end

    # Customise the request body parser
    add_parser("application/json") do |klass, body_io|
      json = body_io.gets_to_end
      object = klass.from_json(json)

      # TODO:: try to improve this double parsing
      if object.is_a?(::PlaceOS::Model::ModelBase)
        object = object.class.new
        # we clear the changes information so we can track what was assigned from the JSON
        object.clear_changes_information
        object.assign_attributes_from_json(json)
      end

      object
    end

    # Helpers for controller responses
    include Utils::Responders

    # Helpers for determining picking off user from JWT, authorization
    include Utils::CurrentUser

    # Helpers for defining scope checks on controller actions
    include Utils::Scopes

    # Helpers for organisation reach (PPT-526 multi-tenancy)
    include Utils::Tenancy
    include Utils::ResourceAuthority
    include Utils::HistoryScope

    # for converting comma seperated lists
    # i.e. `"id-1,id-2,id-3"`, or a JSON array `["id-1","id-2"]`
    struct ConvertStringArray
      def convert(raw : String)
        # MCP tool calls send array arguments as JSON
        list = (Array(String).from_json(raw) rescue nil) if raw.lstrip.starts_with?('[')
        (list || raw.split(',')).map!(&.strip).reject(&.empty?).uniq!
      end
    end

    def set_collection_headers(size : Int32, content_type : String)
      response.headers["X-Total-Count"] = size.to_s
      response.headers["Content-Range"] = "#{content_type} 0-#{size - 1}/#{size}"
    end

    # Runs the supplied read against the primary database, bypassing any read
    # replica. Use this for the existence check of a find-or-create, or a
    # read-modify-write of the same field: a lagging replica may not yet see a
    # row (or value) written by a recent/concurrent request, which would cause a
    # duplicate insert or a lost update. Pinning the gating read to the primary
    # keeps the behaviour identical to a single-database deployment.
    def on_primary(&)
      PgORM::Database.with_connection { yield }
    end

    # SQL-based pagination for models that aren't Elasticsearch-indexed.
    # Accepts any PgORM relation (`Model.where(...)` etc.) and returns
    # the requested page. Sets `X-Total-Count`, `Content-Range`, and
    # `Link` response headers so clients can paginate uniformly.
    def paginate_sql(
      query,
      type : String,
      limit : Int32 = 100,
      offset : Int32 = 0,
      route : String = base_route,
    )
      # ORDER BY must not reach the aggregate — Postgres rejects
      # non-aggregated order columns in a COUNT query
      total = query.unscope(:order).count.to_i32
      results = query.offset(offset).limit(limit).to_a

      range_end = offset + results.size
      response.headers["X-Total-Count"] = total.to_s
      response.headers["Content-Range"] = "#{type} #{offset}-#{range_end}/#{total}"

      if range_end < total
        # NOTE: previously `range_end + 1`, which silently skipped one row per
        # page for clients following the Link header's offset
        query_params["offset"] = range_end.to_s
        query_params["limit"] = limit.to_s
        response.headers["Link"] = %(<#{route}?#{query_params}>; rel="next")
      end

      results
    end

    # The `q` param of the current request as a safe tsquery string, or nil
    # when no text filter applies (empty / "*" / nothing searchable).
    # See `Utils::TextSearch`.
    def search_tsquery : String?
      Utils::TextSearch.tsquery(search_params["q"]?.as?(String))
    end

    # `limit`/`offset` with the caps the Elasticsearch layer used to enforce
    # (Neuroplastic::Query), hardened to never raise on unexpected values
    def search_limit : Int32
      (search_params["limit"]?.as?(String).try(&.to_i?) || 100).clamp(0, 10_000)
    end

    def search_offset : Int32
      (search_params["offset"]?.as?(String).try(&.to_i?) || 0).clamp(0, 1_000_000)
    end

    # Splices an array into raw SQL as "ARRAY[?, ?, ...]::text[]".
    # pg-orm's raw `where(sql, args)` binds each element of an Enumerable as a
    # separate parameter, so a Crystal array cannot be passed as one bound
    # array value — spell out a placeholder per element instead.
    def sql_array(list : Array) : String
      "ARRAY[#{list.join(", ") { "?" }}]::text[]"
    end

    # Standard paginated index route body (PPT-2644, replacing Elasticsearch):
    # applies the `q` param against the model's generated `search_vector`
    # column, orders deterministically and emits the pagination headers.
    # Routes with parent-child search or bespoke text handling apply
    # `search_tsquery` themselves and call `paginate_sql` directly.
    def paginate_search(
      query,
      type : String,
      route : String = base_route,
      order : String = "name, id",
    )
      if tsq = search_tsquery
        query = query.where("search_vector @@ to_tsquery('simple', ?)", tsq)
      end
      paginate_sql(query.order(order), type, limit: search_limit, offset: search_offset, route: route)
    end

    getter! search_params : Hash(String, String | Array(String))

    @[AC::Route::Filter(:before_action, only: [:index], converters: {fields: ConvertStringArray})]
    def build_search_params(
      @[AC::Param::Info(name: "q", description: "filters results by the given text: a record matches when any word matches its searchable fields as a whole word, and the last word also matches as a prefix (search as you type)")]
      query : String = "*",
      @[AC::Param::Info(description: "the maximum number of results to return", example: "10000")]
      limit : UInt32 = 100_u32,
      @[AC::Param::Info(description: "the starting offset of the result set, used to implement pagination")]
      offset : UInt32 = 0_u32,
      @[AC::Param::Info(description: "deprecated, ignored — pagination follows the `Link` header's offset")]
      ref : String? = nil,
      @[AC::Param::Info(description: "deprecated, ignored — search covers the resource's indexed fields")]
      fields : Array(String) = [] of String,
    )
      search_params = {
        "q"      => query,
        "limit"  => limit.to_s,
        "offset" => offset.to_s,
        "fields" => fields,
      }
      search_params["ref"] = ref.not_nil! if ref.presence
      @search_params = search_params
    end

    # Callbacks
    ###########################################################################

    # All routes are authenticated
    # NOTE:: we don't need these to use strong params
    before_action :authorize!

    # Simplifies determining user's requests in server-side logs
    before_action :set_user_id

    @[AC::Route::Filter(:before_action)]
    def resolve_organisation_context(
      @[AC::Param::Info(description: "organisation selected for this REST request; all roles default to the authenticated domain owner when omitted", example: "0192f1c4-7a6b-7c4d-9f3e-1a2b3c4d5e6f")]
      organisation_id : UUID? = nil,
      @[AC::Param::Info(description: "target domain when an organisation has multiple domains", example: "auth-12345")]
      authority_id : String? = nil,
    )
      prepare_organisation_selection(organisation_id, authority_id)
    end

    def set_user_id
      Log.context.set(user_id: user_token.id)
    end

    getter request_id : String { UUID.random.to_s }

    # This makes it simple to match client requests with server side logs.
    # When building microservices, this ID should be propagated to upstream services.
    @[AC::Route::Filter(:before_action)]
    def set_request_id
      if request.headers.has_key?("X-Request-ID") && @request_id.nil?
        @request_id = request.headers["X-Request-ID"]
      end

      Log.context.set(
        client_ip: client_ip,
        request_id: request_id
      )

      response.headers["X-Request-ID"] = request_id
    end

    # Attributes model changes made during the request in their change
    # history. The metadata is only built when a change is recorded, after
    # the request has been authenticated.
    @[AC::Route::Filter(:around_action)]
    def with_history_metadata(&)
      provider = ::PlaceOS::Model::History::MetadataProvider.new { history_metadata(request, @current_user) }
      ::PlaceOS::Model::History.with_metadata(provider) { yield }
    end

    # Who made a change and from where, see `PlaceOS::Model::History::Metadata`
    def history_metadata(request : HTTP::Request, current_user : ::PlaceOS::Model::User?) : ::PlaceOS::Model::History::Metadata
      headers = request.headers
      metadata = ::PlaceOS::Model::History::Metadata.new(
        api_key_id: api_key.try(&.id),
        api_key_name: api_key.try(&.name),
        app_id: history_header(headers, "X-App-Id"),
        app_name: history_header(headers, "X-App-Name"),
        app_date: history_header(headers, "X-App-Date"),
        app_build: history_header(headers, "X-App-Build"),
        user_agent: history_header(headers, "User-Agent"),
        ip: client_ip,
        request_id: request_id,
      )
      current_user ? metadata.with_user(current_user) : metadata
    end

    # Client supplied header, limited in length as it is stored with each change
    private def history_header(headers : HTTP::Headers, name : String) : String?
      headers[name]?.presence.try(&.[0, 256])
    end

    ###########################################################################
    # Error Handlers
    ###########################################################################

    struct CommonError
      include JSON::Serializable

      getter error : String?
      getter backtrace : Array(String)?

      def initialize(error, backtrace = true)
        @error = error.message
        @backtrace = backtrace ? error.backtrace : nil
      end
    end

    record OrganisationSelectionError, error : String, code : String do
      include JSON::Serializable
      include YAML::Serializable
    end

    @[AC::Route::Exception(Error::OrganisationSelection, status_code: HTTP::Status::BAD_REQUEST)]
    def invalid_organisation_selection(error) : OrganisationSelectionError
      OrganisationSelectionError.new(error.message || "invalid organisation selection", error.code)
    end

    # CONFLICT if there is a version clash
    @[AC::Route::Exception(Error::Conflict, status_code: HTTP::Status::CONFLICT)]
    def resource_conflict(error) : CommonError
      Log.debug { error.message }
      CommonError.new(error, false)
    end

    # 401 if no bearer token
    @[AC::Route::Exception(Error::Unauthorized, status_code: HTTP::Status::UNAUTHORIZED)]
    def resource_requires_authentication(error) : CommonError
      Log.debug { error.message }
      CommonError.new(error, false)
    end

    # 401 if reCAPTCHA verification fails
    @[AC::Route::Exception(Error::RecaptchaFailed, status_code: HTTP::Status::UNAUTHORIZED)]
    def recaptcha_failed(error) : CommonError
      Log.debug { error.message }
      CommonError.new(error, false)
    end

    # 503 if guest access is not configured (e.g. JWT_SECRET absent)
    @[AC::Route::Exception(Error::GuestAccessDisabled, status_code: HTTP::Status::SERVICE_UNAVAILABLE)]
    def guest_access_disabled(error) : CommonError
      Log.debug { error.message }
      CommonError.new(error, false)
    end

    # 403 if user role invalid for a route
    @[AC::Route::Exception(Error::Forbidden, status_code: HTTP::Status::FORBIDDEN)]
    def resource_access_forbidden(error) : Nil
      Log.debug { error.inspect_with_backtrace }
    end

    # 400 if the request asks for something that is never allowed
    @[AC::Route::Exception(Error::BadRequest, status_code: HTTP::Status::BAD_REQUEST)]
    def bad_request(error) : CommonError
      Log.debug { error.message }
      CommonError.new(error, false)
    end

    # 404 if resource not present
    @[AC::Route::Exception(Error::NotFound, status_code: HTTP::Status::NOT_FOUND)]
    @[AC::Route::Exception(PgORM::Error::RecordNotFound, status_code: HTTP::Status::NOT_FOUND)]
    def resource_not_found(error) : CommonError
      Log.debug(exception: error) { error.message }
      CommonError.new(error, false)
    end

    # Signage AI image generation and map AI editing. `kind` lets a client
    # branch without matching on message text.
    struct ImageGenError
      include JSON::Serializable
      include YAML::Serializable

      getter error : String
      getter kind : String

      def initialize(@error, @kind)
      end
    end

    @[AC::Route::Exception(Error::ImageGen::Quota, status_code: HTTP::Status::TOO_MANY_REQUESTS)]
    @[AC::Route::Exception(Error::ImageGen::Moderated, status_code: HTTP::Status::UNPROCESSABLE_ENTITY)]
    @[AC::Route::Exception(Error::ImageGen::Busy, status_code: HTTP::Status::SERVICE_UNAVAILABLE)]
    @[AC::Route::Exception(Error::ImageGen::NotConfigured, status_code: HTTP::Status::SERVICE_UNAVAILABLE)]
    @[AC::Route::Exception(Error::ImageGen::Vendor, status_code: HTTP::Status::BAD_GATEWAY)]
    @[AC::Route::Exception(Error::ImageGen::InvalidResponse, status_code: HTTP::Status::BAD_GATEWAY)]
    @[AC::Route::Exception(Error::ImageGen::Timeout, status_code: HTTP::Status::GATEWAY_TIMEOUT)]
    @[AC::Route::Exception(Error::ImageGen::Permission, status_code: HTTP::Status::FORBIDDEN)]
    def image_generation_failed(error) : ImageGenError
      Log.debug(exception: error) { error.message }
      ImageGenError.new(error.message || "image generation failed", error.kind)
    end

    @[AC::Route::Exception(Error::BadGateway, status_code: HTTP::Status::BAD_GATEWAY)]
    @[AC::Route::Exception(Error::GatewayTimeout, status_code: HTTP::Status::GATEWAY_TIMEOUT)]
    def upstream_failed(error) : CommonError
      Log.warn(exception: error) { error.message }
      CommonError.new(error, false)
    end

    # 406 when a request cannot be satisfied (e.g. no approvers available)
    @[AC::Route::Exception(Error::NotAcceptable, status_code: HTTP::Status::NOT_ACCEPTABLE)]
    def resource_not_acceptable(error) : CommonError
      Log.debug(exception: error) { error.message }
      CommonError.new(error, false)
    end

    # 408 if resource timed out
    @[AC::Route::Exception(IO::TimeoutError, status_code: HTTP::Status::REQUEST_TIMEOUT)]
    def resource_timeout(error) : CommonError
      Log.debug(exception: error) { error.message }
      CommonError.new(error, false)
    end

    # when a client request fails validation
    @[AC::Route::Exception(JSON::ParseException, status_code: HTTP::Status::BAD_REQUEST)]
    @[AC::Route::Exception(JSON::SerializableError, status_code: HTTP::Status::BAD_REQUEST)]
    @[AC::Route::Exception(PgORM::Error::RecordInvalid, status_code: HTTP::Status::UNPROCESSABLE_ENTITY)]
    def validation_failed(error) : CommonError
      Log.debug(exception: error) { error.message }
      CommonError.new(error, !Api.production?)
    end

    # ========================
    # Model Validation Errors
    # ========================

    struct ValidationError
      include JSON::Serializable
      include YAML::Serializable

      getter error : String
      getter failures : Array(NamedTuple(field: Symbol, reason: String))

      def initialize(@error, @failures)
      end
    end

    # handles model validation errors
    @[AC::Route::Exception(Error::ModelValidation, status_code: HTTP::Status::UNPROCESSABLE_ENTITY)]
    def model_validation(error) : ValidationError
      ValidationError.new error.message.not_nil!, error.failures
    end

    # ========================
    # Action Controller Errors
    # ========================

    # Provides details on available data formats
    struct ContentError
      include JSON::Serializable
      include YAML::Serializable

      getter error : String
      getter accepts : Array(String)? = nil

      def initialize(@error, @accepts = nil)
      end
    end

    # covers no acceptable response format and not an acceptable post format
    @[AC::Route::Exception(AC::Route::NotAcceptable, status_code: HTTP::Status::NOT_ACCEPTABLE)]
    @[AC::Route::Exception(AC::Route::UnsupportedMediaType, status_code: HTTP::Status::UNSUPPORTED_MEDIA_TYPE)]
    def bad_media_type(error) : ContentError
      ContentError.new error: error.message.not_nil!, accepts: error.accepts
    end

    # Provides details on which parameter is missing or invalid
    struct ParameterError
      include JSON::Serializable
      include YAML::Serializable

      getter error : String
      getter parameter : String? = nil
      getter restriction : String? = nil

      def initialize(@error, @parameter = nil, @restriction = nil)
      end
    end

    # handles paramater missing or a bad paramater value / format
    @[AC::Route::Exception(AC::Route::Param::MissingError, status_code: HTTP::Status::UNPROCESSABLE_ENTITY)]
    @[AC::Route::Exception(AC::Route::Param::ValueError, status_code: HTTP::Status::BAD_REQUEST)]
    def invalid_param(error) : ParameterError
      ParameterError.new error: error.message.not_nil!, parameter: error.parameter, restriction: error.restriction
    end
  end
end
