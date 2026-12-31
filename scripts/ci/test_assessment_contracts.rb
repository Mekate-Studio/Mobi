# frozen_string_literal: true

require 'rbconfig'

root = File.expand_path('../..', __dir__)
%w[
  scripts/ci/test_pr_gate.rb
  scripts/maintenance/test_inventory.rb
  scripts/maintenance/test_release_assessment.rb
  scripts/maintenance/test_assessment_followups.rb
  scripts/maintenance/test_compiler_libraries.rb
  scripts/maintenance/test_publication_queue.rb
  scripts/maintenance/test_renovate_parity.rb
  scripts/maintenance/test_watch.rb
].each do |suite|
  puts "[contracts] #{suite} (Ruby #{RUBY_VERSION})"
  abort "#{suite} failed" unless system(RbConfig.ruby, suite, chdir: root)
end
