require "mime"
require "upload-signer"
require "placeos-models/storage"
require "placeos-models/upload"
require "xml"
require "./application"

module PlaceOS::Api
  @[AC::MCP(hide: true)]
  class Uploads < Application
    include Utils::Permissions
    include Utils::GroupPermissions

    base "/api/engine/v2/uploads"

    before_action :can_read, only: [:fetch_image]

    @[AC::Route::Filter(:before_action, except: [:index, :get_link, :download_proxy_file_contents, :download_simple_route, :fetch_image, :edit, :update, :finished, :destroy])]
    def check_authority
      unless @authority = resource_authority
        Log.warn { {message: "authority not found", action: "authorize!", host: request.hostname} }
        raise Error::Unauthorized.new "authority not found"
      end
    end

    @[AC::Route::Filter(:before_action, only: [:get_link, :download_proxy_file_contents, :download_simple_route, :fetch_image, :edit, :update, :finished, :destroy])]
    def get_upload(
      @[AC::Param::Info(description: "upload id of the upload", example: "uploads-XXX")]
      id : String,
    )
      if key = route_params["api_key"]?
        key = Base64.decode_string(key).strip rescue key
        request.headers["X-API-Key"] = key
        authorize!
        set_user_id
      end
      # id can be base64 encoded for simple downloads
      id = id.starts_with?("uploads-") ? id : Base64.decode_string(id).strip rescue id
      unless @current_upload = ::PlaceOS::Model::Upload.find?(id)
        Log.warn { {message: "Invalid upload id. Unable to find matching upload entry", upload_id: id, authority: current_authority.try(&.id), user: current_user.id} }
        raise Error::NotFound.new("Invalid upload id: #{id}")
      end
      ensure_upload_reach!(current_upload)
      @authority = if Utils::Tenancy.enforce?
                     authority_for_resource!(upload_authority_id(current_upload), "upload")
                   else
                     current_authority
                   end
    end

    @[AC::Route::Filter(:before_action)]
    def check_upload_scope
      return unless Utils::Tenancy.enforce?
      if action_name.in?({:create, :screenshot, :edit, :update, :finished, :destroy})
        can_write
      else
        can_read
      end
    end

    @[AC::Route::Filter(:before_action, except: [:index])]
    def get_storage
      unless @storage = begin
               if upload = @current_upload
                 upload.storage
               else
                 ::PlaceOS::Model::Storage.storage_or_default(authority.id)
               end
             rescue ex
               Log.error(exception: ex) { {message: ex.message || "Authority storage configuration not found", authority_id: authority.id} }
               raise Error::NotFound.new(ex.message || "Authority storage configuration not found")
             end
      end
      @signer = UploadSigner.signer(UploadSigner::StorageType.from_value(storage.storage_type.value), storage.access_key, storage.decrypt_secret, storage.region, endpoint: storage.endpoint)
    end

    getter! authority : ::PlaceOS::Model::Authority?
    getter! storage : ::PlaceOS::Model::Storage?
    getter! signer : UploadSigner::Storage?
    getter! current_upload : ::PlaceOS::Model::Upload?

    # Mutations on an existing upload: the owner may always proceed; otherwise
    # a support/admin user, or a "support" subsystem user with the verb's bit
    # on the org zone, may manage it. (`create` is always self-owned.)
    @[AC::Route::Filter(:before_action, only: [:edit, :update, :finished, :destroy])]
    def confirm_upload_access
      required = request.method.upcase == "DELETE" ? ::PlaceOS::Model::Permissions::Delete : ::PlaceOS::Model::Permissions::Update
      ensure_upload_reach!(current_upload, required: required)
      return if current_upload.uploaded_by == current_user.id
      ensure_support_access!([support_org_zone_id].compact, required)
    end

    # allow A–Z a–z 0–9 and .!#$%&'*+-/=?^_`{|}~@
    TAG_ALLOW_REGEX = /^[A-Za-z0-9.!#$%&'*+\-\/=?\^_`{|}~@]+$/

    # returns the list of uploads for current domain authority
    @[AC::Route::GET("/", converters: {tags: ConvertStringArray})]
    def index(
      @[AC::Param::Info(description: "filters results to returns ones where file_name contains this search string", example: "my-file")]
      file_search : String? = nil,
      @[AC::Param::Info(description: "the maximum number of results to return", example: "10000")]
      limit : Int32 = 100,
      @[AC::Param::Info(description: "the starting offset of the result set. Used to implement pagination")]
      offset : Int32 = 0,
      @[AC::Param::Info(description: "return uploads with particular tags", example: "staff,email")]
      tags : Array(String)? = nil,
      @[AC::Param::Info(description: "storage id to list uploads from (defaults to authority's default storage)", example: "storage-XXX")]
      storage_id : String? = nil,
    ) : Array(::PlaceOS::Model::Upload)
      # validate each incoming tag
      if tags
        tags.each do |tag|
          unless tag.match(TAG_ALLOW_REGEX)
            raise ArgumentError.new("Invalid tag (only letters, digits and .!#$%&'*+-/=?^_`{|}~@ allowed): #{tag}")
          end
        end
      end

      # Resolve every selected authority's default before pagination, including shared providers.
      table_name = ::PlaceOS::Model::Upload.table_name
      authority_ids = resource_authority_ids
      if authority_ids.empty?
        set_collection_headers(0, table_name)
        return [] of ::PlaceOS::Model::Upload
      end
      storages = if storage_id
                   found = ::PlaceOS::Model::Storage.find?(storage_id) || raise Error::NotFound.new("Storage not found: #{storage_id}")
                   if found.authority_id && !authority_ids.includes?(found.authority_id)
                     raise Error::NotFound.new("Storage not found: #{storage_id}") if Utils::Tenancy.enforce?
                     raise Error::Forbidden.new("Storage does not belong to this authority")
                   end
                   [found]
                 else
                   authority_ids.map { |id| ::PlaceOS::Model::Storage.storage_or_default(id) }.uniq!(&.id)
                 end
      params = [] of String | Int32
      storage_placeholders = storages.map do |entry|
        params << entry.id.as(String)
        "$#{params.size}"
      end
      conditions = ["u.storage_id IN (#{storage_placeholders.join(", ")})"]

      # 2a. Optional filename search
      if file_search
        idx = params.size + 1
        conditions << "u.file_name LIKE $#{idx}"
        params << "%#{file_search}%"
      end

      # 2b. Optional tags filter: require array to contain all provided tags
      if tags && !tags.empty?
        idx = params.size + 1
        conditions << "u.tags @> $#{idx}::text[]"
        # safe Postgres array literal—no injections since tags contain only allowed chars
        pg_array_literal = "{" + tags.join(",") + "}"
        params << pg_array_literal
      end

      if Utils::Tenancy.enforce?
        owner_placeholders = authority_ids.map do |id|
          params << id
          "$#{params.size}"
        end
        conditions << "COALESCE(u.object_options->>'authority_id', (SELECT authority_id FROM storages WHERE id = u.storage_id), (SELECT authority_id FROM \"user\" WHERE id = u.uploaded_by)) IN (#{owner_placeholders.join(", ")})"
      end
      where_clause = "WHERE " + conditions.join(" AND ")

      # 3. Compute placeholder numbers for LIMIT/OFFSET
      limit_idx = params.size + 1
      offset_idx = params.size + 2

      # 4. Assemble full SQL (with CTE for total_count)
      sql = <<-SQL
      WITH total AS (
        SELECT COUNT(u.*) AS total_count
        FROM "#{table_name}" u
        #{where_clause}
      )
        SELECT u.*, t.total_count FROM "#{table_name}" u
        CROSS JOIN total t
        #{where_clause}
        LIMIT $#{limit_idx} OFFSET $#{offset_idx};
      SQL

      # 5. Append limit and offset params
      params << limit
      params << offset

      # 6. Execute
      uploads = ::PlaceOS::Model::Upload.find_all_by_sql(sql, args: params)
      return uploads if uploads.empty?

      total_rec = uploads.first.extra_attributes["total_count"].as(Int64)
      range_end = offset + (limit >= total_rec ? total_rec : limit) - 1
      response.headers["X-Total-Count"] = total_rec.to_s
      response.headers["Content-Range"] = "items #{offset}-#{range_end}/#{total_rec}"

      if range_end + 1 < total_rec
        query_params["offset"] = limit.to_s
        query_params["limit"] = limit.to_s
        response.headers["Link"] = %(<#{base_route}?#{query_params}>; rel="next")
      end

      uploads
    end

    # check the storage provider for a new file upload
    @[AC::Route::GET("/new")]
    def storage_name(
      @[AC::Param::Info(description: "Name of file which will be uploaded to cloud storage", example: "test.jpeg")]
      file_name : String,
      @[AC::Param::Info(description: "Size of file which will be uploaded to cloud storage", example: "1234")]
      file_size : Int64,
      @[AC::Param::Info(description: "Mime-Type of file which will be uploaded to cloud storage", example: "image/jpeg")]
      file_mime : String?,
    ) : NamedTuple(residence: String)
      allowed?(file_name, file_name)
      {residence: signer.name}
    end

    record UploadInfo, file_name : String, file_size : String | Int64, file_id : String, file_mime : String? = nil,
      file_path : String? = nil, permissions : ::PlaceOS::Model::Upload::Permissions = ::PlaceOS::Model::Upload::Permissions::None,
      public : Bool = true, expires : Int32 = 5, tags : Array(String) = [] of String, cache_etag : String? = nil,
      cache_modified : Time? = nil do
      include JSON::Serializable

      def expires
        @expires * 60
      end

      def file_size
        @file_size.to_i64
      end

      def file_mime : String
        @file_mime || MIME.from_filename?(file_name) || "binary/octet-stream"
      end

      def user_mime : String?
        @file_mime
      end
    end

    # initiate a new upload
    @[AC::Route::POST("/", body: :info)]
    def create(info : UploadInfo) : NamedTuple(
      type: Symbol,
      signature: NamedTuple(verb: String, url: String, headers: Hash(String, String)),
      part_list: Array(Int32),
      part_data: Hash(String, JSON::Any),
      upload_id: String | Nil,
      residence: String) | NamedTuple(
      type: Symbol,
      signature: NamedTuple(verb: String, url: String, headers: Hash(String, String)),
      upload_id: String | Nil,
      residence: String)
      user_id = current_user.id
      user_email = current_user.email
      file_name = sanitize_filename(info.file_name)

      existing = on_primary do
        query = ::PlaceOS::Model::Upload.where(uploaded_by: user_id, file_name: file_name, file_size: info.file_size, file_md5: info.file_id)
        if Utils::Tenancy.enforce?
          query = query.where(storage_id: storage.id)
          query = query.where("COALESCE(object_options->>'authority_id', (SELECT authority_id FROM storages WHERE id = uploads.storage_id), (SELECT authority_id FROM \"user\" WHERE id = uploads.uploaded_by)) = ?", authority.id.as(String))
        end
        query.first?
      end
      if upload = existing
        ensure_upload_reach!(upload)
        visibility = upload.public ? :public : :private
        resp = if (resumable_id = upload.resumable_id) && upload.resumable
                 s3 = signer.get_parts(storage.bucket_name, upload.object_key, upload.file_size, resumable_id, get_headers(upload))
                 {type: :parts, signature: s3, part_list: upload.part_list, part_data: upload.part_data}
               else
                 s3 = signer.sign_upload(storage.bucket_name, upload.object_key, upload.file_size, upload.file_md5, info.file_mime,
                   visibility, info.expires, get_headers(upload))
                 {type: (signer.multipart? ? :chunked_upload : :direct_upload), signature: s3}
               end

        resp.merge({upload_id: upload.id, residence: signer.name})
      else
        allowed?(info.file_name, info.user_mime)

        object_key = get_object_key(file_name)
        object_options = default_object_options(info.file_mime, info.public)
        visibility = info.public ? :public : :private
        s3 = signer.sign_upload(storage.bucket_name, object_key, info.file_size, info.file_id, info.file_mime, visibility, info.expires, get_default_headers(info.file_mime, info.public))

        upload = ::PlaceOS::Model::Upload.create!(uploaded_by: user_id, uploaded_email: user_email, file_name: file_name, file_size: info.file_size, file_md5: info.file_id,
          file_path: info.file_path, storage_id: storage.id, permissions: info.permissions,
          object_key: object_key, object_options: object_options, public: info.public,
          resumable: signer.multipart?, tags: info.tags, cache_etag: info.cache_etag,
          cache_modified: info.cache_modified)

        {type: (signer.multipart? ? :chunked_upload : :direct_upload), signature: s3, upload_id: upload.id, residence: signer.name}
      end
    end

    SCREENSHOT_TAG = "screenshot"

    record ScreenshotInfo, url : String, width : Int32 = 1920, height : Int32 = 1080, scale : Float64 = 1.0,
      format : Screenshot::Format = Screenshot::Format::Png, full_page : Bool = false,
      settle : Int32 = Screenshot::DEFAULT_SETTLE_MS, file_name : String? = nil, public : Bool = false,
      tags : Array(String) = [] of String do
      include JSON::Serializable
    end

    # render a web page in a headless browser and store the image as an upload.
    #
    # waits for the network to go (almost) idle, web fonts to load and a frame
    # to paint, then a further `settle` milliseconds for animations.
    # Only `https` pages are rendered and any plain `http` load they attempt is
    # blocked, which keeps the browser away from internal services.
    @[AC::Route::POST("/screenshot", body: :info, status_code: HTTP::Status::CREATED)]
    def screenshot(info : ScreenshotInfo) : ::PlaceOS::Model::Upload
      uri = URI.parse(info.url)
      unless uri.scheme.try(&.downcase) == "https" && uri.host.presence
        raise AC::Route::Param::ValueError.new("must be an absolute https URL", "url")
      end
      {
        {"width", info.width, 1, Screenshot::MAX_WIDTH},
        {"height", info.height, 1, Screenshot::MAX_HEIGHT},
        {"settle", info.settle, 0, Screenshot::MAX_SETTLE_MS},
      }.each do |(name, value, min, max)|
        raise AC::Route::Param::ValueError.new("must be between #{min} and #{max}", name) unless min <= value <= max
      end
      unless Screenshot::MIN_SCALE <= info.scale <= Screenshot::MAX_SCALE
        raise AC::Route::Param::ValueError.new("must be between #{Screenshot::MIN_SCALE} and #{Screenshot::MAX_SCALE}", "scale")
      end
      info.tags.each do |tag|
        unless tag.match(TAG_ALLOW_REGEX)
          raise AC::Route::Param::ValueError.new("Invalid tag (only letters, digits and .!#$%&'*+-/=?^_`{|}~@ allowed): #{tag}", "tags")
        end
      end

      format = info.format
      file_name = sanitize_filename(info.file_name.presence || "screenshot-#{uri.host}-#{info.width}x#{info.height}.#{format.extension}")
      allowed?(file_name, format.mime)

      image = Screenshot.capture(uri, info.width, info.height, info.scale, format, info.full_page, info.settle)

      ObjectStore.put(
        image,
        format.mime,
        storage,
        current_user,
        file_name: file_name,
        object_key: get_object_key(file_name),
        public: info.public,
        tags: (info.tags + [SCREENSHOT_TAG]).uniq,
        authority_id: authority.id,
      )
    end

    protected def generate_temp_url(expiry : Int32 = TEMP_LINK_DEFAULT_MINUTES)
      max_expiry = TEMP_LINK_MAX_MINUTES
      expiry = expiry > max_expiry ? max_expiry : expiry
      unless storage = current_upload.storage
        Log.warn { {message: "upload object associated storage not found", upload_id: current_upload.id, authority: authority.id, user: current_user.id} }
        raise Error::NotFound.new("Upload missing associated storage")
      end

      unless current_upload.public
        case current_upload.permissions
        when .admin?   then check_admin
        when .support? then check_support
        end
      end

      us = UploadSigner.signer(UploadSigner::StorageType.from_value(storage.storage_type.value), storage.access_key, storage.decrypt_secret, storage.region, endpoint: storage.endpoint)
      us.get_object(storage.bucket_name, current_upload.object_key, expiry * 60)
    end

    # obtain a temporary link to a private resource
    @[AC::Route::GET("/:id/url")]
    def get_link(
      @[AC::Param::Info(description: "Link expiry period in minutes.", example: "60")]
      expiry : Int32 = TEMP_LINK_DEFAULT_MINUTES,
    )
      object_url = generate_temp_url(expiry)
      redirect_to object_url, status: :see_other
    end

    # proxy the data from the remote server
    #
    # this should not be used typically, it's only useful for dumb devices and firewall rules
    @[AC::Route::GET("/:id/download")]
    def download_proxy_file_contents
      object_url = generate_temp_url
      @__render_called__ = true

      HTTP::Client.get(object_url) do |upstream_response|
        # Set the response status code
        response.status_code = upstream_response.status_code

        # Copy headers from the upstream response, excluding 'Transfer-Encoding'
        upstream_response.headers.each do |key, value|
          response.headers[key] = value unless key.downcase == "transfer-encoding"
        end

        # Stream the response body directly to the client
        if body_io = upstream_response.body_io?
          IO.copy(body_io, response)
        else
          response.print upstream_response.body
        end
      end
    end

    # Fetches a JPEG, PNG, GIF or WebP by upload ID, up to 5 MiB, for image inspection.
    # Uses the caller's upload access and returns the image directly to MCP clients.
    @[AC::MCP(hide: false, behaviour: :read_only)]
    @[AC::Route::GET("/:id/image")]
    def fetch_image : ImagePayload?
      # Global storage can hold uploads from several authorities.
      owner = if Utils::Tenancy.enforce?
                upload_authority_id(current_upload)
              else
                storage.authority_id || current_upload.user.try(&.authority_id)
              end
      raise Error::NotFound.new("upload not found") unless owner == authority.id

      bytes = read_image_bytes(generate_temp_url)
      mime_type = ImagePayload.mime_type(bytes)
      raise Error::NotAcceptable.new("upload must be a JPEG, PNG, GIF or WebP image") unless mime_type

      respond_with_image(bytes, mime_type)
    end

    private def read_image_bytes(url : String) : Bytes
      uri = URI.parse(url)
      HTTP::Client.new(uri) do |client|
        client.connect_timeout = 5.seconds
        client.read_timeout = 10.seconds
        client.get(uri.request_target) do |upstream|
          raise Error::NotFound.new("uploaded file not found in storage") if upstream.status.not_found?
          raise Error::BadGateway.new("storage returned HTTP #{upstream.status_code}") unless upstream.success?

          buffer = IO::Memory.new
          copied = IO.copy(upstream.body_io, buffer, ImagePayload::MAX_BYTES + 1)
          raise Error::NotAcceptable.new("uploaded image is larger than 5 MiB") if copied > ImagePayload::MAX_BYTES
          buffer.to_slice
        end
      end
    rescue IO::TimeoutError
      raise Error::GatewayTimeout.new("storage did not respond in time")
    rescue IO::Error | OpenSSL::Error | URI::Error | ArgumentError
      raise Error::BadGateway.new("storage unavailable")
    end

    # skip authentication for the lookup
    skip_action :authorize!, only: :download_simple_route
    skip_action :set_user_id, only: :download_simple_route

    # a traditional looking route for downloading files
    #
    # the API key route param can be Base64 encoded.
    @[AC::Route::GET("/:id/download/:api_key/:inline/*:file_name")]
    def download_simple_route(api_key : String, inline : Bool, file_name : String = "file")
      # decode the API key
      api_key = Base64.decode_string(api_key).strip rescue api_key

      # check api key
      request.headers["X-API-Key"] = api_key
      authorize!
      set_user_id

      response.headers["Content-Disposition"] = %(attachment; filename="#{file_name}") if inline
      download_proxy_file_contents
    end

    # obtain a signed request for each chunk of the file being uploaded.
    #
    # once all parts are uploaded, you can obtain the final commit request by passing `?part=finish`
    # file_id is required except for the final finish request
    @[AC::Route::GET("/:id/edit")]
    def edit(
      @[AC::Param::Info(description: "file part which will be uploaded to cloud storage", example: "part1")]
      part : String,
      @[AC::Param::Info(description: "MD5 of the part which will be uploaded to cloud storage", example: "pxdXsOVpn6+SAcvZoZQphQ==")]
      file_id : String?,
    ) : NamedTuple(
      type: Symbol,
      signature: NamedTuple(verb: String, url: String, headers: Hash(String, String)),
      upload_id: String | Nil, body: String | Nil)
      if (resumable_id = current_upload.resumable_id) && current_upload.resumable
        if part.strip == "finish"
          s3 = signer.commit_file(storage.bucket_name, current_upload.object_key, resumable_id, get_headers(current_upload))
          finish_body = nil
          if storage.storage_type.azure?
            if part_data = current_upload.part_data.try(&.transform_keys(&.to_i))
              part_data = part_data.transform_values { |val| PartInfo.from_json(val.to_json) }

              block_ids = [] of String
              parts = part_data.keys.sort!
              parts.each do |ppart|
                block_ids << part_data[ppart].azure_block_id
              end
              finish_body = block_list_xml(block_ids)
            else
              raise AC::Route::Param::ValueError.new("missing part_data information. Required for AzureStorage")
            end
          end
          {type: :finish, signature: s3, upload_id: current_upload.id, body: finish_body}
        else
          unless md5 = file_id
            raise AC::Route::Param::ValueError.new("Missing MD5 hash of file part", "file_id", "required except for the `finish` part")
          end
          part = Base64.strict_encode(part.rjust(6, '0')) if storage.storage_type.azure?
          s3 = signer.set_part(storage.bucket_name, current_upload.object_key, current_upload.file_size, md5, part, resumable_id, get_headers(current_upload))
          {type: :part_upload, signature: s3, upload_id: current_upload.id, body: nil}
        end
      else
        raise AC::Route::Param::ValueError.new("upload is not resumable, no part available")
      end
    end

    record PartInfo, md5 : String, part : Int32 do
      include JSON::Serializable

      def azure_block_id
        Base64.strict_encode(part.to_s.rjust(6, '0'))
      end
    end

    record UpdateInfo, resumable_id : String?, part_data : Array(PartInfo)?, part_list : Array(Int32)? do
      include JSON::Serializable
    end

    # save your resumable upload progress and grab the next signed request
    @[AC::Route::PATCH("/:id", body: info)]
    def update(
      @[AC::Param::Info(description: "the next file part which we need a signed URL for", example: "part2")]
      part : String?,
      @[AC::Param::Info(description: "MD5 of the next part", example: "pxdXsOVpn6+SAcvZoZQphQ==")]
      file_id : String?,
      info : UpdateInfo,
    ) : NamedTuple(
      type: Symbol,
      signature: NamedTuple(verb: String, url: String, headers: Hash(String, String)),
      upload_id: String | Nil, body: String | Nil) | NamedTuple(ok: Bool)
      raise AC::Route::Param::ValueError.new("upload is not resumable") unless current_upload.resumable

      if part_list = info.part_list
        current_upload.part_list = part_list
        if pdata = info.part_data
          pdata.each do |p|
            current_upload.part_data[p.part.to_s] = JSON.parse(p.to_json)
          end
          current_upload.part_data_changed
        end
      end

      current_upload.resumable_id = info.resumable_id if info.resumable_id
      current_upload.save!

      # returns the signed URL for the next part if params are provided
      if part && file_id
        edit(part, file_id)
      else
        edit("finish", nil)
      end
    end

    # mark an upload as complete
    @[AC::Route::PUT("/:id")]
    def finished : NamedTuple(ok: Bool)
      current_upload.update!(upload_complete: true)
      {ok: true}
    end

    # delete an uploaded file
    @[AC::Route::DELETE("/:id", status_code: HTTP::Status::ACCEPTED)]
    def destroy(
      @[AC::Param::Info(description: "upload id of the upload", example: "uploads-XXX")]
      id : String,
    ) : Nil
      signer.delete_file(storage.bucket_name, current_upload.object_key, current_upload.resumable_id)
      current_upload.destroy
    end

    private def sanitize_filename(filename)
      filename = filename.gsub(/^.*(\\|\/)/, "") # get only the filename (just in case)
      filename = filename.gsub(/[^\w\.\-]/, '_') # replace all non alphanumeric or periods with underscore
      filename
    end

    private def get_headers(upload)
      if h = upload.object_options["headers"]?.try &.as_h?
        h.transform_values(&.as_s)
      else
        {} of String => String
      end
    end

    private def get_object_key(filename)
      ObjectStore.object_key(Utils::Tenancy.enforce? ? authority.domain : request.hostname, filename)
    end

    private def default_object_options(file_mime, public)
      options = if mime = file_mime
                  {
                    "permissions" => JSON::Any.new(public ? "public" : "private"),
                    "headers"     => JSON::Any.new({
                      "Content-Type" => JSON::Any.new(mime),
                    }),
                  }
                else
                  {"permissions" => JSON::Any.new(public ? "public" : "private")}
                end
      options[Utils::ResourceAuthority::UPLOAD_AUTHORITY_KEY] = JSON::Any.new(authority.id.as(String)) if Utils::Tenancy.enforce?
      options
    end

    private def get_default_headers(mime, public)
      opts = default_object_options(mime, public)
      if h = opts["headers"]?.try &.as_h?
        h.transform_values(&.as_s)
      else
        {} of String => String
      end
    end

    def allowed?(file_name, file_mime)
      if !Model::Upload.safe_filename?(file_name)
        raise AC::Route::Param::ValueError.new(
          "filename contains unsupported characters or words",
          "file_name"
        )
      end

      begin
        storage.check_file_ext(File.extname(file_name))
      rescue error : ::PlaceOS::Model::Error
        raise AC::Route::Param::ValueError.new(
          error.message,
          "file_name",
          storage.ext_filter.join(",")
        )
      end

      if mime = file_mime
        begin
          storage.check_file_mime(mime)
        rescue error : ::PlaceOS::Model::Error
          raise AC::Route::Param::ValueError.new(
            error.message,
            "file_mime",
            storage.mime_filter.join(",")
          )
        end
      end
    end

    private def block_list_xml(block_ids)
      XML.build(encoding: "UTF-8") do |xml|
        xml.element("BlockList") do
          block_ids.each do |tag|
            xml.element("Latest") { xml.text(tag) }
          end
        end
      end
    end
  end
end
