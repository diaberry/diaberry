require "openssl"
require "socket"
require "timeout"
require "tmpdir"

module Diaberry
  # Does this install still offer hybrid post-quantum key exchange, on both of
  # the doors that carry a person's data (SPEC §6.2)? Nothing in the app asks for
  # it: Go has offered `X25519MLKEM768` by default since 1.24, which is what
  # Thruster answers a browser or an uploader with, and OpenSSL since 3.5, which
  # is what Net::HTTP calls Nightscout with. So nothing would notice an older
  # pinned Thruster or a base image with an older OpenSSL. This does, by doing
  # the handshake rather than reading a version number: a version says what was
  # built, not what a connection does.
  #
  # `bin/check-pq-tls` runs it, and `docker.yml` runs that inside the image that
  # is about to ship. Classical key exchange stays on purpose: the same run
  # insists that X25519 and P-256 still work, because an older phone or an
  # AndroidAPS on an older Android would otherwise stop uploading.
  module PostQuantumTls
    GROUP = "X25519MLKEM768"
    CLASSICAL = %w[ X25519 prime256v1 ].freeze
    # The first Go release that offers GROUP by default. (1.23 offered an
    # earlier draft of it under another name, which nothing speaks any more.)
    FIRST_GO = [ 1, 24 ].freeze
    # Never resolved and never reached: the handshake names it, and it is the
    # only name Thruster is told to answer to.
    HOST = "pq-check.test"

    # The message says what was lost, for whoever reads a red CI step.
    class Lost < StandardError; end

    Build = Struct.new(:binary, :version, :default_godebug)

    HANDSHAKE_ERRORS = [ OpenSSL::SSL::SSLError, SystemCallError, IOError, Timeout::Error ].freeze
    GO_BUILDINFO_MAGIC = "\xFF Go buildinf:".b.freeze

    class << self
      # Prints one line per door and answers whether both held.
      def report(out = $stdout)
        { "calls out (Ruby, OpenSSL)" => :outbound, "served in (Thruster)" => :inbound }.map do |door, check|
          out.puts "ok    #{door}: #{public_send(check)}"
          true
        rescue Lost => e
          out.puts "FAIL  #{door}: #{e.message}"
          false
        end.all?
      end

      # This machine's OpenSSL can speak GROUP at all. A test uses it to know
      # whether a handshake is possible here, not whether one should be.
      def openssl_offers?
        restrict_groups(OpenSSL::SSL::SSLContext.new, GROUP)
        true
      rescue OpenSSL::SSL::SSLError
        false
      end

      # The way out: a Ruby client, as Net::HTTP builds one, against a Ruby server
      # that will speak GROUP and nothing else. `client_groups` exists so that a
      # test can prove the check fails when the client cannot.
      def outbound(client_groups: nil)
        library = OpenSSL::OPENSSL_LIBRARY_VERSION
        unless openssl_offers?
          raise Lost, "Post-quantum key exchange is lost on the way out. Ruby's #{library} does not know #{GROUP} at all; " \
                      "OpenSSL 3.5 or newer does. Diaberry's calls to the person's Nightscout would still work, with classical key exchange only. " \
                      "Look at the Debian that the Dockerfile's ruby base image is built on."
        end

        key = OpenSSL::PKey::RSA.new(2048)
        context = OpenSSL::SSL::SSLContext.new
        context.cert = self_signed(key)
        context.key = key
        context.min_version = OpenSSL::SSL::TLS1_3_VERSION
        restrict_groups(context, GROUP)
        listener = TCPServer.new("127.0.0.1", 0)
        server = OpenSSL::SSL::SSLServer.new(listener, context)
        # A server that refuses the handshake says so to the client, which is
        # the side that reports it.
        accepting = Thread.new do
          server.accept.close
        rescue OpenSSL::SSL::SSLError, SystemCallError
          nil
        end
        begin
          group = handshake(listener.addr[1], groups: client_groups)
          "#{library} negotiated #{group} with a server that would speak nothing else."
        rescue *HANDSHAKE_ERRORS => e
          raise Lost, "Post-quantum key exchange is lost on the way out. Ruby's #{library} could not complete a TLS 1.3 handshake " \
                      "with a server that offers only #{GROUP} (#{e.message}). Diaberry's calls to the person's Nightscout would still work, " \
                      "with classical key exchange only; what is sent today could be read later by a quantum computer."
        ensure
          accepting.kill
          server.close
        end
      end

      # The way in: Thruster itself, started on a throwaway certificate that is
      # already in the cache it keeps its real ones in, so that it never asks an
      # ACME server for anything. `thruster_env` is for a test to switch GROUP
      # off in it and see this fail.
      def inbound(thruster_env: {})
        build = thruster_build
        unless openssl_offers?
          thruster_build!
          return "#{build.version} is new enough to offer #{GROUP} by default, but no handshake could be made: this Ruby's OpenSSL cannot offer it " \
                 "itself, so only the Go version was read. That is the weaker check."
        end

        Dir.mktmpdir("diaberry-pq-tls") do |dir|
          seed_certificates(dir)
          http, https, upstream = Array.new(3) { free_port }
          log = File.join(dir, "thruster.log")
          env = { "TLS_DOMAIN" => HOST, "STORAGE_PATH" => dir, "ACME_DIRECTORY" => "http://127.0.0.1:1/directory",
                  "HTTP_PORT" => http.to_s, "HTTPS_PORT" => https.to_s, "TARGET_PORT" => upstream.to_s }.merge(thruster_env)
          pid = Process.spawn(env, build.binary, "sleep", "120", in: File::NULL, out: log, err: log, pgroup: true)
          begin
            wait_for_listener(https, pid, log)
            begin
              group = handshake(https, groups: GROUP)
            rescue *HANDSHAKE_ERRORS => e
              raise Lost, "Post-quantum key exchange is lost on the way in. Thruster (#{build.version}) would not complete a TLS 1.3 handshake " \
                          "that offers only #{GROUP} (#{e.message}). A public install would still serve people, with classical key exchange only; " \
                          "what is sent today could be read later by a quantum computer. Thruster needs Go #{FIRST_GO.join(".")} or newer " \
                          "with nothing switching `tlsmlkem` off.#{tail(log)}"
            end
            CLASSICAL.each do |classical|
              handshake(https, groups: classical)
            rescue *HANDSHAKE_ERRORS => e
              raise Lost, "Classical key exchange is lost on the way in. Thruster (#{build.version}) would not complete a handshake that offers " \
                          "only #{classical} (#{e.message}). Older phones and AID apps, AndroidAPS on an older Android above all, could no longer upload. " \
                          "Diaberry keeps classical key exchange on purpose (SPEC §6.2).#{tail(log)}"
            end
            "Thruster (#{build.version}) negotiated #{group} with a client that would speak nothing else, and still accepts #{CLASSICAL.join(" and ")}."
          ensure
            stop(pid)
          end
        end
      end

      # What the Thruster in this bundle was built with, read from the build
      # information the Go linker leaves in every binary (the same blob `go
      # version -m` prints), so that no Go has to be installed to read it.
      def thruster_build
        binary = thruster_binary
        data = File.binread(binary)
        offset = -1
        while (offset = data.index(GO_BUILDINFO_MAGIC, offset + 1))
          # Go 1.18 and later keep the strings inline, after a 32-byte header.
          next unless data.getbyte(offset + 15).to_i & 2 != 0
          version, position = varint_string(data, offset + 32)
          next unless version&.match?(/go\d+\.\d+/)
          modinfo, = varint_string(data, position)
          return Build.new(binary, version, modinfo.to_s[/^build\tDefaultGODEBUG=(.*)$/, 1])
        end
        raise Lost, "Could not read which Go built #{binary}, so whether it offers #{GROUP} is unknown."
      end

      # The cheap guard that needs no handshake, so it holds on a machine whose
      # own OpenSSL cannot make one. Not enough alone: a binary built with a new
      # Go can still turn the group off through the `go` line of its module.
      def thruster_build!
        build = thruster_build
        release = build.version.match(/go(\d+)\.(\d+)/).captures.map(&:to_i)
        if (release <=> FIRST_GO) < 0
          raise Lost, "Post-quantum key exchange is lost on the way in. Thruster was built with #{build.version}, and Go #{FIRST_GO.join(".")} " \
                      "is the first to offer #{GROUP} by default. A public install would still serve people, with classical key exchange only."
        end
        if build.default_godebug.to_s.split(",").include?("tlsmlkem=0")
          raise Lost, "Post-quantum key exchange is lost on the way in. Thruster (#{build.version}) was built with `tlsmlkem=0` as its default, " \
                      "which Go does when a program's own module still declares a Go older than #{FIRST_GO.join(".")}."
        end
        build
      end

      private

      # Where the thruster gem put the binary for this platform: the same two
      # lines its own `exe/thrust` uses to find it before it hands over.
      def thruster_binary
        platform = [ :cpu, :os ].map { |part| Gem::Platform.local.public_send(part) }.join("-")
        binary = File.join(File.dirname(Gem.bin_path("thruster", "thrust")), platform, "thrust")
        File.exist?(binary) or raise Lost, "No Thruster binary for #{platform} in the bundle, so nothing could be checked."
        binary
      end

      # `groups=` is the name from openssl 4.0; `ecdh_curves=` is the same call
      # underneath in the versions before it.
      def restrict_groups(context, groups)
        if context.respond_to?(:groups=)
          context.groups = groups
        else
          context.ecdh_curves = groups
        end
      end

      # A TLS client the way Net::HTTP builds one (a default context, here
      # without the check on who the server is, because a throwaway certificate
      # is the point), optionally limited to one group. The negotiated group is
      # reported when this OpenSSL can say.
      def handshake(port, groups: nil)
        context = OpenSSL::SSL::SSLContext.new
        context.set_params(verify_mode: OpenSSL::SSL::VERIFY_NONE)
        restrict_groups(context, groups) if groups
        Timeout.timeout(10) do
          TCPSocket.open("127.0.0.1", port) do |tcp|
            ssl = OpenSSL::SSL::SSLSocket.new(tcp, context)
            ssl.hostname = HOST
            ssl.connect
            group = ssl.group if ssl.respond_to?(:group)
            ssl.close
            group || groups || "a group this OpenSSL does not name"
          end
        end
      end

      def self_signed(key)
        OpenSSL::X509::Certificate.new.tap do |cert|
          cert.version = 2
          cert.serial = 1
          cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=#{HOST}")
          cert.public_key = key
          # A year, because the library Thruster keeps its certificates with renews
          # anything with under thirty days left, and the directory it would ask is
          # not there.
          cert.not_before = Time.now - 3600
          cert.not_after = Time.now + 365 * 86_400
          cert.add_extension OpenSSL::X509::ExtensionFactory.new(cert, cert).create_extension("subjectAltName", "DNS:#{HOST}")
          cert.sign(key, OpenSSL::Digest.new("SHA256"))
        end
      end

      # Thruster keeps its certificates the way Go's autocert does: one file per
      # name, the private key and then the chain, in the directory STORAGE_PATH
      # names. A client that does not list P-256 among its groups is taken to
      # want an RSA certificate, filed as `<name>+rsa`, and the one this asks
      # for to prove GROUP is such a client. So both kinds are kept.
      def seed_certificates(dir)
        { HOST => OpenSSL::PKey::EC.generate("prime256v1"), "#{HOST}+rsa" => OpenSSL::PKey::RSA.new(2048) }.each do |name, key|
          File.write(File.join(dir, name), key.to_pem + self_signed(key).to_pem)
        end
      end

      def free_port
        TCPServer.open("127.0.0.1", 0) { |socket| socket.addr[1] }
      end

      def wait_for_listener(port, pid, log)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
        loop do
          raise Lost, "Thruster stopped as it started, so nothing could be checked.#{tail(log)}" if Process.wait(pid, Process::WNOHANG)
          begin
            return TCPSocket.open("127.0.0.1", port) { true }
          rescue SystemCallError
            raise Lost, "Thruster did not start listening in ten seconds, so nothing could be checked.#{tail(log)}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
            sleep 0.05
          end
        end
      end

      # The whole process group, because Thruster starts the command it was given.
      def stop(pid)
        Process.kill("TERM", -pid)
        Timeout.timeout(5) { Process.wait(pid) }
      rescue Timeout::Error
        Process.kill("KILL", -pid)
        Process.wait(pid)
      rescue Errno::ESRCH, Errno::ECHILD
        nil
      end

      def tail(log)
        lines = File.exist?(log) ? File.readlines(log).last(3) : []
        lines.empty? ? "" : " Thruster said: #{lines.join.strip}"
      end

      # Go's own encoding for a string: its length as a little-endian base-128
      # number, then the bytes.
      def varint_string(data, position)
        length = shift = 0
        loop do
          byte = data.getbyte(position) or return
          position += 1
          length |= (byte & 0x7f) << shift
          break if byte < 0x80
          shift += 7
        end
        [ data.byteslice(position, length), position + length ]
      end
    end
  end
end
