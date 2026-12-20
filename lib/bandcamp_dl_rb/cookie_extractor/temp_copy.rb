# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'

module BandcampDlRb
  class CookieExtractor
    module TempCopy
      FILE_NAME = 'cookies.sqlite'
      COPY_ATTEMPTS = 3

      def self.create(src, prefix)
        dir = Dir.mktmpdir(prefix)
        copy_consistently(src, File.join(dir, FILE_NAME))
        complete = true
        dir
      ensure
        cleanup(dir) unless complete
      end

      # An unchanged database means no checkpoint ran while its WAL was copied.
      def self.copy_consistently(src, tmp)
        COPY_ATTEMPTS.times do
          copy(src, tmp)
          copy_wal(src, tmp)
          return if File.binread(src) == File.binread(tmp)
        end
        raise "#{src} kept changing while being copied"
      end

      # Uncheckpointed writes exist only in the -wal file. SQLite rebuilds -shm itself.
      def self.copy_wal(src, tmp)
        FileUtils.rm_f("#{tmp}-wal")
        copy("#{src}-wal", "#{tmp}-wal")
      rescue Errno::ENOENT
        # No log: the browser is closed, or has just checkpointed it.
      end

      def self.copy(src, dest)
        data = File.binread(src)
        File.open(dest, 'wb', 0o600) { |f| f.write(data) }
      end
      private_class_method :copy_consistently, :copy_wal, :copy

      def self.cleanup(dir)
        FileUtils.rm_rf(dir) if dir
      end
    end
  end
end
