# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'

module BandcampDlRb
  class CookieExtractor
    module TempCopy
      FILE_NAME = 'cookies.sqlite'

      def self.create(src, prefix)
        dir = Dir.mktmpdir(prefix)
        tmp = File.join(dir, FILE_NAME)
        copy(src, tmp)
        copy_wal(src, tmp)
        dir
      rescue StandardError
        cleanup(dir)
        raise
      end

      # Uncheckpointed writes exist only in the -wal file. SQLite rebuilds -shm itself.
      def self.copy_wal(src, tmp)
        copy("#{src}-wal", "#{tmp}-wal")
      rescue Errno::ENOENT
        # No log: the browser is closed, or has just checkpointed it.
      end

      def self.copy(src, dest)
        data = File.binread(src)
        File.open(dest, 'wb', 0o600) { |f| f.write(data) }
      end
      private_class_method :copy_wal, :copy

      def self.cleanup(dir)
        FileUtils.rm_rf(dir) if dir
      end
    end
  end
end
