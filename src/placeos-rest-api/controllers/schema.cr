require "./application"

module PlaceOS::Api
  # JSON schemas used to validate metadata and settings
  class Schema < Application
    base "/api/engine/v2/schema/"

    # Scopes
    ###############################################################################################

    before_action :can_read, only: [:index, :show]
    before_action :can_write, only: [:create, :update, :destroy]

    before_action :check_admin, except: [:index, :show]
    before_action :check_cluster_admin, except: [:index, :show]
    before_action :check_support, only: [:index, :show]

    ###############################################################################################

    @[AC::Route::Filter(:before_action, except: [:index, :create])]
    def find_current_schema(id : String)
      Log.context.set(schema_id: id)
      # Find will raise a 404 (not found) if there is an error
      @current_schema = ::PlaceOS::Model::JsonSchema.find!(id)
    end

    getter! current_schema : ::PlaceOS::Model::JsonSchema

    ###############################################################################################

    # return the list of schemas
    # schemas can be used to ensure metadata conforms to the desired state
    @[AC::Route::GET("/")]
    def index : Array(::PlaceOS::Model::JsonSchema)
      # PG full-text search (PPT-2644). The Elasticsearch version had no
      # explicit sort (relevance-score order only); "name, id" keeps the
      # listing deterministic.
      paginate_search(::PlaceOS::Model::JsonSchema.all, ::PlaceOS::Model::JsonSchema.table_name)
    end

    # return the details of a schema
    @[AC::Route::GET("/:id")]
    def show : ::PlaceOS::Model::JsonSchema
      current_schema
    end

    # update a schema details
    @[AC::Route::PATCH("/:id", body: :schema)]
    @[AC::Route::PUT("/:id", body: :schema)]
    def update(schema : ::PlaceOS::Model::JsonSchema) : ::PlaceOS::Model::JsonSchema
      current = current_schema
      current.assign_attributes(schema)
      raise Error::ModelValidation.new(current.errors) unless current.save
      current
    end

    # add a new schema
    @[AC::Route::POST("/", body: :schema, status_code: HTTP::Status::CREATED)]
    def create(schema : ::PlaceOS::Model::JsonSchema) : ::PlaceOS::Model::JsonSchema
      raise Error::ModelValidation.new(schema.errors) unless schema.save
      schema
    end

    # remove a schema
    @[AC::Route::DELETE("/:id", status_code: HTTP::Status::ACCEPTED)]
    def destroy : Nil
      current_schema.destroy
    end
  end
end
