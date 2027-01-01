# frozen_string_literal: true

# InSpec checks for the `full` suite (Habitat supervised node-management-agent, test::full).
# Linux only (Dokken/Vagrant); Windows and macOS are covered by ChefSpec.

svc_dir = '/hab/svc/node-management-agent'

if os.windows? || os.darwin?
  describe 'full enrollment' do
    skip 'Covered by ChefSpec'
  end
else
  describe file('/etc/systemd/system/hab-sup.service') do
    it { should exist }
    its('content') { should match(%r{^ExecStart=\S*/hab sup run$}) }
  end

  # The Supervisor never receives the Builder token, whether or not one was supplied.
  describe file('/etc/systemd/system/hab-sup.service') do
    its('content') { should_not match(/HAB_AUTH_TOKEN/) }
  end

  describe service('hab-sup') do
    it { should be_enabled }
    it { should be_running }
  end

  describe command('hab svc status') do
    its('exit_status') { should eq 0 }
    its('stdout') { should match(%r{^chef-platform/node-management-agent/\S+\s+\S+\s+(up|starting)}) }
  end

  describe file("#{svc_dir}/data/node_guid") do
    it { should exist }
    its('content') { should match(/\S/) }
  end

  describe file('/hab/user/node-management-agent/config/user.toml') do
    it { should exist }
  end
end
