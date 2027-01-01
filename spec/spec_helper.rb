# frozen_string_literal: true

# NOTE: run each platform spec in its own process (spec/run_each.sh). Chef loads the cookbook's
# resource files once per process, so the platform?() branches in resources/shared/_handle_*
# are frozen to the first platform converged; mixing platforms in one process gives wrong code paths.
# ChefSpec's cookbook preload runs while Chef.run_context still holds the previous example's
# node, so class-level platform?() checks in the resource partials would see the wrong platform.
ENV['CHEFSPEC_NO_PRELOAD'] = '1'
$LOAD_PATH.unshift(File.expand_path('support/shims', __dir__))
require 'chefspec'
require 'fileutils'
require 'tmpdir'

# ChefSpec resolves cookbooks by directory name, so link the repo (and the Kitchen
# `test` cookbook) into a temporary cookbook path instead of requiring a Policyfile
# lock (which would need network access).
REPO_ROOT = File.expand_path('..', __dir__)
SPEC_COOKBOOK_PATH = Dir.mktmpdir('chef360-cookbooks')
FileUtils.ln_s(REPO_ROOT, File.join(SPEC_COOKBOOK_PATH, 'chef360-node-enroll'))
FileUtils.ln_s(File.join(REPO_ROOT, 'test', 'cookbooks', 'test'), File.join(SPEC_COOKBOOK_PATH, 'test'))
FileUtils.ln_s(File.join(REPO_ROOT, 'spec', 'support', 'cookbooks', 'enroll_spec'), File.join(SPEC_COOKBOOK_PATH, 'enroll_spec'))
at_exit { FileUtils.rm_rf(SPEC_COOKBOOK_PATH) }

require_relative 'support/chef_use_patch'
require_relative '../libraries/hab_helpers'
require_relative '../libraries/http_helper'

RSpec.configure do |config|
  config.platform = 'ubuntu'
  config.version = '24.04'
  config.log_level = :fatal
  config.cookbook_path = SPEC_COOKBOOK_PATH
end

# Shared stubs for the node_management_enroll resource specs. No network, no hab.
module EnrollSpecHelpers
  TOKEN_VALUE = 'spec-not-a-real-token'

  def stub_platform_api
    allow(HTTPHelper).to receive(:get_new_access_token).and_return(%w(access refresh))
    allow(HTTPHelper).to receive(:http_request) do |url, *_|
      {
        'item' => {
          'nodeId' => 'ref-id', 'id' => 'auth-id',
          'nodeRoleLinkId' => 'link-id', 'privateCert' => 'priv', 'publicCert' => 'pub'
        },
        'url' => url,
      }
    end
  end

  # hab_bin: path (installed) or nil; major: installed hab major or nil.
  def stub_hab(bin: nil, major: nil, pkgs_installed: false)
    allow(HabHelpers).to receive(:hab_bin).and_return(bin)
    allow(HabHelpers).to receive(:installed_major).and_return(major)
    allow(HabHelpers).to receive(:pkg_installed?).and_return(pkgs_installed)
    allow(HabHelpers).to receive(:prepare_env)
    allow_any_instance_of(Chef::Mixin::ShellOut).to receive(:shell_out)
      .and_return(double('shellout', stdout: "/hab/pkgs/core/cacerts/2024/1\n", exitstatus: 0, error?: false))
  end

  def stub_role_link_files
    allow(::File).to receive(:foreach).and_call_original
    allow(::File).to receive(:foreach).with(%r{courier-runner-template|skills/chef-gohai/config/default}).and_yield(+'node_role_link_id = "abc"')
  end

  BASE_PROPS = {
    chef_platform_url: 'http://chef360.example.com',
    access_key: 'ak',
    secret_key: 'sk',
    cohort_id: '00000000-0000-0000-0000-000000000000',
  }.freeze

  # Converges node_management_enroll through the enroll_spec wrapper cookbook (or a Kitchen
  # test recipe when `recipe:` is given) with the given resource properties.
  def enroll_converge(platform: 'ubuntu', version: '24.04', props: {}, action: 'enroll', recipe: 'enroll_spec', attrs: {})
    # Resource partials call platform?() at class-load time, which reads Chef.run_context.node.
    # Seed it with a node for the platform under test so results do not depend on spec order.
    # Chef loads each cookbook resource file once per process; platform-conditional partials must be
    # re-evaluated for every platform under test.
    Chef::Resource::LWRPBase.send(:loaded_lwrps).clear
    pre_node = Chef::Node.new
    pre_node.automatic['platform'] = platform
    pre_node.automatic['platform_family'] = { 'windows' => 'windows', 'mac_os_x' => 'mac_os_x' }.fetch(platform, 'debian')
    pre_node.automatic['os'] = { 'windows' => 'windows', 'mac_os_x' => 'darwin' }.fetch(platform, 'linux')
    Chef.set_run_context(Chef::RunContext.new(pre_node, {}, Chef::EventDispatch::Dispatcher.new))
    runner = ChefSpec::SoloRunner.new(platform: platform, version: version, step_into: %w(node_management_enroll)) do |node|
      node.automatic['chef_packages']['chef']['version'] = Chef::VERSION
      node.override['enroll']['node_guid_file'] = '/nonexistent/spec/node_guid'
      node.override['enroll']['chef_platform_url'] = 'http://chef360.example.com'
      node.override['enroll']['api_port'] = '31000'
      node.override['enroll']['access_key'] = 'ak'
      node.override['enroll']['secret_key'] = 'sk'
      node.override['enroll']['cohort_id'] = '00000000-0000-0000-0000-000000000000'
      node.override['enroll']['hab_builder_url'] = 'https://bldr.habitat.sh'
      node.override['enroll']['working_dir_path'] = '/tmp'
      attrs.each { |k, v| node.override['enroll'][k] = v }
      node.override['enroll_spec']['props'] = BASE_PROPS.merge(props)
      node.override['enroll_spec']['action'] = action
    end
    runner.converge(recipe)
  end
end

RSpec.configure { |c| c.include EnrollSpecHelpers }
