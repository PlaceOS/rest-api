require "../helper"

module PlaceOS::Api
  describe "Uploads#fetch_image", tags: "upload_image" do
    object_store = /amazonaws\.com/
    path = ->(upload : Model::Upload) { "#{Uploads.base_route}/#{upload.id}/image" }
    create_storage = ->(authority_id : String?) {
      Model::Generator.storage(bucket: "upload-image-#{random_name}", authority_id: authority_id).save!
    }
    create_upload = ->(uploader : Model::User, storage : Model::Storage, permissions : Model::Upload::Permissions) {
      Model::Generator.upload(uploader: uploader, storage_id: storage.id, file_name: "snapshot.png", object_key: "snapshot.png", permissions: permissions).save!
    }

    before_each do
      WebMock.allow_net_connect = false
    end

    {
      "image/jpeg" => HttpMocks::TINY_JPEG,
      "image/png"  => "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
      "image/gif"  => "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7",
      "image/webp" => "UklGRh4AAABXRUJQVlA4TBEAAAAvAAAAAAfQ//73v/+BiOh/AAA=",
    }.each do |mime_type, encoded|
      it "returns #{mime_type} based on the bytes from signed storage" do
        user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
        headers["Cookie"] = "session=local"
        storage = create_storage.call(user.authority_id)
        upload = create_upload.call(user, storage, Model::Upload::Permissions::None)
        upstream = WebMock.stub(:get, object_store).to_return do |request|
          request.path.should eq "/#{storage.bucket_name}/#{upload.object_key}"
          request.query_params["X-Amz-Signature"]?.should_not be_nil
          request.headers["Authorization"]?.should be_nil
          request.headers["Cookie"]?.should be_nil
          HTTP::Client::Response.new(200, headers: HTTP::Headers{"Content-Type" => "application/octet-stream"}, body_io: IO::Memory.new(Base64.decode(encoded)))
        end

        response = client.get(path.call(upload), headers: headers)

        response.status_code.should eq 200
        response.headers["Cache-Control"].should eq "no-store"
        JSON.parse(response.body).should eq JSON.parse({type: "image", mimeType: mime_type, data: encoded}.to_json)
        upstream.calls.should eq 1
      end
    end

    it "allows same-authority uploads in shared storage and respects private upload permissions" do
      user, headers = Spec::Authentication.authentication(sys_admin: false, support: false)
      storage = create_storage.call(nil)
      upload = create_upload.call(user, storage, Model::Upload::Permissions::Admin)
      upstream = WebMock.stub(:get, object_store).to_return do
        HTTP::Client::Response.new(200, body_io: IO::Memory.new(Base64.decode(HttpMocks::TINY_JPEG)))
      end

      client.get(path.call(upload), headers: headers).status_code.should eq 403
      upstream.calls.should eq 0

      upload.update!(public: true)
      client.get(path.call(upload), headers: headers).status_code.should eq 200
      upstream.calls.should eq 1
    end

    it "does not fetch uploads in another authority's storage or shared uploads owned by another authority" do
      _, headers = Spec::Authentication.authentication
      other = Model::Generator.authority
      other.domain = "uploads-#{random_name}.example.com"
      other.save!
      uploader = Model::Generator.user(other).save!
      upstream = WebMock.stub(:get, object_store)

      [other.id, nil].each do |authority_id|
        upload = create_upload.call(uploader, create_storage.call(authority_id), Model::Upload::Permissions::None)
        upload.update!(public: true)

        client.get(path.call(upload), headers: headers).status_code.should eq 404
      end
      upstream.calls.should eq 0
    end

    it "requires authentication and returns 404 for an unknown upload" do
      _, headers = Spec::Authentication.authentication
      missing = "#{Uploads.base_route}/uploads-does-not-exist/image"
      upstream = WebMock.stub(:get, object_store)

      client.get(missing).status_code.should eq 401
      client.get(missing, headers: headers).status_code.should eq 404
      upstream.calls.should eq 0
    end

    it "rejects PDF content even if storage declares it as a PNG" do
      user, headers = Spec::Authentication.authentication
      upload = create_upload.call(user, create_storage.call(user.authority_id), Model::Upload::Permissions::None)
      WebMock.stub(:get, object_store).to_return(IO::Memory.new("%PDF-1.7"), headers: {"Content-Type" => "image/png"})

      response = client.get(path.call(upload), headers: headers)

      response.status_code.should eq 406
      response.body.should contain "JPEG"
    end

    it "rejects oversized payloads even when storage does not provide a Content-Length" do
      user, headers = Spec::Authentication.authentication
      upload = create_upload.call(user, create_storage.call(user.authority_id), Model::Upload::Permissions::None)
      oversized = Bytes.new(5 * 1024 * 1024 + 1)
      oversized[0, 3].copy_from(Bytes[0xff, 0xd8, 0xff])
      WebMock.stub(:get, object_store).to_return(IO::Memory.new(oversized))

      client.get(path.call(upload), headers: headers).status_code.should eq 406
    end

    it "returns a gateway error when storage fails" do
      user, headers = Spec::Authentication.authentication
      upload = create_upload.call(user, create_storage.call(user.authority_id), Model::Upload::Permissions::None)
      WebMock.stub(:get, object_store).to_return(status: 500, body: "private storage error")

      response = client.get(path.call(upload), headers: headers)

      response.status_code.should eq 502
      response.body.should_not contain "private storage error"
    end

    it "returns a gateway timeout when storage does not respond in time" do
      user, headers = Spec::Authentication.authentication
      upload = create_upload.call(user, create_storage.call(user.authority_id), Model::Upload::Permissions::None)
      WebMock.stub(:get, object_store).to_return { raise IO::TimeoutError.new("storage read timed out") }

      client.get(path.call(upload), headers: headers).status_code.should eq 504
    end
  end
end
