require "test_helper"

# Connections to and from Diaberry use hybrid post-quantum key exchange without
# anyone configuring it, so nothing would notice if an older Thruster or an
# older OpenSSL took it away (SPEC §6.2). The first test reads the one thing
# every machine can: the Go that built the Thruster in the bundle, which is the
# same binary the image ships. The others do real TLS 1.3 handshakes, which need
# an OpenSSL that can speak the group itself; a CI runner's may be older, and
# then they say so and skip. `docker.yml` runs the same check inside the image
# that ships, where it cannot skip.
class Diaberry::PostQuantumTlsTest < ActiveSupport::TestCase
  PQ = Diaberry::PostQuantumTls

  def skip_without_the_group
    skip "this machine's #{OpenSSL::OPENSSL_LIBRARY_VERSION} cannot speak #{PQ::GROUP} (OpenSSL 3.5 can); docker.yml checks the built image" unless PQ.openssl_offers?
  end

  test "the Thruster in the bundle was built with a Go that offers the group by default" do
    build = PQ.thruster_build!
    assert_match(/\Ago\d+\.\d+/, build.version)
  end

  test "Ruby's OpenSSL completes a handshake with a server that offers only the group" do
    skip_without_the_group
    assert_match PQ::GROUP, PQ.outbound
  end

  test "that check fails when the client cannot speak the group" do
    skip_without_the_group
    error = assert_raises(PQ::Lost) { PQ.outbound(client_groups: "X25519") }
    assert_match "lost on the way out", error.message
  end

  test "Thruster completes a handshake that offers only the group, and still takes the classical ones" do
    skip_without_the_group
    assert_match PQ::GROUP, PQ.inbound
  end

  test "that check fails when Thruster has the group switched off" do
    skip_without_the_group
    error = assert_raises(PQ::Lost) { PQ.inbound(thruster_env: { "GODEBUG" => "tlsmlkem=0" }) }
    assert_match "lost on the way in", error.message
  end
end
