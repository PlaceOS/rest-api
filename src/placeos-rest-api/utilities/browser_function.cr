require "http/client"
require "json"

module PlaceOS::Api
  # Runs JavaScript in the headless browser using the browserless function API
  # (`POST /chromium/function`, ghcr.io/browserless/chromium).
  #
  # The code is an ES module: `export default async ({ page, context }) => {...}`.
  # Returning an object responds with it as JSON.
  #
  # browserless runs the code inside a browser page served from its own origin,
  # so `fetch` to another site fails CORS. Chrome is launched with web security
  # disabled so scripts can call vendor APIs directly.
  module BrowserFunction
    Log = ::Log.for(self)

    TIMEOUT   = (ENV["BROWSER_FUNCTION_TIMEOUT"]? || "20").to_i.seconds
    MAX_BYTES = 1024 * 1024

    LAUNCH = {args: ["--disable-web-security"]}.to_json

    def self.request_body(code : String, context) : String
      {code: code, context: context}.to_json
    end

    def self.run(code : String, context) : JSON::Any
      params = URI::Params{
        "timeout" => TIMEOUT.total_milliseconds.to_i.to_s,
        "launch"  => LAUNCH,
      }
      headers = HTTP::Headers{"Content-Type" => "application/json", "Accept" => "application/json"}
      # a header rather than `?token=`: keeps the shared secret out of access logs
      if token = BROWSER_TOKEN
        headers["Authorization"] = "Bearer #{token}"
      end

      client = HTTP::Client.new(BROWSER_URI)
      client.connect_timeout = 5.seconds
      # the browser enforces TIMEOUT itself, allow time for the reply
      client.read_timeout = TIMEOUT + 5.seconds
      begin
        client.post("/chromium/function?#{params}", headers: headers, body: request_body(code, context)) do |response|
          buffer = IO::Memory.new
          copied = IO.copy(response.body_io, buffer, MAX_BYTES + 1)
          raise Error::BadGateway.new("script returned more than 1 MiB") if copied > MAX_BYTES
          body = buffer.to_s

          unless response.success?
            Log.warn { {message: "browser function failed", status: response.status_code, error: body[0, 512]} }
            case response.status_code
            when 400 then raise Error::BadGateway.new("script failed: #{script_error(body)}")
            when 408 then raise Error::GatewayTimeout.new("script did not finish in time")
            when 429 then raise Error::BadGateway.new("browser is busy, try again shortly")
            else          raise Error::BadGateway.new("browser failed to run the script (#{response.status_code})")
            end
          end

          begin
            JSON.parse(body)
          rescue JSON::ParseException
            raise Error::BadGateway.new("script must return an object")
          end
        end
      rescue error : IO::TimeoutError
        raise Error::GatewayTimeout.new("browser did not respond in time")
      rescue error : Socket::Error
        Log.error(exception: error) { "browser unreachable at #{BROWSER_URI}" }
        raise Error::BadGateway.new("browser unavailable")
      ensure
        client.close
      end
    end

    # browserless replies `{"error": "message"}` when the code throws
    private def self.script_error(body : String) : String
      message = JSON.parse(body)["error"]?.try(&.as_s?) rescue nil
      (message || body).strip[0, 256]
    end
  end
end
