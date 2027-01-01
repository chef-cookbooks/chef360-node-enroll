# frozen_string_literal: true

# Compatibility shim: ChefSpec 9.3.x requires this file, which rspec-expectations >= 3.13
# renamed to rspec/matchers/multi_matcher_diff (class MultiMatcherDiff). Remove once ChefSpec
# ships a fix.
require 'rspec/expectations'
require 'rspec/matchers/multi_matcher_diff'

module RSpec
  module Matchers
    ExpectedsForMultipleDiffs = MultiMatcherDiff unless const_defined?(:ExpectedsForMultipleDiffs)
  end
end
