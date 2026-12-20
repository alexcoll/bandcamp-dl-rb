# frozen_string_literal: true

RSpec.shared_context 'with a temporary directory' do
  let(:dest) { @dest ||= Dir.mktmpdir('bandcamp-dl-rb-spec') }

  after { FileUtils.rm_rf(@dest) if @dest }
end

RSpec.shared_context 'with a cookie file' do
  let(:cookie_lines) { [BandcampFixtures.cookie_line('identity', 'file-cookie-value')] }

  let(:cookie_file) do
    @cookie_file = Tempfile.new(['bandcamp-cookies', '.txt'])
    @cookie_file.write(cookie_lines.join("\n"))
    @cookie_file.close
    @cookie_file
  end

  after { @cookie_file&.unlink }
end
