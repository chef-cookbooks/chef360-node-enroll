# frozen_string_literal: true

# ChefSpec-only wrapper: applies node['enroll_spec']['props'] (property => value) and
# node['enroll_spec']['action'] to node_management_enroll.
props = node['enroll_spec']['props'].to_hash
enroll_action = (node['enroll_spec']['action'] || 'enroll').to_sym

node_management_enroll 'spec' do
  props.each { |name, value| send(name, value) }
  action enroll_action
end
