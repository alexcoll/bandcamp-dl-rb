# frozen_string_literal: true

require_relative '../spec_helper'

RSpec.describe BandcampDlRb::CookieExtractor::CookiesFile do
  include_context 'with a cookie file'

  describe '.load_from' do
    subject(:identity) { described_class.load_from(cookie_file.path) }

    context 'with an identity cookie' do
      let(:cookie_lines) { [BandcampFixtures.cookie_line('identity', 'abc123XYZ')] }

      it 'returns the cookie value' do
        expect(identity).to eq('abc123XYZ')
      end
    end

    context 'with other cookies alongside' do
      let(:cookie_lines) do
        [
          BandcampFixtures.cookie_line('identity', 'abc123XYZ'),
          BandcampFixtures.cookie_line('other', 'ignoreme')
        ]
      end

      it 'still finds the identity cookie' do
        expect(identity).to eq('abc123XYZ')
      end
    end

    context 'with comments and blank lines' do
      let(:cookie_lines) do
        ['# Netscape HTTP Cookie File', '', BandcampFixtures.cookie_line('identity', 'val42')]
      end

      it 'skips them' do
        expect(identity).to eq('val42')
      end
    end

    context 'without an identity cookie' do
      let(:cookie_lines) { [BandcampFixtures.cookie_line('session', 'x')] }

      it { is_expected.to be_nil }
    end

    context 'with an identity cookie on another host' do
      let(:cookie_lines) { [BandcampFixtures.cookie_line('identity', 'other-site', host: '.example.com')] }

      it { is_expected.to be_nil }
    end

    %w[.evilbandcamp.com bandcamp.com.attacker.example].each do |host|
      context "with an identity cookie on #{host}" do
        let(:cookie_lines) { [BandcampFixtures.cookie_line('identity', 'look-alike', host: host)] }

        it { is_expected.to be_nil }
      end
    end

    context 'with an identity cookie on a Bandcamp subdomain' do
      let(:cookie_lines) { [BandcampFixtures.cookie_line('identity', 'sub', host: 'www.bandcamp.com')] }

      it { is_expected.to eq('sub') }
    end

    context 'with an empty file' do
      let(:cookie_lines) { [] }

      it { is_expected.to be_nil }
    end

    context 'when the file does not exist' do
      subject(:identity) { described_class.load_from('/nonexistent/cookies.txt') }

      it { is_expected.to be_nil }
    end
  end
end

