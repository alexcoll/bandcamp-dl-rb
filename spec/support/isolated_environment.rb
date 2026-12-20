# frozen_string_literal: true

require 'tmpdir'

# Points HOME, XDG_CACHE_HOME, XDG_CONFIG_HOME and TMPDIR at a throwaway
# directory for every example, so no spec can read the developer's browser cookies, write to their
# download cache, or trip over temp files left by another run.
RSpec.configure do |config|
  config.around do |example|
    Dir.mktmpdir('bandcamp-dl-rb-sandbox') do |root|
      sandbox = { 'HOME' => 'home', 'XDG_CACHE_HOME' => 'cache', 'XDG_CONFIG_HOME' => 'config', 'TMPDIR' => 'tmp' }
                .transform_values { |name| File.join(root, name).tap { |dir| Dir.mkdir(dir) } }
      original = sandbox.to_h { |key, _| [key, ENV.fetch(key, nil)] }
      begin
        ENV.update(sandbox)
        example.run
      ensure
        # Assigning nil removes a variable that was not set to begin with.
        original.each { |key, value| ENV[key] = value }
      end
    end
  end
end
