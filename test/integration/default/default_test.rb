# frozen_string_literal: true

# InSpec checks for the `default` suite (partial enrollment, test::default).
# Partial enrollment installs the node-management agent under chef_tools_dir_path without Habitat.

tools_dir = '/etc/chef_platform/tools/node-management-agent'

if os.windows?
  describe 'partial enrollment on Windows' do
    skip 'Windows is covered by ChefSpec'
  end
else
  describe file("#{tools_dir}/data/node_guid") do
    it { should exist }
    its('content') { should match(/\S/) }
  end

  describe file("#{tools_dir}/config/config.yaml") do
    it { should exist }
    its('content') { should match(/\S/) }
  end

  describe file("#{tools_dir}/config/user.toml") do
    it { should exist }
  end

  describe file("#{tools_dir}/data/node-management-agent-key.pem") do
    it { should exist }
  end
end
