# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'

module BandcampDlRb
  class CookieExtractor
    # Creates and cleans up private temp copies of browser cookie DBs.
    module TempCopy
      FILE_NAME = 'cookies.sqlite'

      # Returns the path to a directory holding a private 0600 copy of src and,
      # if it has one, its write-ahead log.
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

      # Writes not yet checkpointed into the database are only in its -wal file,
      # which SQLite replays when the copy is opened. It rebuilds the -shm index
      # itself, so that one is not copied.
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

      # Removes a temp directory created by .create, if any.
      def self.cleanup(dir)
        FileUtils.rm_rf(dir) if dir
      end
    end
  end
end
