# frozen_string_literal: true

require_relative '../spec_helper'

# Guards the sandbox in spec/support/isolated_environment.rb. Without it, specs
# quietly read and write the machine of whoever runs them.
RSpec.describe 'spec environment isolation' do # rubocop:disable RSpec/DescribeClass
  # The per-example directory the sandbox creates.
  let(:sandbox) { %r{/bandcamp-dl-rb-sandbox[^/]+/} }

  it 'hides the real home directory, and the browser cookies in it' do
    expect(Dir.home).to match(sandbox)
  end

  it 'keeps the download cache inside the sandbox' do
    expect(BandcampDlRb::Downloader.default_temp_base).to match(sandbox)
  end

  it 'overrides XDG_CACHE_HOME, whether or not the developer had set it' do
    expect(ENV.fetch('XDG_CACHE_HOME', nil)).to match(sandbox)
  end

  it 'hides the Firefox profiles under XDG_CONFIG_HOME' do
    expect(ENV.fetch('XDG_CONFIG_HOME', nil)).to match(sandbox)
  end

  it 'keeps temp files inside the sandbox' do
    expect(Dir.tmpdir).to match(sandbox)
  end
end