RSpec.describe BandcampDlRb::CookieExtractor::TempCopy do
  describe '.create' do
    subject(:copy_dir) { described_class.create(src, 'bc_temp_copy_') }

    let(:src) { File.join(Dir.tmpdir, "temp_copy_src_#{Process.pid}.sqlite") }

    before { File.binwrite(src, "\x00cookie db") }

    after do
      FileUtils.rm_f(src)
      described_class.cleanup(copy_dir)
      described_class.cleanup(copy_dir)
    end

    context 'with a readable source file' do
      it 'copies the bytes' do
        expect(File.binread(File.join(copy_dir, described_class::FILE_NAME))).to eq("\x00cookie db")
      end
    end

    context 'with the copy in place' do
      it 'locks the dir to 0700' do
        expect(File.stat(copy_dir).mode & 0o777).to eq(0o700)
      end

      it 'locks the copy to 0600' do
        expect(File.stat(File.join(copy_dir, described_class::FILE_NAME)).mode & 0o777).to eq(0o600)
      end
    end

    context 'with a given prefix' do
      it 'uses it under Dir.tmpdir' do
        expect(File.basename(copy_dir)).to start_with('bc_temp_copy_')
      end
    end
  end

  describe '.create with a write-ahead log' do
    subject(:copy_dir) { described_class.create(src, 'bc_temp_copy_wal_') }

    include_context 'with a temporary directory'

    let(:src) { File.join(dest, 'cookies.sqlite') }
    let(:scratch) { File.join(dest, 'tmp').tap { |dir| Dir.mkdir(dir) } }

    before do
      File.binwrite(src, 'db bytes')
      allow(Dir).to receive(:tmpdir).and_return(scratch)
    end

    context 'with -wal and -shm files beside the source' do
      let(:wal_copy) { File.join(copy_dir, "#{described_class::FILE_NAME}-wal") }

      before do
        File.binwrite("#{src}-wal", 'wal bytes')
        File.binwrite("#{src}-shm", 'shm bytes')
      end

      it 'copies the WAL under the name SQLite looks for' do
        expect(File.binread(wal_copy)).to eq('wal bytes')
      end

      it 'locks the WAL copy to 0600' do
        expect(File.stat(wal_copy).mode & 0o777).to eq(0o600)
      end

      it 'leaves the -shm index for SQLite to rebuild' do
        expect(Dir.children(copy_dir)).to contain_exactly('cookies.sqlite', 'cookies.sqlite-wal')
      end
    end

    context 'with no -wal file' do
      it 'copies the database alone' do
        expect(Dir.children(copy_dir)).to eq(['cookies.sqlite'])
      end
    end

    context 'when the source cannot be read' do
      before { FileUtils.rm(src) }

      it 'raises and leaves no temp dir behind', :aggregate_failures do
        expect { copy_dir }.to raise_error(Errno::ENOENT)
        expect(Dir.children(scratch)).to be_empty
      end
    end

    context 'when the -wal file cannot be read' do
      before do
        allow(File).to receive(:binread).and_call_original
        allow(File).to receive(:binread).with("#{src}-wal").and_raise(Errno::EACCES)
      end

      it 'raises, rather than reading a stale database, and strands no copy', :aggregate_failures do
        expect { copy_dir }.to raise_error(Errno::EACCES)
        expect(Dir.children(scratch)).to be_empty
      end
    end
  end

  describe '.create when interrupted or outpaced' do
    subject(:copy_dir) { described_class.create(src, 'bc_temp_copy_race_') }

    include_context 'with a temporary directory'

    let(:src) { File.join(dest, 'cookies.sqlite') }
    let(:scratch) { File.join(dest, 'tmp').tap { |dir| Dir.mkdir(dir) } }

    before do
      File.binwrite(src, 'db bytes')
      File.binwrite("#{src}-wal", 'wal bytes')
      allow(Dir).to receive(:tmpdir).and_return(scratch)
    end

    context 'with an interrupt during the copy' do
      before do
        allow(File).to receive(:binread).and_call_original
        allow(File).to receive(:binread).with("#{src}-wal").and_raise(Interrupt)
      end

      it 'passes the interrupt on and leaves no temp dir behind', :aggregate_failures do
        expect { copy_dir }.to raise_error(Interrupt)
        expect(Dir.children(scratch)).to be_empty
      end
    end

    context 'with a database that never stops changing' do
      before do
        allow(File).to receive(:binread).and_wrap_original do |read, path|
          read.call(path).tap { File.write(src, '.', mode: 'a') if path == src }
        end
      end

      it 'gives up and leaves no temp dir behind', :aggregate_failures do
        expect { copy_dir }.to raise_error(/kept changing/)
        expect(Dir.children(scratch)).to be_empty
      end
    end
  end

  describe '.cleanup' do
    subject(:removed) { described_class.cleanup(dir) }

    let(:dir) { described_class.create(src, 'bc_temp_copy_') }
    let(:src) { File.join(Dir.tmpdir, "temp_copy_src3_#{Process.pid}.sqlite") }

    before { File.binwrite(src, 'data') }

    after { FileUtils.rm_f(src) }

    context 'with a copy on disk' do
      it 'removes the directory' do
        removed
        expect(Dir.exist?(dir)).to be false
      end

      it 'leaves no bc temp dir behind' do
        removed
        expect(Dir.glob(File.join(Dir.tmpdir, 'bc_temp_copy_*'))).to be_empty
      end
    end
  end
