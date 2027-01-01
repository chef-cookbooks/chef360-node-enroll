# frozen_string_literal: true

require 'spec_helper'

describe 'node_management_enroll (macOS)' do
  before do
    stub_platform_api
    stub_hab(bin: nil, major: nil)
    stub_role_link_files
  end

  let(:props) { { enroll_type: 'partial' } }
  let(:chef_run) { enroll_converge(platform: 'mac_os_x', version: '12', props: props) }

  context 'full enrollment' do
    let(:props) { { enroll_type: 'full' } }

    it 'raises because it is not supported' do
      expect { chef_run }.to raise_error(/Full enrollment on MacOS is not supported/)
    end

    it 'does not contact the platform' do
      expect(HTTPHelper).not_to receive(:http_request)
      expect { chef_run }.to raise_error(/not supported/)
    end
  end

  context 'partial enrollment' do
    it 'does not use habitat resources' do
      expect(chef_run.find_resources(:habitat_package)).to be_empty
      expect(chef_run.find_resources(:habitat_service)).to be_empty
    end

    it 'creates launchd plists for the agent, gohai and runner owned by root:wheel' do
      %w(node-management-agent chef-gohai courier-runner).each do |svc|
        expect(chef_run).to create_template("/var/root/Library/LaunchAgent/#{svc}.plist")
          .with(owner: 'root', group: 'wheel', mode: '0644', source: 'tool.plist.erb')
      end
    end

    it 'bootstraps each launchd job unless it is already listed' do
      %w(node-management-agent chef-gohai courier-runner).each do |svc|
        expect(chef_run).to run_execute("load_#{svc}").with(command: "launchctl bootstrap system /var/root/Library/LaunchAgent/#{svc}.plist")
      end
    end

    it 'skips the launchctl bootstrap when the job is already loaded' do
      allow_any_instance_of(Chef::Mixin::ShellOut).to receive(:shell_out)
        .and_return(double('shellout', stdout: "123 0 node-management-agent\n", exitstatus: 0))
      expect(chef_run).not_to run_execute('load_node-management-agent')
      expect(chef_run).to run_execute('load_chef-gohai')
    end
  end

  context 'already enrolled, upgrade_skills false' do
    let(:guid) { '/etc/chef_platform/tools/node-management-agent/data/node_guid' }

    before do
      allow(::File).to receive(:exist?).and_call_original
      allow(::File).to receive(:exist?).with(guid).and_return(true)
      allow(::File).to receive(:read).and_call_original
      allow(::File).to receive(:read).with(guid).and_return("abc\n")
    end

    it 'does nothing' do
      expect(chef_run.find_resources(:template)).to be_empty
      expect(chef_run.node.default['enroll']['node_id']).to eq('abc')
    end
  end
end
