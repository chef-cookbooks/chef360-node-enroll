# frozen_string_literal: true

# Policyfile.rb - used by Test Kitchen and ChefSpec.
# https://docs.chef.io/policyfile/

name 'chef360-node-enroll'

default_source :supermarket

# Suites in kitchen.yml / kitchen.dokken.yml select one of these named run lists.
run_list 'test::default'

named_run_list :partial, 'test::default'
named_run_list :full, 'test::full'

cookbook 'chef360-node-enroll', path: '.'
cookbook 'test', path: 'test/cookbooks/test'