end

RSpec.describe BandcampDlRb::CookieExtractor::Firefox do
  include_context 'with a temporary directory'

  describe '.profile_dirs' do
    subject(:roots) { described_class.profile_dirs }

    let(:platform) { 'x86_64-linux' }
    let(:xdg_config_home) { nil }

    before do
      stub_const('RUBY_PLATFORM', platform)
      stub_const('ENV', ENV.to_h.except('XDG_CONFIG_HOME').merge({ 'XDG_CONFIG_HOME' => xdg_config_home }.compact))
      allow(Dir).to receive(:home).and_return('/home/test')
    end

    context 'when running on macOS' do
      let(:platform) { 'arm64-darwin23' }
      let(:xdg_config_home) { '/elsewhere/config' }

      it { is_expected.to eq(['/home/test/Library/Application Support/Firefox/Profiles']) }
    end

    context 'when running on Linux' do
      it 'lists the XDG, legacy, Flatpak and Snap roots in that order' do
        expect(roots).to eq(%w[
                              /home/test/.config/mozilla/firefox
                              /home/test/.mozilla/firefox
                              /home/test/.var/app/org.mozilla.firefox/config/mozilla/firefox
                              /home/test/.var/app/org.mozilla.firefox/.mozilla/firefox
                              /home/test/snap/firefox/common/.mozilla/firefox
                            ])
      end
    end

    context 'with XDG_CONFIG_HOME set' do
      let(:xdg_config_home) { '/elsewhere/config' }

      it { expect(roots.first).to eq('/elsewhere/config/mozilla/firefox') }
    end

    context 'with XDG_CONFIG_HOME empty' do
      let(:xdg_config_home) { '' }

      it { expect(roots.first).to eq('/home/test/.config/mozilla/firefox') }
    end

    context 'with XDG_CONFIG_HOME relative' do
      let(:xdg_config_home) { 'config' }

      it { expect(roots.first).to eq('/home/test/.config/mozilla/firefox') }
    end
  end

  describe '.find' do
    subject(:identity) { described_class.find(dest) }

    def build_profile(name)
      profile = File.join(dest, name)
      FileUtils.mkdir_p(profile)
      db = SQLite3::Database.new(File.join(profile, described_class::COOKIE_DB))
      db.execute_batch 'CREATE TABLE moz_cookies (name TEXT, value TEXT, host TEXT);'
      db
    end

    def add_cookie(db, name:, value:, host: '.bandcamp.com')
      db.execute('INSERT INTO moz_cookies (name, value, host) VALUES (?, ?, ?)', [name, value, host])
    end

    def last_written(profile, seconds_ago, file: described_class::COOKIE_DB)
      time = Time.now - seconds_ago
      File.utime(time, time, File.join(dest, profile, file))
    end

    def log_in_profile(name, value, seconds_ago:)
      db = build_profile(name)
      add_cookie(db, name: 'identity', value: value)
      db.close
      last_written(name, seconds_ago)
    end

    context 'with a single profile holding the cookie' do
      it 'returns the value' do
        db = build_profile('abc.default-release')
        add_cookie(db, name: 'identity', value: 'FF-VALUE-123')
        db.close

        expect(identity).to eq('FF-VALUE-123')
      end
    end

    context 'with several profiles' do
      it 'passes over one without the cookie' do
        first = build_profile('one.default')
        add_cookie(first, name: 'session', value: 'x', host: '.example.com')
        first.close

        second = build_profile('two.default-release')
        add_cookie(second, name: 'identity', value: 'FF-VALUE-456')
        second.close

        expect(identity).to eq('FF-VALUE-456')
      end
    end

    context 'with several logged-in profiles' do
      before do
        log_in_profile('a.leftover', 'LEFTOVER', seconds_ago: 3600)
        log_in_profile('z.live', 'LIVE', seconds_ago: 60)
      end

      it { is_expected.to eq('LIVE') }
    end

    context 'with the latest write still in a WAL' do
      let(:db) { build_profile('z.live') }

      before do
        log_in_profile('a.other', 'OTHER', seconds_ago: 600)
        db.execute('PRAGMA journal_mode=WAL')
        add_cookie(db, name: 'identity', value: 'LIVE')
        last_written('z.live', 3600)
        last_written('z.live', 60, file: "#{described_class::COOKIE_DB}-wal")
      end

      after { db.close }

      it { is_expected.to eq('LIVE') }
    end

    %w[.evilbandcamp.com bandcamp.com.attacker.example].each do |host|
      context "with the cookie only on #{host}" do
        before do
          db = build_profile('abc.default-release')
          add_cookie(db, name: 'identity', value: 'look-alike', host: host)
          db.close
        end

        it { is_expected.to be_nil }
      end
    end

    ['bandcamp.com', 'www.bandcamp.com'].each do |host|
      context "with the cookie on #{host}" do
        before do
          db = build_profile('abc.default-release')
          add_cookie(db, name: 'identity', value: 'FOUND', host: host)
          db.close
        end

        it { is_expected.to eq('FOUND') }
      end
    end

    ['cfg[work]', 'cfg{work}'].each do |name|
      context "with a profile root named #{name}" do
        subject(:identity) { described_class.find(File.join(dest, name)) }

        before { log_in_profile("#{name}/abc.default-release", 'FOUND', seconds_ago: 0) }

        it { is_expected.to eq('FOUND') }
      end
    end

    context 'when opening the copy' do
      before { log_in_profile('abc.default-release', 'FOUND', seconds_ago: 0) }

      it 'asks SQLite for a read-only handle' do
        allow(SQLite3::Database).to receive(:new).and_call_original
        identity
        expect(SQLite3::Database).to have_received(:new).with(end_with('cookies.sqlite'), readonly: true)
      end
    end

    context 'with the cookie on another host' do
      it 'ignores it' do
        db = build_profile('abc.default-release')
        add_cookie(db, name: 'identity', value: 'OTHER-SITE', host: '.example.com')
        db.close

        expect(identity).to be_nil
      end
    end

    context 'with no profiles at all' do
      it { is_expected.to be_nil }
    end

    context 'with an unreadable profile' do
      it 'skips it and returns nil' do
        broken = File.join(dest, 'broken.default')
        FileUtils.mkdir_p(broken)
        File.binwrite(File.join(broken, described_class::COOKIE_DB), 'not a sqlite db')

        expect(identity).to be_nil
      end
    end

    context 'with a readable profile' do
      it 'removes its private temp copy' do
        db = build_profile('abc.default-release')
        add_cookie(db, name: 'identity', value: 'FF-VALUE-123')
        db.close
        stale = Dir.glob(File.join(Dir.tmpdir, 'bc_*'))

        identity

        expect(Dir.glob(File.join(Dir.tmpdir, 'bc_*'))).to match_array(stale)
      end
    end

    context 'with a profile it cannot read' do
      it 'removes its private temp copy' do
        broken = File.join(dest, 'broken.default')
        FileUtils.mkdir_p(broken)
        File.binwrite(File.join(broken, described_class::COOKIE_DB), 'not a sqlite db')
        stale = Dir.glob(File.join(Dir.tmpdir, 'bc_*'))

        identity

        expect(Dir.glob(File.join(Dir.tmpdir, 'bc_*'))).to match_array(stale)
      end
    end

    context 'with a WAL-mode database' do
      let(:cookie_db) { File.join(dest, 'abc.default-release', described_class::COOKIE_DB) }
      let(:db) { build_profile('abc.default-release') }

      after { db.close unless db.closed? }

      # With auto-checkpoint off, later writes stay in the WAL.
      def switch_to_wal
        db.execute('PRAGMA journal_mode=WAL')
        db.execute('PRAGMA wal_autocheckpoint=0')
      end

      def main_file_only(sql)
        main_only = File.join(dest, 'main-only.sqlite')
        FileUtils.cp(cookie_db, main_only)
        copy = SQLite3::Database.new(main_only, readonly: true)
        copy.get_first_value(sql).tap { copy.close }
      end

      def after_read(number)
        reads = 0
        allow(File).to receive(:binread).and_wrap_original do |read, path|
          read.call(path).tap { yield if (reads += 1) == number }
        end
      end

      context 'with a fresh login only in the WAL' do
        before do
          switch_to_wal
          add_cookie(db, name: 'identity', value: 'WAL-ONLY')
        end

        it 'has a main file without the row' do
          expect(main_file_only('SELECT COUNT(*) FROM moz_cookies')).to eq(0)
        end

        it 'returns the value' do
          expect(identity).to eq('WAL-ONLY')
        end

        it 'leaves the profile untouched' do
          files = [cookie_db, "#{cookie_db}-wal"]
          expect { identity }.not_to(change { files.map { |file| File.binread(file) } })
        end

        it 'removes its private temp copy' do
          scratch = File.join(dest, 'tmp')
          Dir.mkdir(scratch)
          allow(Dir).to receive(:tmpdir).and_return(scratch)

          identity

          expect(Dir.children(scratch)).to be_empty
        end
      end

      context 'with a newer login in the WAL than in the main file' do
        before do
          add_cookie(db, name: 'identity', value: 'STALE')
          switch_to_wal
          db.execute("UPDATE moz_cookies SET value = 'FRESH'")
        end

        it 'has a main file holding the older value' do
          expect(main_file_only('SELECT value FROM moz_cookies')).to eq('STALE')
        end

        it 'returns the newer value' do
          expect(identity).to eq('FRESH')
        end
      end

      context 'with a logout only in the WAL' do
        before do
          add_cookie(db, name: 'identity', value: 'LOGGED-OUT')
          switch_to_wal
          db.execute('DELETE FROM moz_cookies')
        end

        it 'has a main file still logged in' do
          expect(main_file_only('SELECT value FROM moz_cookies')).to eq('LOGGED-OUT')
        end

        it { is_expected.to be_nil }
      end

      context 'with Firefox closed, leaving no WAL file' do
        before do
          switch_to_wal
          add_cookie(db, name: 'identity', value: 'CHECKPOINTED')
          db.close
        end

        it 'has no WAL file left' do
          expect(File).not_to exist("#{cookie_db}-wal")
        end

        it 'returns the value' do
          expect(identity).to eq('CHECKPOINTED')
        end
      end

      context 'with a half-written last change in the WAL' do
        before do
          switch_to_wal
          add_cookie(db, name: 'identity', value: 'OLD')
          db.execute("UPDATE moz_cookies SET value = 'NEW'")
          wal = File.binread("#{cookie_db}-wal")
          allow(File).to receive(:binread).and_call_original
          allow(File).to receive(:binread).with("#{cookie_db}-wal").and_return(wal[0...-100])
        end

        it { is_expected.to eq('OLD') }
      end

      context 'with a checkpoint while the files are being copied' do
        before do
          add_cookie(db, name: 'identity', value: 'STALE')
          switch_to_wal
          db.execute("UPDATE moz_cookies SET value = 'FRESH'")
        end

        it 'returns the value that was only in the WAL' do
          after_read(1) { db.execute('PRAGMA wal_checkpoint(TRUNCATE)') }
          expect(identity).to eq('FRESH')
        end

        it 'returns a value written just before the checkpoint' do
          after_read(1) do
            db.execute("UPDATE moz_cookies SET value = 'NEWEST'")
            db.execute('PRAGMA wal_checkpoint(TRUNCATE)')
          end
          expect(identity).to eq('NEWEST')
        end

        it 'drops an already copied WAL if Firefox then closes' do
          after_read(2) do
            db.execute("UPDATE moz_cookies SET value = 'NEWEST'")
            db.close
          end
          expect(identity).to eq('NEWEST')
        end
      end
    end

    context 'without an explicit profile root' do
      subject(:identity) { described_class.find }

      let(:platform) { 'x86_64-linux' }
      let(:xdg_config_home) { nil }

      before do
        stub_const('RUBY_PLATFORM', platform)
        stub_const('ENV', ENV.to_h.except('XDG_CONFIG_HOME').merge({ 'XDG_CONFIG_HOME' => xdg_config_home }.compact))
        allow(Dir).to receive(:home).and_return(dest)
      end

      def log_in(root, value, seconds_ago: 0)
        log_in_profile(File.join(root, 'abc.default-release'), value, seconds_ago: seconds_ago)
      end

      [
        '.config/mozilla/firefox',
        '.mozilla/firefox',
        '.var/app/org.mozilla.firefox/config/mozilla/firefox',
        '.var/app/org.mozilla.firefox/.mozilla/firefox',
        'snap/firefox/common/.mozilla/firefox'
      ].each do |root|
        context "with a profile under ~/#{root}" do
          before { log_in(root, 'FOUND') }

          it { is_expected.to eq('FOUND') }
        end
      end

      context 'with a profile under a custom XDG_CONFIG_HOME' do
        let(:xdg_config_home) { File.join(dest, 'custom-config') }

        before { log_in('custom-config/mozilla/firefox', 'CUSTOM') }

        it { is_expected.to eq('CUSTOM') }
      end

      [
        ['.config/mozilla/firefox', '.mozilla/firefox'],
        ['.mozilla/firefox', '.config/mozilla/firefox'],
        ['.mozilla/firefox', 'snap/firefox/common/.mozilla/firefox']
      ].each do |leftover, live|
        context "with a leftover login in ~/#{leftover} and a live one in ~/#{live}" do
          before do
            log_in(leftover, 'LEFTOVER', seconds_ago: 3600)
            log_in(live, 'LIVE', seconds_ago: 60)
          end

          it { is_expected.to eq('LIVE') }
        end
      end

      context 'with an XDG profile that is not logged in' do
        before do
          build_profile('.config/mozilla/firefox/new.default').close
          log_in('.mozilla/firefox', 'LEGACY')
        end

        it { is_expected.to eq('LEGACY') }
      end

      context 'with no Firefox installed' do
        it { is_expected.to be_nil }
      end

      context 'when running on macOS' do
        let(:platform) { 'arm64-darwin23' }

        before { log_in('Library/Application Support/Firefox/Profiles', 'MAC') }

        it { is_expected.to eq('MAC') }
      end
    end
  end
