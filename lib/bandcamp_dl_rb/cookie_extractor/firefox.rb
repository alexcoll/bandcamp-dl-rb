# frozen_string_literal: true

require 'sqlite3'

module BandcampDlRb
  class CookieExtractor
    class Firefox
      COOKIE_DB = 'cookies.sqlite'
      IDENTITY_SQL = "SELECT value FROM moz_cookies WHERE name = 'identity' " \
                     "AND (host = 'bandcamp.com' OR host LIKE '%.bandcamp.com') LIMIT 1"

      # Relative to the home directory. Flatpak installs may use either layout;
      # Snap installs ignore the XDG one.
      LINUX_HOME_ROOTS = [
        '.mozilla/firefox',
        '.var/app/org.mozilla.firefox/config/mozilla/firefox',
        '.var/app/org.mozilla.firefox/.mozilla/firefox',
        'snap/firefox/common/.mozilla/firefox'
      ].freeze

      def self.profile_dirs
        case RUBY_PLATFORM
        when /darwin/
          [File.join(Dir.home, 'Library/Application Support/Firefox/Profiles')]
        else
          [xdg_profile_dir, *LINUX_HOME_ROOTS.map { |root| File.join(Dir.home, root) }]
        end
      end

      def self.xdg_profile_dir
        config = ENV.fetch('XDG_CONFIG_HOME', '')
        # The XDG spec says to ignore an empty or relative value.
        config = File.join(Dir.home, '.config') unless config.start_with?('/')
        File.join(config, 'mozilla/firefox')
      end
      private_class_method :xdg_profile_dir

      def self.find(profile_root = nil)
        new(profile_root).find
      end

      def initialize(profile_root = nil)
        @profile_root = profile_root
      end

      def find
        profiles.each do |profile|
          value = read_cookie(cookie_path_for(profile))
          return value unless value.nil?
        end
        nil
      end

      private

      def profiles
        found = profile_roots.flat_map do |root|
          Dir.glob('*', base: root).map { |name| File.join(root, name) }
        end
        found.sort_by.with_index { |profile, index| [-last_written(profile).to_r, index] }
      end

      def last_written(profile)
        database = cookie_path_for(profile)
        [modified_at(database), modified_at("#{database}-wal")].max
      end

      def modified_at(file)
        File.mtime(file)
      rescue SystemCallError
        Time.at(0)
      end

      def profile_roots
        @profile_root ? [@profile_root] : self.class.profile_dirs
      end

      def cookie_path_for(profile)
        File.join(profile, COOKIE_DB)
      end

      def read_cookie(cookie_path)
        return nil unless File.exist?(cookie_path)

        dir = TempCopy.create(cookie_path, 'bc_firefox_cookies_')
        value = query_identity(File.join(dir, TempCopy::FILE_NAME))
        present?(value) ? value : nil
      rescue StandardError => e
        BandcampDlRb.log_verbose "  Firefox cookie read error: #{e.message}"
        nil
      ensure
        TempCopy.cleanup(dir)
      end

      def query_identity(tmp)
        db = SQLite3::Database.new(tmp, readonly: true)
        value = db.get_first_value(IDENTITY_SQL)
        db.close
        value
      end

      def present?(value)
        !value.nil? && !value.empty?
      end
    end
  end
end
