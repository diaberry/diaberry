require "test_helper"
require "open3"

# What the installer does for a small or a 32-bit machine (SPEC §13.1): stops
# early, in words, on a system the image is not built for, and offers the
# one-process layout once to a machine under about 1,800 MB. Cut out of the real
# script and run in a shell with stand-ins for its variables, the same way
# installer_env_test.rb and seal_test.rb do it.
class Install::SmallMachineTest < ActiveSupport::TestCase
  SOURCE = File.read(Rails.root.join("script/install"))

  FUNCTIONS = %w[unsupported_system need_64_bit check_docker_arch memory_label ask_light_mode].map { |name|
    SOURCE[/^#{name}\(\) \{.*?^\}\n/m] or raise "#{name} not found in script/install"
  }.freeze

  test "the line sits under a machine sold as 2 GB, and above one sold as 1 GB" do
    line = SOURCE[/^LIGHT_MODE_BELOW_MB=(\d+)$/, 1].to_i

    assert_operator line, :<, 2048
    assert_operator line, :>, 1100, "a 1 GB machine shows about 925 to 970 MB and a 1 GB Pi a little more"
  end

  test "the systems the image is built for are not stopped" do
    %w[x86_64 aarch64 arm64 amd64].each do |arch|
      out, = run_shell(arch: arch, body: 'echo "[$(unsupported_system)]"')
      assert_equal "[]\n", out, arch
    end
  end

  test "a 32-bit system is named, and stopped in words a person can use" do
    %w[armv7l armv6l i686].each do |arch|
      out, status = run_shell(arch: arch, body: 'if [ -n "$(unsupported_system)" ]; then need_64_bit "$ARCH"; fi; echo not-reached')

      assert_not status.success?, arch
      assert_includes out, "32-bit system (#{arch})"
      assert_includes out, "64-bit version of\n  Raspberry Pi OS (it used to be called Raspbian)"
      assert_no_match(/not-reached|manifest/, out)
    end
  end

  test "a 64-bit processor under a 32-bit system is caught by what Docker says" do
    out, status = run_shell(arch: "aarch64", body: 'check_docker_arch "arm"; echo not-reached')

    assert_not status.success?
    assert_includes out, "Docker here runs as arm"
    [ "amd64", "arm64", "" ].each do |ok|
      out, status = run_shell(arch: "aarch64", body: %(check_docker_arch "#{ok}"; echo fine))
      assert status.success?, ok.inspect
      assert_equal "fine\n", out, ok.inspect
    end
  end

  test "memory is shown as megabytes on a small machine and gigabytes on a larger one" do
    out, = run_shell(body: 'memory_label 970; echo; memory_label 1830; echo; memory_label 3900; echo; memory_label 16384')
    assert_equal [ "970 MB", "1830 MB", "3.8 GB", "16.0 GB" ], out.lines.map(&:chomp)
  end

  test "a machine under the line is asked, and yes turns the mode on" do
    out, status = run_shell(memory: 970, interactive: true, assume_yes: true, body: "ask_light_mode; echo \"mode=[$LIGHT_MODE]\"")

    assert status.success?, out
    assert_includes out, "about 970 MB of memory"
    assert_includes out, "mode=[1]"
  end

  test "a no leaves it off" do
    out, = run_shell(memory: 970, interactive: true, assume_yes: false, answer: "n", body: "ask_light_mode; echo \"mode=[$LIGHT_MODE]\"")

    assert_includes out, "mode=[]"
  end

  test "a machine at or above the line is not asked" do
    [ 1800, 1900, 3900, 16384 ].each do |mb|
      out, = run_shell(memory: mb, interactive: true, assume_yes: true, body: "ask_light_mode; echo \"mode=[$LIGHT_MODE]\"")
      assert_equal "mode=[]\n", out, "#{mb} MB"
    end
  end

  test "a machine that will not say how much memory it has is not asked" do
    out, = run_shell(memory: "", interactive: true, assume_yes: true, body: "ask_light_mode; echo \"mode=[$LIGHT_MODE]\"")

    assert_equal "mode=[]\n", out
  end

  test "with nobody to ask, a small machine gets the default, which is yes" do
    out, = run_shell(memory: 970, interactive: false, assume_yes: false, body: "ask_light_mode; echo \"mode=[$LIGHT_MODE]\"")

    assert_includes out, "mode=[1]"
  end

  test "a file that already has the line is not asked, whatever it says" do
    %w[0 1 true].each do |value|
      out, = run_shell(memory: 970, interactive: true, assume_yes: true, env_file: "DIABERRY_LOW_MEMORY=#{value}\n", body: "ask_light_mode; echo \"mode=[$LIGHT_MODE]\"")
      assert_equal "mode=[]\n", out, value
    end
  end

  private

  # Runs `body` after the functions, in a shell with stand-ins for what the
  # installer has around them. `confirm` answers `answer` unless the install is
  # unattended (--yes), the way the real one does. Returns [output, status].
  def run_shell(arch: "aarch64", memory: 970, interactive: true, assume_yes: false, answer: "y", env_file: nil, body:)
    Dir.mktmpdir("diaberry-small") do |dir|
      env_path = File.join(dir, "env")
      File.write(env_path, env_file) if env_file
      script = <<~SH
        set -euo pipefail
        OK="*"; NO="x"; DOT="o"
        ARCH="#{arch}"
        INTERACTIVE=#{interactive}
        ASSUME_YES=#{assume_yes}
        ENV_FILE="#{env_path}"
        LIGHT_MODE=""
        LIGHT_MODE_BELOW_MB=#{SOURCE[/^LIGHT_MODE_BELOW_MB=(\d+)$/, 1]}
        machine_memory_mb() { echo "#{memory}"; }
        confirm() { [ "$ASSUME_YES" = true ] && return 0; case "#{answer}" in y|Y) return 0 ;; *) return 1 ;; esac; }
        #{FUNCTIONS.join("\n")}
        #{body}
      SH
      Open3.capture2e("bash", "-c", script)
    end
  end
end
