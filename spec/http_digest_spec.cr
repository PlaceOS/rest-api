require "./helper"

module PlaceOS::Api
  describe HttpDigest do
    it "matches the RFC 2617 MD5 example" do
      challenge = HttpDigest.parse_challenge(%(Digest realm="testrealm@host.com", qop="auth,auth-int", nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41")).not_nil!
      header = HttpDigest.authorization(challenge, "GET", "/dir/index.html", "Mufasa", "Circle Of Life", cnonce: "0a4f113b")

      header.should start_with "Digest "
      header.should contain %(response="6629fae49393a05397450978507c4ef1")
      header.should contain %(username="Mufasa")
      header.should contain "qop=auth,"
      header.should contain "nc=00000001"
      header.should contain %(opaque="5ccc069c403ebaf9f0171e9517f40e41")
    end

    it "matches the RFC 7616 SHA-256 and MD5 examples" do
      params = %(realm="http-auth@example.org", qop="auth, auth-int", nonce="7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v", opaque="FQhe/qaU925kfnzjCev0ciny7QMkPqMAFRtzCUYo5tdS")
      cnonce = "f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ"

      sha = HttpDigest.parse_challenge("Digest #{params}, algorithm=SHA-256").not_nil!
      HttpDigest.authorization(sha, "GET", "/dir/index.html", "Mufasa", "Circle of Life", cnonce: cnonce)
        .should contain %(response="753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1")

      md5 = HttpDigest.parse_challenge("Digest #{params}, algorithm=MD5").not_nil!
      HttpDigest.authorization(md5, "GET", "/dir/index.html", "Mufasa", "Circle of Life", cnonce: cnonce)
        .should contain %(response="8ca523f5e9506fed4657c9700eebdbec")
    end

    it "answers challenges without qop (RFC 2069)" do
      challenge = HttpDigest.parse_challenge(%(Digest realm="cam", nonce="abc")).not_nil!
      header = HttpDigest.authorization(challenge, "GET", "/snap", "u", "p")
      ha1 = Digest::MD5.hexdigest("u:cam:p")
      ha2 = Digest::MD5.hexdigest("GET:/snap")
      header.should contain %(response="#{Digest::MD5.hexdigest("#{ha1}:abc:#{ha2}")}")
      header.should_not contain "qop="
    end

    it "picks the first supported digest challenge" do
      headers = HTTP::Headers.new
      headers.add("WWW-Authenticate", %(Basic realm="cam"))
      headers.add("WWW-Authenticate", %(Digest realm="cam", nonce="n1", algorithm=SHA-512-256))
      headers.add("WWW-Authenticate", %(Digest realm="cam", nonce="n2", qop="auth-int"))
      headers.add("WWW-Authenticate", %(Digest realm="cam", nonce="n3", qop="auth", algorithm=SHA-256))
      HttpDigest.challenge(headers).try(&.["nonce"]).should eq "n3"

      HttpDigest.challenge(HTTP::Headers{"WWW-Authenticate" => %(Basic realm="cam")}).should be_nil
      HttpDigest.parse_challenge(%(Digest realm="cam")).should be_nil
    end
  end
end
