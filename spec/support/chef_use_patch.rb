# frozen_string_literal: true

# Test-environment shim (not a cookbook change): Chef 19.4's Chef::Resource.use supports
# recursive `use` by checking `caller_locations.first.label == 'use'`. Ruby 3.4 changed
# backtrace labels to 'Chef::Resource.use', so a `use` nested inside a partial resolves its
# path against Chef's own lib dir and fails. Chef 17.3-18.x on Ruby <= 3.3 are unaffected.
# Re-implements the non-`core::` branch with a label check that works on both.
if RUBY_VERSION >= '3.4'
  require 'chef'

  Chef::Resource.singleton_class.prepend(Module.new do
    def use(partial)
      return super if partial.start_with?('core::')

      dirname = ::File.dirname(partial)
      basename = ::File.basename(partial, '.rb')
      basename = basename[1..] if basename.start_with?('_')

      callers = caller_locations
      used_from = if callers.first.label.to_s.end_with?('use')
                    callers.detect { |c| c.label.to_s.end_with?('class_from_file') }.path
                  else
                    callers.first.path
                  end
      class_eval IO.read(::File.expand_path("#{dirname}/_#{basename}.rb", ::File.dirname(used_from)))
    end
  end)
end