end

RSpec.describe BandcampDlRb::CookieExtractor::Safari do
  include_context 'with a temporary directory'

  def build_cookie(url, name, value)
    parts = [cstring(url), cstring(name), cstring('/'), cstring(value)]
    offsets = string_offsets(parts)
    body = +[offsets.last + parts.last.bytesize].pack('V')
    body += cookie_header(offsets)
    body += parts.join
    body
  end

  def string_offsets(parts)
    positions = [45]
    parts[0..-2].each { |part| positions << (positions.last + part.bytesize) }
    positions
  end

  def cookie_header(offsets)
    result = +[0].pack('V')
    result += "\x00".b + "\x00\x00\x00\x00".b
    result += offsets.map { |o| [o].pack('N') }.join
    result += [0, 0].pack('Q>Q>')
    result
  end

  def cstring(str)
    str.b + "\x00".b
  end

  def build_file(cookies)
    page = "\x00\x00\x01\x00".b + [cookies.length].pack('V')
    page += cookie_offsets(cookies).map { |o| [o].pack('V') }.join
    page += cookies.join

    'cook'.b + [1].pack('N') + [12].pack('N') + page
  end

  def cookie_offsets(cookies)
    position = 8 + (cookies.length * 4)
    cookies.map do |cookie|
      offset = position
      position += cookie.bytesize
      offset
    end
  end

  describe '.cookies_path' do
    subject(:path) { described_class.cookies_path }

    let(:modern) { '/Users/test/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies' }
    let(:legacy) { '/Users/test/Library/Cookies/Cookies.binarycookies' }

    before do
      allow(Dir).to receive(:home).and_return('/Users/test')
      allow(File).to receive(:exist?).and_call_original
    end

    context 'with the sandbox container present' do
      before do
        allow(File).to receive(:exist?).with(modern).and_return(true)
        allow(File).to receive(:exist?).with(legacy).and_return(false)
      end

      it 'prefers the container path' do
        expect(path).to eq(modern)
      end
    end

    context 'with neither path present' do
      before do
        allow(File).to receive(:exist?).with(modern).and_return(false)
        allow(File).to receive(:exist?).with(legacy).and_return(false)
      end

      it 'falls back to the legacy path' do
        expect(path).to eq(legacy)
      end
    end
  end

  describe '.find' do
    subject(:identity) { described_class.find(path) }

    context 'with an identity cookie in the file' do
      let(:path) { File.join(dest, 'Cookies.binarycookies') }

      before { File.binwrite(path, build_file([build_cookie('https://bandcamp.com', 'identity', 'SAFARI-IDENTITY')])) }

      it { is_expected.to eq('SAFARI-IDENTITY') }
    end

    context 'with no identity cookie in the file' do
      let(:path) { File.join(dest, 'Cookies.binarycookies') }

      before { File.binwrite(path, build_file([build_cookie('https://example.com', 'session', 'nope')])) }

      it { is_expected.to be_nil }
    end

    context 'when the file does not exist' do
      let(:path) { '/nonexistent/Cookies.binarycookies' }

      it { is_expected.to be_nil }
    end

    context 'when the file cannot be read' do
      let(:path) { File.join(dest, 'Cookies.binarycookies') }

      before do
        File.binwrite(path, 'unused')
        allow(File).to receive(:binread).and_call_original
        allow(File).to receive(:binread).with(path).and_raise(StandardError, 'permission denied')
      end

      it { is_expected.to be_nil }
    end
  end

  describe '#parse' do
    subject(:identity) { described_class.new(path).parse(data) }

    let(:path) { File.join(dest, 'Cookies.binarycookies') }

    context 'with a bandcamp identity cookie' do
      let(:data) { build_file([build_cookie('https://bandcamp.com', 'identity', 'SAFARI-IDENTITY')]) }

      it { is_expected.to eq('SAFARI-IDENTITY') }
    end

    context 'with an identity cookie on another host' do
      let(:data) { build_file([build_cookie('https://other.example', 'identity', 'UNUSED')]) }

      it { is_expected.to be_nil }
    end

    %w[.evilbandcamp.com bandcamp.com.attacker.example].each do |host|
      context "with an identity cookie on #{host}" do
        let(:data) { build_file([build_cookie(host, 'identity', 'UNUSED')]) }

        it { is_expected.to be_nil }
      end
    end

    ['.bandcamp.com', 'bandcamp.com', 'www.bandcamp.com'].each do |host|
      context "with the bare domain #{host}" do
        let(:data) { build_file([build_cookie(host, 'identity', 'SAFARI-IDENTITY')]) }

        it { is_expected.to eq('SAFARI-IDENTITY') }
      end
    end

    context 'with a bandcamp cookie that is not the identity cookie' do
      let(:data) { build_file([build_cookie('https://bandcamp.com', 'session', 'UNUSED')]) }

      it { is_expected.to be_nil }
    end

    context 'with the identity cookie behind another cookie' do
      let(:data) do
        build_file([
                     build_cookie('https://bandcamp.com', 'other', 'UNUSED'),
                     build_cookie('https://bandcamp.com', 'identity', 'SAFARI-IDENTITY')
                   ])
      end

      it { is_expected.to eq('SAFARI-IDENTITY') }
    end

    context 'with malformed bytes' do
      let(:data) { 'not a cookie file at all' }

      it { is_expected.to be_nil }
    end

    context 'with a nil payload' do
      let(:data) { nil }

      it { is_expected.to be_nil }
    end
  end
