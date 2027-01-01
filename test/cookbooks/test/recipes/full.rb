# frozen_string_literal: true

#
# Cookbook:: test
# Recipe:: full
#
# Full enrollment (Habitat supervised node-management-agent).

node_management_enroll 'Enroll Node (full)' do
  chef_platform_url node['enroll']['chef_platform_url']
  enroll_type 'full'
  # Touch /tmp/kitchen_reenroll in the instance to exercise the :reenroll path (idempotency of hab steps)
  action ::File.exist?('/tmp/kitchen_reenroll') ? :reenroll : :enroll
  api_port node['enroll']['api_port']
  access_key node['enroll']['access_key']
  secret_key node['enroll']['secret_key']
  cohort_id node['enroll']['cohort_id']
  hab_builder_url node['enroll']['hab_builder_url']
  working_dir_path node['enroll']['working_dir_path']
  # Runtime-only token from the container environment (never stored in attributes)
  hab_auth_token ENV['HAB_AUTH_TOKEN'] unless ENV['HAB_AUTH_TOKEN'].to_s.empty?
end
