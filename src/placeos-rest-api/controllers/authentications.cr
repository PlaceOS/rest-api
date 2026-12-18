require "./application"

module PlaceOS::Api
  # The single sign-on strategies and their credential fields. Credentials are
  # write only: responses never carry them, and an update only replaces one
  # when it is given a non-blank value.
  AUTH_TYPES = {
    "Ldap"  => [:password],
    "Saml"  => [] of Symbol,
    "OAuth" => [:client_secret],
  }
  {% for auth_type, secrets in AUTH_TYPES %}
    # {{auth_type.id}} single sign-on strategies, how users of a domain authenticate
    class {{auth_type.id}}Authentications < Application
      base "/api/engine/v2/{{auth_type.downcase.id}}_auths/"

      # Scopes
      ###############################################################################################

      before_action :can_read, only: [:index, :show]
      before_action :can_write, only: [:create, :update, :destroy, :remove]

      before_action :check_admin

      # Callbacks
      ###############################################################################################

      @[AC::Route::Filter(:before_action, except: [:index, :create])]
      def find_current_auth(id : String)
        Log.context.set({{auth_type.id.underscore}}_id: id)
        # Find will raise a 404 (not found) if there is an error
        auth = ::PlaceOS::Model::{{auth_type.id}}Authentication.find!(id)
        ensure_authority_reach!(auth.authority_id, "authentication")
        ensure_credential_management!(auth.authority_id)
        @current_auth = auth
      end

      getter! current_auth : ::PlaceOS::Model::{{auth_type.id}}Authentication

      ###############################################################################################

      # returns a list of authentications
      @[AC::Route::GET("/")]
      def index(
        @[AC::Param::Info(description: "return authentications that belong to the provided domain", example: "auth-12345")]
        authority_id : String? = nil,
      ) : Array(::PlaceOS::Model::{{auth_type.id}}Authentication::PublicResponse)
        # PG full-text search (PPT-2644)
        query = scope_authorities(::PlaceOS::Model::{{auth_type.id}}Authentication.all, required: Utils::Tenancy.enforce? ? ::PlaceOS::Model::Permissions::Manage : tenancy_permission)

        if authority = authority_id
          ensure_authority_reach!(authority, "domain")
          query = query.where(authority_id: authority)
        end

        paginate_search(query, ::PlaceOS::Model::{{auth_type.id}}Authentication.table_name).map(&.to_public_struct)
      end

      # returns the details of a particular authentication
      @[AC::Route::GET("/:id")]
      def show : ::PlaceOS::Model::{{auth_type.id}}Authentication::PublicResponse
        current_auth.to_public_struct
      end

      # updates the details of an authentication
      @[AC::Route::PATCH("/:id", body: :auth)]
      @[AC::Route::PUT("/:id", body: :auth)]
      def update(auth : ::PlaceOS::Model::{{auth_type.id}}Authentication) : ::PlaceOS::Model::{{auth_type.id}}Authentication::PublicResponse
        current = current_auth
        owner = current.authority_id
        {% for secret in secrets %}
          # clients don't have the stored value to send back, so blank means unchanged
          auth.{{secret.id}} = current.{{secret.id}} if (auth.@{{secret.id}} || "").blank?
        {% end %}
        current.assign_attributes(auth)
        ensure_authority_reach!(current.authority_id, "authentication")
        ensure_credential_management!(current.authority_id)
        if Utils::Tenancy.enforce? && current.authority_id != owner
          raise Error::ModelValidation.new([Utils::Tenancy::Failure.new(:authority_id, "authentication ownership cannot be changed")])
        end
        raise Error::ModelValidation.new(current.errors) unless current.save
        current.to_public_struct
      end

      # creates a new authentication method
      @[AC::Route::POST("/", body: :auth, status_code: HTTP::Status::CREATED)]
      def create(auth : ::PlaceOS::Model::{{auth_type.id}}Authentication) : ::PlaceOS::Model::{{auth_type.id}}Authentication::PublicResponse
        ensure_authority_reach!(auth.authority_id, "domain")
        ensure_credential_management!(auth.authority_id)
        raise Error::ModelValidation.new(auth.errors) unless auth.save
        auth.to_public_struct
      end

      # removes an authentication method
      @[AC::Route::DELETE("/:id", status_code: HTTP::Status::ACCEPTED)]
      def destroy : Nil
        current_auth.destroy
      end
    end
  {% end %}
end
