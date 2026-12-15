# frozen_string_literal: true

module BandcampDlRb
  # Chooses the directory an item downloads into. Artist/Title does not identify
  # a release (a title track and its album share it, as do names that sanitize
  # alike), so each directory records what it holds in a marker file and any
  # other release goes to a sibling named "Title [<id>]".
  #
  # A directory without a marker is open to every item: nothing says which
  # release a pre-marker library folder holds, and guessing wrong would download
  # it a second time.
  module AlbumClaim
    MARKER = '.bandcamp-item.json'
    MARKER_FIELDS = %w[sale_item_type sale_item_id tralbum_type tralbum_id].freeze
    # The tralbum comes first: it names the release, so an album bought twice is
    # stored once. The sale item is the fallback.
    ID_KINDS = %w[tralbum sale_item].freeze

    @mutex = Mutex.new
    @released = ConditionVariable.new
    # Directories parallel workers are downloading into: thread => [dir, ids].
    @claims = {}

    class << self
      # Returns the directory for +item+, creating it. When there is something
      # to download it is reserved for the calling thread until #release.
      def acquire(item, base_dir, force: false)
        ids = identities(item)
        return base_dir.tap { FileUtils.mkdir_p(base_dir) } if ids.empty?

        suffix = " [#{Utils.sanitize_path(ids.first.last)}]"
        # A release already stored under its suffix stays there, even if the
        # plain name has since been freed up.
        own = base_dir + suffix
        start = identities(read_marker(own)).intersect?(ids) ? own : base_dir
        @mutex.synchronize { settle(start, suffix, ids, force) }
      end

      def release
        @mutex.synchronize { @released.broadcast if @claims.delete(Thread.current) }
      end

      # Records +item+ as what +dir+ holds. Best effort: a directory without a
      # marker is merely treated like one from an older library.
      def mark(dir, item)
        return if identities(item).empty?

        File.write(File.join(dir, MARKER), JSON.generate(item.slice(*MARKER_FIELDS).compact))
      rescue SystemCallError => e
        BandcampDlRb.log "    Could not write item marker: #{e.message}"
      end

      private

      def settle(dir, suffix, ids, force)
        loop do
          FileUtils.mkdir_p(dir)
          next dir += suffix if foreign?(dir, ids)
          return dir if !force && Downloader.album_exists?(dir)

          holder = holder_of(dir)
          return claim(dir, ids) unless holder

          # The same release bought twice: wait for the first, then look again.
          next @released.wait(@mutex) if holder.intersect?(ids)

          dir += suffix
        end
      end

      def claim(dir, ids)
        @claims[Thread.current] = [dir, ids]
        dir
      end

      # File.identical? rather than string equality, so names differing only in
      # case are one directory where the filesystem says they are.
      def holder_of(dir)
        @claims.values.find { |path, _ids| File.identical?(path, dir) }&.last
      end

      def foreign?(dir, ids)
        held = identities(read_marker(dir))
        held.any? && !held.intersect?(ids)
      end

      def identities(source)
        ID_KINDS.filter_map do |kind|
          type, id = source.values_at("#{kind}_type", "#{kind}_id")
          [kind, "#{type}#{id}"] if type && id
        end
      end

      def read_marker(dir)
        data = JSON.parse(File.read(File.join(dir, MARKER)))
        data.is_a?(Hash) ? data : {}
      rescue SystemCallError, JSON::ParserError
        {}
      end
    end
  end
end
