# frozen_string_literal: true

module BandcampDlRb
  # The sync state file: what happened to each item, merged across runs. It is
  # informational only -- nothing reads it to decide what to download. The
  # format is documented in the README.
  #
  # last_sync, username, item_count and item_ids are the keys releases up to
  # 1.5.1 wrote. Removing or retyping one is an incompatible change, which
  # takes a MAJOR version.
  class SyncState
    IN_LIBRARY = %i[downloaded skipped].freeze

    def initialize(path)
      @path = path
    end

    # Merges one run's +results+ ({ item key => result }) into the file. Only a
    # +full+ run, one over the whole collection, replaces last_full_sync.
    # Filesystem trouble is logged, not raised: the downloads are already done.
    def record(results, username:, include_hidden:, full:)
      # Renaming over a device such as /dev/null would replace it.
      return log_not_saved('not a regular file') if File.exist?(@path) && !File.file?(@path)

      FileUtils.mkdir_p(File.dirname(@path))
      # Resolved so that a symlinked state file stays a symlink.
      target = File.realdirpath(@path)
      state = load_state(target)
      merge(state, results, username)
      state['last_full_sync'] = full_sync_entry(state, results.length, include_hidden) if full
      write_atomically(target, state)
      BandcampDlRb.log "\nSync state saved to #{@path}"
    rescue SystemCallError => e
      log_not_saved(e.message)
    end

    private

    def log_not_saved(reason)
      BandcampDlRb.log "\nCould not save sync state to #{@path}: #{reason}"
    end

    # item_ids is what is in the library: an id joins when its item downloads or
    # is skipped as present, and leaves when an attempt on it does not.
    def merge(state, results, username)
      now = Time.now.iso8601
      results.each { |key, result| state['items'][key] = { 'result' => result.to_s, 'at' => now } }
      present, absent = results.keys.partition { |key| IN_LIBRARY.include?(results[key]) }
      ids = (state['item_ids'] | present) - absent
      state.merge!('last_sync' => now, 'username' => username, 'item_count' => ids.length, 'item_ids' => ids)
    end

    def full_sync_entry(state, item_count, include_hidden)
      { 'at' => state['last_sync'], 'username' => state['username'],
        'include_hidden' => include_hidden, 'item_count' => item_count }
    end

    def load_state(path)
      empty = { 'last_sync' => nil, 'username' => nil, 'item_count' => 0, 'item_ids' => [], 'items' => {} }
      return empty unless File.exist?(path)

      data = parse(File.read(path, encoding: Encoding::UTF_8))
      # A file from 1.5.1 or earlier has no 'items'; the empty one supplies it.
      return empty.merge(data) if state?(data)

      set_aside(path)
      empty
    end

    def parse(text)
      JSON.parse(text) if text.valid_encoding?
    rescue JSON::ParserError
      nil
    end

    def state?(data)
      data.is_a?(Hash) && data['item_ids'].is_a?(Array) && data.fetch('items', {}).is_a?(Hash)
    end

    def set_aside(path)
      backup = "#{path}.corrupt"
      File.rename(path, backup)
      BandcampDlRb.log "\nUnrecognized sync state file moved to #{backup}"
    end

    # A rename within one directory is atomic, so an interrupted or failed
    # write leaves the previous file as it was.
    def write_atomically(path, state)
      temp = "#{path}.#{Process.pid}.tmp"
      File.write(temp, JSON.pretty_generate(state))
      File.rename(temp, path)
    ensure
      FileUtils.rm_f(temp) if temp
    end
  end
end
