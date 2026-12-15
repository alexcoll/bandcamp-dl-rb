# frozen_string_literal: true

module BandcampDlRb
  class Downloader
    USER_AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36'
    AUDIO_EXTENSIONS = /\.(flac|mp3|wav|m4a|aiff|ogg)$/i
    COVER_EXTENSIONS = /\.(jpe?g|png)$/i
    COVER_CDN = 'https://f4.bcbits.com/img/a%s_10.jpg'
    WRITE_BUFFER_SIZE = 1024 * 1024
    MAX_REDIRECTS = 5

    def self.download_file(client, url, dest_path, max_retries: 3, progress: nil)
      progress ||= Progress::Null.new
      max_retries.times do |attempt|
        progress.reset
        # Redirects are followed within the attempt, and every attempt starts
        # over from +url+: a redirect target is often a short-lived signed link.
        result = follow_redirects(url, MAX_REDIRECTS) do |hop|
          stream_download(client, hop, dest_path, progress: progress)
        end
        return true if result == true

        BandcampDlRb.log_verbose "    Download error on attempt #{attempt + 1}"
        sleep(2**attempt) if attempt + 1 < max_retries
      end
      false
    end

    # Yields +url+, then each redirect target the block returns, following at
    # most +max_redirects+ of them. The first non-String the block returns is
    # the result; nil once the budget is spent.
    def self.follow_redirects(url, max_redirects)
      (max_redirects + 1).times do
        result = yield url
        return result unless result.is_a?(String)

        url = result
      end
      BandcampDlRb.log_verbose '    Too many redirects'
      nil
    end

    # A Location header may be relative to the URL that sent it. Returns nil
    # when it cannot be parsed.
    def self.redirect_target(url, resp)
      URI.join(url, resp['location']).to_s
    rescue StandardError => e
      BandcampDlRb.log_verbose "    Bad redirect: #{e.message}"
      nil
    end

    # Returns true, the absolute redirect target, or nil on failure.
    def self.stream_download(client, url, dest_path, progress: nil)
      progress ||= Progress::Null.new
      uri = URI.parse(url)
      outcome = nil
      Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, read_timeout: 120) do |http|
        http.request(download_request(client, uri)) do |resp|
          outcome = download_outcome(resp, uri, dest_path, progress)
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

    def self.download_outcome(resp, uri, dest_path, progress)
      return redirect_target(uri, resp) if redirect_to?(resp)
      return write_stream(resp, dest_path, progress) if success_response?(resp)

      nil
    end

    # Progress advances per chunk, not per flush, so the bar does not stall.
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

    # A ranged GET because some download servers reject HEAD.
    def self.download_size(client, url, max_redirects: MAX_REDIRECTS)
      follow_redirects(url, max_redirects) do |hop|
        size_check_outcome(hop, perform_size_check(client, hop))
      end
    end

    def self.size_check_outcome(url, resp)
      return total_from_content_range(resp) if partial_content?(resp)
      return resp['content-length']&.to_i if success_response?(resp)
      return redirect_target(url, resp) if redirect_to?(resp)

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
      pagedata = client.get_pagedata(item['redownload_url'], gone: :gone)
      failure = page_failure(pagedata)
      return failure if failure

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

      placed = place_download(tmp_file, album_dir, unzip: unzip, encoding: encoding)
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

    def self.page_failure(pagedata)
      case pagedata
      when :gone
        BandcampDlRb.log '    The download page no longer exists'
        :unavailable
      when nil
        BandcampDlRb.log '    Failed to load the download page'
        :failed
      end
    end

    def self.album_exists?(album_dir)
      Dir.glob('*.{flac,mp3,wav,zip,m4a,aiff,ogg}', base: album_dir).any?
    end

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

    # Not tmpfs: downloads can be large.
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

    # Names generated by Dir.mktmpdir('bc').
    PARTIAL_DIR_PATTERN = /\Abc\d{8}-\d+-[a-z0-9]+\z/
    PARTIAL_DIR_MAX_AGE = 24 * 60 * 60

    # The age limit protects a concurrently running instance.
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

    # rm_rf swallows errors, so only count what is really gone.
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

    def self.start_progress(label, download)
      Progress.current.start(label, total: size_bytes(download))
    end

    def self.place_download(tmp_file, album_dir, unzip: true, encoding: nil)
      unless zip_file?(tmp_file)
        FileUtils.cp(tmp_file, album_dir)
        BandcampDlRb.log "    Saved to #{album_dir}"
        return true
      end

      return true if unzip && extract_zip(tmp_file, album_dir, encoding: encoding)

      # Keep the archive rather than fail: the ensure below would delete the only copy.
      keep_zip(tmp_file, album_dir)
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

    def self.extract_zip(tmp_file, album_dir, encoding: nil)
      Zip::File.open(tmp_file) do |zip|
        zip.each do |entry|
          basename = entry_basename(entry.name, encoding)
          next if basename.nil?
          next unless extractable_entry?(basename)

          next if existing_cover?(basename, album_dir)

          entry.extract(basename, destination_directory: album_dir)
        end
      end
      BandcampDlRb.log "    Extracted to #{album_dir}"
      true
    rescue StandardError => e
      BandcampDlRb.log "    Error extracting zip: #{e.message}"
      false
    end

    # rubyzip returns raw bytes when the archive's UTF-8 flag (bit 11) is unset.
    def self.entry_basename(name, encoding = nil)
      decoded = decode_entry_name(name, encoding)
      return nil if decoded.nil?

      base = File.basename(decoded)
      base = base.gsub(%r{[/\\:*?"<>|\x00-\x1f]}, '_').strip
      return nil if base.empty? || base == '.' || base == '..'

      base
    end

    # The zip spec says CP437, but Japanese Windows tools write CP932 unflagged.
    ENTRY_ENCODINGS = %w[CP932 CP437].freeze

    def self.decode_entry_name(name, encoding = nil)
      utf8 = name.to_s.dup.force_encoding(Encoding::UTF_8)
      return utf8 if utf8.valid_encoding?

      candidates = encoding ? [encoding] : ENTRY_ENCODINGS
      candidates.each do |enc|
        converted = convert_entry_name(utf8, enc)
        return converted if converted
      end

      utf8.scrub('')
    end

    def self.convert_entry_name(utf8, enc)
      converted = utf8.dup.force_encoding(enc).encode(Encoding::UTF_8)
      # Encoding to a string's current encoding is a no-op that never raises.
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
