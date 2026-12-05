require "base64"
require "json"

module PlaceOS::Api
  struct ImagePayload
    include JSON::Serializable

    MAX_BYTES      = 5 * 1024 * 1024
    JPEG_SIGNATURE = Bytes[0xff, 0xd8, 0xff]
    PNG_SIGNATURE  = Bytes[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]

    getter type : String = "image"

    @[JSON::Field(key: "mimeType")]
    getter mime_type : String
    getter data : String

    def initialize(@mime_type : String, bytes : Bytes)
      @data = Base64.strict_encode(bytes)
    end

    def self.mime_type(bytes : Bytes) : String?
      return "image/jpeg" if bytes.size >= JPEG_SIGNATURE.size && bytes[0, JPEG_SIGNATURE.size] == JPEG_SIGNATURE
      return "image/png" if bytes.size >= PNG_SIGNATURE.size && bytes[0, PNG_SIGNATURE.size] == PNG_SIGNATURE
      return "image/gif" if bytes.size >= 6 && bytes[0, 6].in?("GIF87a".to_slice, "GIF89a".to_slice)
      return "image/webp" if bytes.size >= 12 && bytes[0, 4] == "RIFF".to_slice && bytes[8, 4] == "WEBP".to_slice
    end
  end
end
