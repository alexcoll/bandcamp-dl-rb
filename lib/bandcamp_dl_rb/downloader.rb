# frozen_string_literal: true

module BandcampDlRb
  # Downloads Bandcamp purchase items (single tracks or zip albums) and
  # organizes them into an Artist/Album directory layout for Plex.
  class Downloader
    USER_AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36'
    AUDIO_EXTENSIONS = /\.(flac|mp3|wav|m4a|aiff|ogg)$/i
    COVER_EXTENSIONS = /\.(jpe?g|png)$/i
    COVER_CDN = 'https://f4.bcbits.com/img/a%s_10.jpg'
    WRITE_BUFFER_SIZE = 1024 * 1024

    def self.download_file(client, url, dest_path, max_retries: 3, progress: nil)
      progress ||= Progress::Null.new
      max_retries.times do |attempt|
        # A retry restarts the transfer from zero, so the bar must too;
        # otherwise a second attempt would report a byte count that is the sum
        # of both attempts and could exceed the total.
        progress.reset
        result = stream_download(client, url, dest_path, progress: progress)

        return true if result == true

        if result.is_a?(String)
          url = result
          next
        end

        BandcampDlRb.log_verbose "    Download error on attempt #{attempt + 1}"
        sleep(2**attempt)
      end
      false
    end

    # Streams a download to +dest_path+ without buffering the body in memory.
    # Returns +true+ on success, the redirect location when the server replies
    # with a redirect, or +nil+ on failure.
    def self.stream_download(client, url, dest_path, progress: nil)
      progress ||= Progress::Null.new
      uri = URI.parse(url)
      outcome = nil
      Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, read_timeout: 120) do |http|
        http.request(download_request(client, uri)) do |resp|
          outcome = download_outcome(resp, dest_path, progress)
        end
      end
      outcome
    rescue StandardError => e
      BandcampDlRb.log_verbose "    Download error: #{e.message}"
      nil
    end

    def self.download_request(client, uri)
      req = Net::HTTP::Get.new(uri)
      req['Cookie'] = "identity=#{client.identity}" if BandcampDlRb.download_host?(uri.hostname)
      req['User-Agent'] = USER_AGENT
      req
    end

    def self.download_outcome(resp, dest_path, progress)
      return resp['location'] if redirect_to?(resp)
      return write_stream(resp, dest_path, progress) if success_response?(resp)

      nil
    end

    # Accumulates read_body chunks (Net::HTTP yields ~16KB) and writes them to
    # disk in WRITE_BUFFER_SIZE batches so large downloads don't incur tens of
    # thousands of tiny write syscalls.
    #
    # The progress handle is advanced as each chunk arrives rather than as each
    # batch is flushed: bytes are buffered before reaching the disk, so
    # reporting at flush time would make the bar stall for a second at a time
    # on any transfer faster than the buffer fills.
    def self.write_stream(resp, dest_path, progress = Progress::Null.new)
      File.open(dest_path, 'wb') do |file|
        buffer = +''
        resp.read_body do |chunk|
          progress.advance(chunk.bytesize)
          buffer << chunk
          next if buffer.bytesize < WRITE_BUFFER_SIZE

          file.write(buffer)
          buffer.clear
        end
        file.write(buffer) unless buffer.empty?
      end
      true
    end

    # Determines the byte size of a remote download without saving it, by
    # requesting a single byte (Range) and reading the total from the
    # Content-Range header. Some download servers reject HEAD requests, so a
    # ranged GET is used instead. Returns nil when the size cannot be
    # determined.
    def self.download_size(client, url, max_redirects: 5)
      max_redirects.times do
        resp = perform_size_check(client, url)
        return nil unless resp

        return total_from_content_range(resp) if partial_content?(resp)
        return resp['content-length']&.to_i if success_response?(resp)
        return nil unless redirect_to?(resp)

        url = resp['location']
      end
      nil
    end

    def self.partial_content?(resp)
      resp.is_a?(Net::HTTPPartialContent)
    end

    def self.total_from_content_range(resp)
      range = resp['content-range']
      return nil unless range

      range.split('/').last.to_i
    end

    def self.perform_size_check(client, url)
      uri = URI.parse(url)
      Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 30, read_timeout: 60) do |http|
        req = Net::HTTP::Get.new(uri)
        req['Cookie'] = "identity=#{client.identity}" if BandcampDlRb.download_host?(uri.hostname)
        req['User-Agent'] = USER_AGENT
        req['Range'] = 'bytes=0-0'
        http.request(req)
      end
    rescue StandardError => e
      BandcampDlRb.log_verbose "    Size check error: #{e.message}"
      nil
    end

    def self.redirect_to?(resp)
      resp.is_a?(Net::HTTPRedirection) && resp['location']
    end

    def self.success_response?(resp)
      resp.is_a?(Net::HTTPSuccess)
    end

    # Fetches the download page and resolves the URL for the requested format.
    # Pass pre-fetched +pagedata+ to avoid a redundant HTTP request.
    def self.get_download_url(client, album_url, format, pagedata: nil)
      pagedata ||= client.get_pagedata(album_url)
      item = pagedata&.dig('download_items', 0)
      return nil unless item

      downloads = item['downloads']
      return nil unless downloads

      dl = first_available_format(downloads, format)
      return nil unless dl

      attach_art_id(dl, item, pagedata)
      dl
    end

    def self.attach_art_id(download_info, item, pagedata)
      art_id = item['art_id'] || pagedata['art_id']
      download_info[:art_id] = art_id if art_id
    end

    def self.first_available_format(downloads, format)
      ([format] + BandcampDlRb::QUALITY_ORDER).uniq.each do |fmt|
        url = downloads.dig(fmt, 'url')
        return { url: url, format: fmt, size_mb: downloads.dig(fmt, 'size_mb') } if url
      end
      nil
    end

    SIZE_UNITS = { 'B' => 1, 'KB' => 1024, 'MB' => 1024**2, 'GB' => 1024**3, 'TB' => 1024**4 }.freeze

    # Bandcamp reports each format's size as a display string (e.g. "1.2GB")
    # in the album pagedata. Parses it to bytes, or nil when absent.
    def self.size_bytes(download)
      raw = download[:size_mb]
      return nil unless raw

      match = raw.match(/([\d.]+)\s*(B|KB|MB|GB|TB)/i)
      return nil unless match

      (match[1].to_f * SIZE_UNITS[match[2].upcase]).to_i
    end

    # rubocop:disable Metrics/ParameterLists
    def self.download_album(client, item, dest_dir, format, force: false, unzip: true, encoding: nil,
                            temp_dir: nil, tmp_dir: nil, temp_directory: nil, scratch_dir: nil)
      # rubocop:enable Metrics/ParameterLists
      album_dir = album_dir_for(item, dest_dir)
      label = album_label(album_dir)
      FileUtils.mkdir_p(album_dir)

      if album_exists?(album_dir) && !force
        BandcampDlRb.log "  Skipping: #{label} (already exists)"
        return :skipped
      end

      BandcampDlRb.log "  Downloading: #{label}"
      pagedata = client.get_pagedata(item['redownload_url'])
      dl = get_download_url(client, nil, format, pagedata: pagedata)
      unless dl
        BandcampDlRb.log '    No download available for this format'
        return :unavailable
      end

      save_cover(client, dl, album_dir)
      save_album_info(pagedata, album_dir)

      tmp_dir = temp_dir_for(item, temp_dir: temp_dir, tmp_dir: tmp_dir,
                                   temp_directory: temp_directory, scratch_dir: scratch_dir)
      tmp_file = download_to_temp(client, dl, tmp_dir, label: label)
      return :failed unless tmp_file

      placed = place_download(tmp_file, album_dir, unzip: unzip, encoding: encoding, force: force)
      placed ? :downloaded : :failed
    end

    def self.save_cover(client, download_info, album_dir)
      art_id = download_info[:art_id]
      return unless art_id

      url = format(COVER_CDN, art_id)
      dest = File.join(album_dir, 'cover.jpg')
      return if File.exist?(dest)

      BandcampDlRb.log_verbose '    Downloading cover art...'
      ok = download_file(client, url, dest, max_retries: 2)
      FileUtils.rm_f(dest) unless ok
    rescue StandardError => e
      BandcampDlRb.log_verbose "    Cover download error: #{e.message}"
    end

    def self.save_album_info(pagedata, album_dir)
      return unless pagedata

      info = extract_album_metadata(pagedata)
      return if info.empty?

      dest = File.join(album_dir, 'album.json')
      File.write(dest, JSON.pretty_generate(info))
    rescue StandardError => e
      BandcampDlRb.log_verbose "    Album info error: #{e.message}"
    end

    def self.extract_album_metadata(pagedata)
      return {} unless pagedata.is_a?(Hash)

      digital_item = pagedata.dig('download_items', 0) || {}
      source = pagedata.merge(digital_item) { |_key, paged, item| item || paged }

      {
        'artist' => source['artist'],
        'title' => source['title'],
        'release_date' => source['album_release_date'],
        'label' => source['label'],
        'credits' => source['credits']
      }.merge(tracklist_metadata(source)).compact
    end

    def self.tracklist_metadata(source)
      trackinfo = source['trackinfo']
      return {} unless trackinfo.is_a?(Array) && !trackinfo.empty?

      { 'tracklist' => trackinfo.map { |track| track_entry(track) } }
    end

    def self.track_entry(track)
      entry = { 'title' => track['title'], 'duration' => track['duration'] }
      entry['track_num'] = track['track_num'] if track.key?('track_num')
      entry
    end

    def self.album_label(album_dir)
      "#{File.basename(File.dirname(album_dir))} - #{File.basename(album_dir)}"
    end

    def self.album_dir_for(item, dest_dir)
      album_dir = File.join(dest_dir, safe_segment(item['band_name'], 'Unknown Artist'),
                            safe_segment(item['item_title'], 'Unknown Album'))
      return album_dir if contained_in?(album_dir, dest_dir)

      BandcampDlRb.log_verbose '    Album path escapes library root; using placeholder name'
      File.join(dest_dir, 'Unknown Artist', 'Unknown Album')
    end

    def self.safe_segment(raw, fallback)
      BandcampDlRb::Utils.sanitize_path(raw || fallback)
    end

    def self.contained_in?(path, root)
      File.expand_path(path).start_with?(File.expand_path(root) + File::SEPARATOR)
    end

    def self.album_exists?(album_dir)
      Dir.glob(File.join(album_dir, '*.{flac,mp3,wav,zip,m4a,aiff,ogg}')).any?
    end

    # Creates a private temp directory for a download's working files. When
    # +temp_dir+ is given, it is used as the base instead of the default cache
    # directory; the directory is created on demand so callers do not have to
    # pre-create it. Accepts the base either positionally or via keyword
    # (+temp_dir:+, +tmp_dir:+, +temp_directory:+, +base:+, +base_dir:+, or
    # +scratch_dir:+).
    def self.temp_dir_for(item = nil, temp_dir = nil, **options)
      candidates = [
        temp_dir, item,
        options[:temp_dir], options[:tmp_dir], options[:temp_directory],
        options[:base], options[:base_dir], options[:scratch_dir],
        options['temp_dir'], options['tmp_dir'], options['scratch_dir']
      ]
      base = candidates.find { |candidate| candidate.is_a?(String) } || default_temp_base
      FileUtils.mkdir_p(base)
      Dir.mktmpdir('bc', base)
    end

    # Returns a persistent cache directory on the real filesystem (not tmpfs)
    # for temporary download files. Uses XDG_CACHE_HOME if set, otherwise
    # ~/.cache/bandcamp-dl-rb.
    def self.default_temp_base
      cache_home = ENV.fetch('XDG_CACHE_HOME', nil)
      if cache_home && !cache_home.empty?
        File.join(cache_home, 'bandcamp-dl-rb')
      else
        File.join(Dir.home, '.cache', 'bandcamp-dl-rb')
      end
    end
    singleton_class.alias_method(:default_temp_dir, :default_temp_base)
    singleton_class.alias_method(:default_temp_directory, :default_temp_base)
    singleton_class.alias_method(:default_cache_dir, :default_temp_base)
    singleton_class.alias_method(:default_cache_base, :default_temp_base)

    # Matches directories created by Dir.mktmpdir('bc', ...):
    # "bc" + YYYYMMDD + "-" + pid + "-" + random suffix.
    PARTIAL_DIR_PATTERN = /\Abc\d{8}-\d+-[a-z0-9]+\z/
    PARTIAL_DIR_MAX_AGE = 24 * 60 * 60

    # Removes stale partial-download directories left by interrupted runs.
    # Only directories this tool creates (see PARTIAL_DIR_PATTERN) inside
    # +base+ (default: the cache dir) are touched, and only when older than
    # +max_age+ seconds so a concurrently running instance is left alone.
    # Cleanup is best effort: filesystem errors are logged, never raised, so
    # they cannot stop a run. Logs a one-line summary when anything was
    # removed. Returns false if the base could not be read.
    def self.cleanup_old_partial_downloads(base = nil, max_age: PARTIAL_DIR_MAX_AGE)
      base = default_temp_base if base.to_s.empty?
      return true unless File.directory?(base)

      cutoff = Time.now - max_age
      stale = Dir.children(base).map { |name| File.join(base, name) }
                 .select { |path| stale_partial_dir?(File.basename(path), path, cutoff) }
      log_partial_cleanup(base, remove_partial_dirs(stale))
      true
    rescue SystemCallError => e
      BandcampDlRb.log "Could not clean up partial downloads in #{base}: #{e.message}"
      false
    end

    # Removes each directory and returns [count removed, bytes freed]. A
    # directory that survives rm_rf (it swallows errors) is not counted.
    def self.remove_partial_dirs(paths)
      paths.each_with_object([0, 0]) do |path, totals|
        size = dir_size(path)
        FileUtils.rm_rf(path)
        next if File.exist?(path)

        totals[0] += 1
        totals[1] += size
      end
    end
    private_class_method :remove_partial_dirs

    def self.log_partial_cleanup(base, (count, bytes))
      return if count.zero?

      noun = count == 1 ? 'download' : 'downloads'
      BandcampDlRb.log "Removed #{count} stale partial #{noun} (#{Utils.human_size(bytes)}) from #{base}"
    end
    private_class_method :log_partial_cleanup

    # Total size of the regular files under +path+; best effort, since this
    # only feeds a log line.
    def self.dir_size(path)
      Dir.glob('**/*', File::FNM_DOTMATCH, base: path).sum do |rel|
        stat = File.lstat(File.join(path, rel))
        stat.file? ? stat.size : 0
      rescue SystemCallError
        0
      end
    end
    private_class_method :dir_size

    def self.stale_partial_dir?(name, path, cutoff)
      PARTIAL_DIR_PATTERN.match?(name) &&
        File.directory?(path) && !File.symlink?(path) &&
        File.mtime(path) <= cutoff
    rescue SystemCallError
      # The entry vanished or became unreadable mid-scan (e.g. a concurrent
      # run finished with it); skip it.
      false
    end
    private_class_method :stale_partial_dir?

    def self.download_to_temp(client, download, tmp_dir, label: nil)
      FileUtils.mkdir_p(tmp_dir)
      ext = BandcampDlRb::FORMAT_MAP[download[:format]] || '.zip'
      tmp_file = File.join(tmp_dir, "download#{ext}")

      progress = start_progress(label || File.basename(tmp_file), download)
      unless download_file(client, download[:url], tmp_file, progress: progress)
        BandcampDlRb.log '    Failed to download'
        FileUtils.rm_rf(tmp_dir)
        return nil
      end

      File.chmod(0o600, tmp_file)
      tmp_file
    ensure
      progress&.finish
    end

    # Bandcamp reports each format's size in the album pagedata, which is
    # already in hand here, so the bar is determinate without spending a
    # request to probe the size. When it is absent the bar is indeterminate
    # rather than guessing.
    def self.start_progress(label, download)
      Progress.current.start(label, total: size_bytes(download))
    end

    # Returns false when the download could not be unpacked as requested, even
    # though the archive itself is kept, so the run does not report success.
    def self.place_download(tmp_file, album_dir, unzip: true, encoding: nil, force: false)
      unless zip_file?(tmp_file)
        FileUtils.cp(tmp_file, album_dir)
        BandcampDlRb.log "    Saved to #{album_dir}"
        return true
      end

      return keep_zip(tmp_file, album_dir) unless unzip
      return true if extract_zip(tmp_file, album_dir, encoding: encoding, force: force)

      # extract_zip rescues internally and returns false. Keep the archive: the
      # ensure below drops the temp dir either way, so otherwise the only copy
      # of the download would be thrown away.
      keep_zip(tmp_file, album_dir)
      false
    ensure
      FileUtils.rm_rf(File.dirname(tmp_file))
    end

    def self.zip_file?(path)
      File.open(path, 'rb') { |f| f.read(4) } == "PK\x03\x04"
    end

    def self.keep_zip(tmp_file, album_dir)
      dest = File.join(album_dir, zip_name(album_dir))
      FileUtils.cp(tmp_file, dest)
      BandcampDlRb.log "    Saved zip to #{dest}"
      true
    end

    def self.zip_name(album_dir)
      "#{File.basename(album_dir)}.zip"
    end

    def self.extract_zip(tmp_file, album_dir, encoding: nil, force: false)
      if force
        refresh_from_zip(tmp_file, album_dir, encoding)
      else
        extract_entries(tmp_file, album_dir, album_dir, encoding)
      end
      BandcampDlRb.log "    Extracted to #{album_dir}"
      true
    rescue StandardError => e
      BandcampDlRb.log "    Error extracting zip: #{e.message}"
      false
    end

    # Extracts into a hidden folder inside the album and moves the files over the
    # existing ones only once every entry has been written, so a failed
    # extraction leaves the album as it was. Extraction itself still refuses to
    # overwrite, so two entries with the same name fail instead of one silently
    # replacing the other.
    def self.refresh_from_zip(tmp_file, album_dir, encoding)
      Dir.mktmpdir('.refresh-', album_dir) do |staging|
        extract_entries(tmp_file, album_dir, staging, encoding)
        Dir.children(staging).each { |name| File.rename(File.join(staging, name), File.join(album_dir, name)) }
      end
      # A zip kept by an earlier run is superseded by the tracks just written.
      FileUtils.rm_f(File.join(album_dir, zip_name(album_dir)))
    end

    def self.extract_entries(tmp_file, album_dir, target_dir, encoding)
      Zip::File.open(tmp_file) do |zip|
        zip.each do |entry|
          basename = entry_basename(entry.name, encoding)
          next if basename.nil?
          next unless extractable_entry?(basename)

          next if [album_dir, target_dir].any? { |dir| existing_cover?(basename, dir) }

          entry.extract(basename, destination_directory: target_dir)
        end
      end
    end

    # Decodes a zip entry name to UTF-8 and returns just its basename, or nil
    # if nothing usable is left.
    #
    # rubyzip hands back raw ASCII-8BIT bytes whenever the archive's UTF-8
    # general-purpose flag (bit 11) is unset. Joining those against a UTF-8
    # album directory that contains a multibyte artist name raises
    # Encoding::CompatibilityError, and writing them raises Errno::EILSEQ, so
    # the name has to be decoded before it is used for anything.
    def self.entry_basename(name, encoding = nil)
      decoded = decode_entry_name(name, encoding)
      return nil if decoded.nil?

      base = File.basename(decoded)
      # Separators and reserved characters are invalid or unsafe in a filename
      # on the platforms this runs on.
      base = base.gsub(%r{[/\\:*?"<>|\x00-\x1f]}, '_').strip
      # "." and ".." name directories, not files.
      return nil if base.empty? || base == '.' || base == '..'

      base
    end

    # Per the zip specification a name with the UTF-8 flag unset is CP437, but
    # archives written by Japanese Windows tooling are usually CP932
    # (Shift-JIS), which no real packer marks correctly. Try the source
    # encodings in that order and let +encoding+ override for the odd packer
    # whose bytes happen to be valid in a later candidate.
    ENTRY_ENCODINGS = %w[CP932 CP437].freeze

    def self.decode_entry_name(name, encoding = nil)
      utf8 = name.to_s.dup.force_encoding(Encoding::UTF_8)
      return utf8 if utf8.valid_encoding?

      candidates = encoding ? [encoding] : ENTRY_ENCODINGS
      candidates.each do |enc|
        converted = convert_entry_name(utf8, enc)
        return converted if converted
      end

      # Last resort: drop the bytes that will not decode, so the extension
      # survives and the entry is still recognised as audio.
      utf8.scrub('')
    end

    def self.convert_entry_name(utf8, enc)
      converted = utf8.dup.force_encoding(enc).encode(Encoding::UTF_8)
      # Converting to the encoding a string already carries is a silent no-op
      # that does not raise, so the result must be validated rather than
      # assumed good.
      converted.valid_encoding? ? converted : nil
    rescue ArgumentError, Encoding::UndefinedConversionError,
           Encoding::InvalidByteSequenceError
      nil
    end

    def self.extractable_entry?(basename)
      return false if basename.start_with?('__MACOSX', '.')

      basename.match?(AUDIO_EXTENSIONS) || basename.match?(COVER_EXTENSIONS)
    end

    def self.existing_cover?(basename, album_dir)
      basename.match?(COVER_EXTENSIONS) && File.exist?(File.join(album_dir, basename))
    end
  end
end