end

RSpec.describe BandcampDlRb::CookieExtractor do
  include_context 'with a temporary directory'

  describe '.get_identity_cookie' do
    subject(:identity) { described_class.get_identity_cookie(browser, cookie_file) }

    let(:browser) { 'auto' }
    let(:cookie_file) { nil }

    before do
      allow(BandcampDlRb::CookieExtractor::Firefox).to receive(:find).and_return(nil)
      allow(BandcampDlRb::CookieExtractor::Safari).to receive(:find).and_return(nil)
    end

    context 'with a raw cookie value' do
      let(:cookie_file) { 'my-raw-cookie' }

      it 'uses it verbatim' do
        expect(identity).to eq('my-raw-cookie')
      end
    end

    context 'with a cookies.txt file' do
      let(:cookie_file) { File.join(dest, 'cookies.txt') }
      let(:lines) { [BandcampFixtures.cookie_line('identity', 'file-cookie-value')] }

      before { File.write(cookie_file, "#{lines.join("\n")}\n") }

      it 'reads the identity cookie' do
        expect(identity).to eq('file-cookie-value')
      end
    end

    context 'with a cookies.txt file holding no identity cookie' do
      let(:cookie_file) { File.join(dest, 'cookies.txt') }

      before { File.write(cookie_file, "#{BandcampFixtures.cookie_line('session', 'v')}\n") }

      it 'answers nil' do
        expect(identity).to be_nil
      end
    end

    context 'with a cookie file that does not exist' do
      let(:cookie_file) { '/nonexistent/cookies.txt' }

      it 'answers nil' do
        expect(identity).to be_nil
      end
    end

    context 'with browser set to firefox' do
      let(:browser) { 'firefox' }

      it 'reads the cookie from firefox' do
        allow(BandcampDlRb::CookieExtractor::Firefox).to receive(:find).and_return('ff-cookie')
        expect(identity).to eq('ff-cookie')
      end
    end

    context 'with browser set to safari' do
      let(:browser) { 'safari' }

      it 'reads the cookie from safari' do
        allow(BandcampDlRb::CookieExtractor::Safari).to receive(:find).and_return('safari-cookie')
        expect(identity).to eq('safari-cookie')
      end
    end

    context 'with an unrecognised browser' do
      let(:browser) { 'netscape' }

      it 'answers nil' do
        expect(identity).to be_nil
      end

      it 'does not search Firefox' do
        identity
        expect(BandcampDlRb::CookieExtractor::Firefox).not_to have_received(:find)
      end

      it 'does not search Safari' do
        identity
        expect(BandcampDlRb::CookieExtractor::Safari).not_to have_received(:find)
      end
    end

    context 'with browser set to auto' do
      before do
        allow(BandcampDlRb::CookieExtractor::Firefox).to receive(:find).and_return(firefox_cookie)
        allow(BandcampDlRb::CookieExtractor::Safari).to receive(:find).and_return(safari_cookie)
      end

      let(:firefox_cookie) { nil }
      let(:safari_cookie) { nil }

      context 'when Firefox has the cookie' do
        let(:firefox_cookie) { 'ff-cookie' }

        it 'takes the Firefox cookie' do
          expect(identity).to eq('ff-cookie')
        end

        it 'does not ask Safari' do
          identity
          expect(BandcampDlRb::CookieExtractor::Safari).not_to have_received(:find)
        end
      end

      context 'when only Safari has the cookie' do
        let(:safari_cookie) { 'safari-cookie' }

        it 'falls through to the Safari cookie' do
          expect(identity).to eq('safari-cookie')
        end
      end

      context 'when neither browser has the cookie' do
        it 'answers nil' do
          expect(identity).to be_nil
        end
      end
    end
  end
end
