require "../helper"

module PlaceOS::Api
  describe "BuildMonitor" do
    describe "GET /" do
      it "forbids regular users from reading build errors" do
        headers = Spec::Authentication.headers(sys_admin: false, support: false)
        result = client.get("#{BuildMonitor.base_route}monitor?state=error", headers: headers)
        result.status_code.should eq 403
      end

      it "allows support users to monitor builds" do
        path = "#{BuildMonitor.base_route}monitor"
        result = client.get(path, headers: Spec::Authentication.headers(sys_admin: false, support: true))
        result.status_code.should eq 200
      end
      it "responds to cancel job" do
        path = "#{BuildMonitor.base_route}cancel/uknown_job"
        result = client.get(path, headers: Spec::Authentication.headers)
        result.status_code.should eq 404
      end
    end
  end
end
