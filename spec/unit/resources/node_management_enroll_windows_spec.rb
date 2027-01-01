# frozen_string_literal: true

require 'spec_helper'

describe 'node_management_enroll (windows)' do
  before do
    stub_platform_api
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('ProgramData').and_return('C:/ProgramData')
    allow(ENV).to receive(:[]).with('SystemDrive').and_return('C:')
  end

  let(:token) { EnrollSpecHelpers::TOKEN_VALUE }
  let(:props) { { enroll_type: 'full', working_dir_path: 'C:/Windows/Temp' } }
  let(:chef_run) { enroll_converge(platform: 'windows', version: '2022', props: props) }

  context 'partial enrollment' do
    let(:props) { { enroll_type: 'partial' } }

    before { stub_hab(bin: nil, major: nil) }

    it 'raises because it is not supported' do
      expect { chef_run }.to raise_error(/Partial enrollment on Windows is not yet supported/)
    end
  end

  context 'full enrollment, hab not installed (bootstrap from the platform zip), Habitat 2.x' do
    before do
      allow(HabHelpers).to receive(:hab_bin).and_return(nil, 'C:/ProgramData/Habitat/hab.exe')
      allow(HabHelpers).to receive(:installed_major).and_return(2)
      allow(HabHelpers).to receive(:pkg_installed?).and_return(false)
      allow(HabHelpers).to receive(:prepare_env)
    end

    it 'downloads the zip, extracts it and adds hab to PATH' do
      expect(chef_run).to create_remote_file('C:/Windows/Temp\\hab.zip')
      # `path lazy { ... }` is nil without the real zip on disk, so check declaration only.
      archives = chef_run.resource_collection.all_resources.select { |r| r.declared_type == :archive_file }
      expect(archives.map(&:name)).to include('extract_hab_download', 'extract_hab_zip')
      expect(chef_run).to add_windows_path('C:/ProgramData/Habitat')
    end

    it 'installs windows-service, hab-sup and hab-launcher from the chef origin on base' do
      expect(chef_run).to install_habitat_package('chef/windows-service').with(channel: 'base')
      expect(chef_run).to upgrade_habitat_package('chef/hab-sup').with(channel: 'base')
      expect(chef_run).to upgrade_habitat_package('chef/hab-launcher').with(channel: 'base')
      expect(chef_run).not_to install_habitat_package('core/windows-service')
    end

    it 'starts the Habitat Windows service and waits for the Supervisor' do
      expect(chef_run).to start_windows_service('Habitat')
      expect(chef_run.find_resources(:ruby_block).map(&:name)).to include('wait_till_hab_sup_is_up')
    end

    it 'installs the agent from chef-platform/stable' do
      expect(chef_run).to install_habitat_package('chef-platform/node-management-agent').with(channel: 'stable')
      expect(chef_run).to load_habitat_service('chef-platform/node-management-agent')
    end

    it 'does not set a token when none is given' do
      expect(chef_run.find_resources(:env)).to be_empty
      expect(chef_run.find_resource(:ruby_block, 'set_hab_service_auth_token')).to be_nil
    end
  end

  context 'full enrollment with hab_auth_token, Habitat 2.x' do
    let(:props) { { enroll_type: 'full', working_dir_path: 'C:/Windows/Temp', hab_auth_token: token } }

    before { stub_hab(bin: 'C:/ProgramData/Habitat/hab.exe', major: 2) }

    it 'skips the hab download since hab is installed' do
      expect(chef_run).not_to create_remote_file('C:/Windows/Temp\\hab.zip')
    end

    it 'does not write the token to HabService.dll.config or any env resource' do
      expect(chef_run.find_resources(:env)).to be_empty
      expect(chef_run.find_resources(:windows_env)).to be_empty
      expect(chef_run.find_resource(:ruby_block, 'set_hab_service_auth_token')).to be_nil
    end

    it 'keeps the token off every habitat_package command line' do
      %w(chef/windows-service chef/hab-sup chef/hab-launcher chef-platform/node-management-agent).each do |pkg|
        expect(chef_run.find_resource(:habitat_package, pkg).auth_token).to be_nil
      end
    end

    it 'restores HAB_AUTH_TOKEN in the process env after the hab steps' do
      before_val = ENV['HAB_AUTH_TOKEN']
      chef_run
      expect(ENV['HAB_AUTH_TOKEN']).to eq(before_val)
    end
  end

  context 'full enrollment, Habitat 1.6 installed' do
    before { stub_hab(bin: 'C:/ProgramData/Habitat/hab.exe', major: 1) }

    it 'uses core origin and stable channel with :install' do
      expect(chef_run).to install_habitat_package('core/windows-service').with(channel: 'stable')
      expect(chef_run).to install_habitat_package('core/hab-sup').with(channel: 'stable')
      expect(chef_run).to install_habitat_package('core/hab-launcher').with(channel: 'stable')
      expect(chef_run).not_to upgrade_habitat_package('core/hab-sup')
    end
  end

  context 'Habitat 2.x with upgrade_supervisor false' do
    let(:props) { { enroll_type: 'full', working_dir_path: 'C:/Windows/Temp', upgrade_supervisor: false } }

    before { stub_hab(bin: 'C:/ProgramData/Habitat/hab.exe', major: 2) }

    it 'installs rather than upgrades the supervisor' do
      expect(chef_run).to install_habitat_package('chef/hab-sup')
      expect(chef_run).not_to upgrade_habitat_package('chef/hab-sup')
    end
  end
end
