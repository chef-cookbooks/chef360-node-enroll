# frozen_string_literal: true

#
# Helpers for working with Chef Habitat 1.6 (core origin) and 2.x (chef origin).
#
# Everything here is a plain module function so it can be unit tested without a
# Chef run. Nothing runs at compile/load time; `installed_major` must only be
# called while converging (after `hab` has been bootstrapped).
#
require 'mixlib/shellout'
require 'uri'

module HabHelpers
  # Packages that moved from the `core` origin to the `chef` origin in Habitat 2.x
  CHEF_ORIGIN_PKGS = %w(hab hab-sup hab-launcher windows-service).freeze

  module_function

  # Parses the major version from `hab --version` output (e.g. "hab 2.0.12/20260101").
  def parse_major(output)
    match = output.to_s.match(/\bhab\s+v?(\d+)\.\d+/)
    match ? match[1].to_i : nil
  end

  def windows?
    RbConfig::CONFIG['host_os'] =~ /mswin|mingw|cygwin/ ? true : false
  end

  def hab_root
    windows? ? "#{ENV['SystemDrive'] || 'C:'}/hab" : '/hab'
  end

  # Candidate locations for the hab binary, PATH first.
  def hab_candidates
    exe = windows? ? 'hab.exe' : 'hab'
    dirs = ENV.fetch('PATH', '').split(File::PATH_SEPARATOR)
    dirs += windows? ? [File.join(ENV['ProgramData'] || 'C:/ProgramData', 'Habitat')] : %w(/usr/bin /usr/local/bin /bin)
    dirs.reject(&:empty?).map { |d| File.join(d, exe) }
  end

  # Path to an installed hab binary, or nil when hab is not installed.
  def hab_bin
    hab_candidates.find { |f| File.file?(f) && File.executable?(f) }
  end

  # Major version of the installed hab (Integer) or nil if hab is absent/unparseable.
  # Memoized per binary path for the Chef run (only successful lookups); call
  # reset_installed_major! at the start of an action (or in tests) to clear it.
  def installed_major(bin = hab_bin)
    return if bin.nil?

    @installed_major ||= {}
    return @installed_major[bin] if @installed_major.key?(bin)

    cmd = Mixlib::ShellOut.new(bin, '--version', timeout: 60)
    cmd.run_command
    return if cmd.error?

    major = parse_major(cmd.stdout)
    @installed_major[bin] = major unless major.nil?
    major
  rescue StandardError
    nil
  end

  def reset_installed_major!
    @installed_major = nil
  end

  # hab path written into the Supervisor systemd unit: keep the historical /bin/hab when it
  # exists, otherwise use the detected binary (e.g. /usr/local/bin/hab), else /bin/hab.
  def unit_hab_bin
    return '/bin/hab' if File.executable?('/bin/hab')

    hab_bin || '/bin/hab'
  end

  def strip_origin(pkg)
    pkg.to_s.split('/').last
  end

  def major2?(major)
    !major.nil? && major >= 2
  end

  # 'chef' for hab/hab-sup/hab-launcher/windows-service on Habitat >= 2, else 'core'.
  def origin(pkg, major)
    CHEF_ORIGIN_PKGS.include?(strip_origin(pkg)) && major2?(major) ? 'chef' : 'core'
  end

  # 'base' on Habitat 2.x (chef/* packages and core/cacerts); 'stable' on 1.x.
  def channel(_pkg, major)
    major2?(major) ? 'base' : 'stable'
  end

  def pkg_ident(pkg, major)
    "#{origin(pkg, major)}/#{strip_origin(pkg)}"
  end

  # True if any version of origin/name exists under the hab package store.
  def pkg_installed?(origin, name, root = hab_root)
    !Dir.glob(File.join(root, 'pkgs', origin, name, '*', '*')).empty?
  end

  def upgrade_supported?(major)
    major2?(major)
  end

  # :upgrade only when requested and hab >= 2; otherwise :install.
  def supervisor_action(major, upgrade)
    upgrade && upgrade_supported?(major) ? :upgrade : :install
  end

  PUBLIC_BUILDER_HOST = 'bldr.habitat.sh'

  # True when the URL points at the public SaaS Builder (bldr.habitat.sh). nil/empty means the
  # default, which is the public Builder. Scheme case, trailing slash/path and port 443 are ignored.
  def public_builder?(url)
    str = url.to_s.strip
    return true if str.empty?

    str = "https://#{str}" unless str.include?('://')
    uri = URI.parse(str)
    uri.host.to_s.downcase == PUBLIC_BUILDER_HOST && [uri.default_port, 443].include?(uri.port)
  rescue URI::InvalidURIError
    false
  end

  # Process environment needed by `hab` invoked from habitat_package/habitat_service.
  def prepare_env(bldr_url = nil, env = ENV)
    env['HAB_LICENSE'] = 'accept'
    env['HAB_NONINTERACTIVE'] = 'true'
    env['HAB_BLDR_URL'] = bldr_url if bldr_url
    bin = hab_bin
    if bin
      dir = File.dirname(bin)
      paths = env.fetch('PATH', '').split(File::PATH_SEPARATOR)
      env['PATH'] = (paths + [dir]).join(File::PATH_SEPARATOR) unless paths.include?(dir)
    end
    env
  end

  ENV_KEYS = %w(HAB_LICENSE HAB_NONINTERACTIVE HAB_BLDR_URL HAB_AUTH_TOKEN PATH).freeze

  # Runs the block with the hab environment (and optionally HAB_AUTH_TOKEN) set in the process
  # environment, then restores the previous values. Keeps the token off hab's command line
  # (habitat_package would otherwise pass `--auth <token>`) and out of the Chef process afterwards.
  # The token is only exported when the builder is the public SaaS Builder; any other builder
  # (on-prem, mirror) never receives it.
  def with_env(bldr_url = nil, token = nil, env = ENV)
    saved = ENV_KEYS.to_h { |k| [k, env[k]] }
    prepare_env(bldr_url, env)
    env['HAB_AUTH_TOKEN'] = token if token && public_builder?(bldr_url)
    yield
  ensure
    saved&.each { |k, v| v.nil? ? env.delete(k) : env[k] = v }
  end

  # True once the Supervisor answers `hab svc status` (any response from the Supervisor counts).
  def sup_responding?(bin = hab_bin)
    return false if bin.nil?

    cmd = Mixlib::ShellOut.new(bin, 'svc', 'status', timeout: 30)
    cmd.run_command
    cmd.exitstatus.zero? || cmd.stdout.to_s.include?('No services loaded') || cmd.stderr.to_s.include?('No services loaded')
  rescue StandardError
    false
  end

  # Polls until the Supervisor responds; raises when timeout (seconds) elapses.
  def wait_for_sup(timeout: 300, interval: 1)
    deadline = Time.now + timeout
    until sup_responding?
      raise "Timed out after #{timeout}s waiting for the Habitat Supervisor to start" if Time.now >= deadline

      sleep interval
    end
    true
  end

  # True when the Supervisor lists the service (ident like origin/name) in `hab svc status`.
  def svc_loaded?(ident, bin = hab_bin)
    return false if bin.nil?

    cmd = Mixlib::ShellOut.new(bin, 'svc', 'status', timeout: 30)
    cmd.run_command
    cmd.exitstatus.zero? && cmd.stdout.to_s.lines.any? { |l| l.start_with?("#{ident}/") }
  rescue StandardError
    false
  end

  # Polls until the Supervisor lists the service; raises when timeout (seconds) elapses.
  def wait_for_svc_loaded(ident, timeout: 120, interval: 1)
    deadline = Time.now + timeout
    until svc_loaded?(ident)
      raise "Timed out after #{timeout}s waiting for #{ident} to be loaded by the Supervisor" if Time.now >= deadline

      sleep interval
    end
    true
  end

  # Polls until `path` exists; raises when timeout (seconds) elapses.
  def wait_for_file(path, timeout: 120, interval: 1)
    deadline = Time.now + timeout
    until File.exist?(path)
      raise "Timeout reached: #{path} not found within #{timeout} seconds." if Time.now >= deadline

      sleep interval
    end
    true
  end
end
