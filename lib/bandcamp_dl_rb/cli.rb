# frozen_string_literal: true

module BandcampDlRb
  class CLI
    MAX_JOBS = 16

    def self.default_options
      {
        format: 'flac',
        library: nil,
        browser: 'auto',
        cookie_file: nil,
        include_hidden: false,
        since: nil,
        until_date: nil,
        force: false,
        unzip: true,
        entry_encoding: nil,
        temp_dir: nil,
        state_file: nil,
        dry_run: false,
        username: nil,
        urls: [],
        items: nil,
        jobs: 1,
        page_size: BandcampDlRb::DEFAULT_PAGE_SIZE,
        filter: nil,
        progress: true,
        progress_interval: 1.0
      }
    end

    def self.parse_args(argv = ARGV)
      new.parse_args(argv)
    end

    def self.run(argv = ARGV, out: $stdout, err: $stderr)
      new(out: out, err: err).run(argv)
    end

    def self.option_parser(options = default_options)
      new.send(:build_parser, options)
    end

    def initialize(out: $stdout, err: $stderr)
      @out = out
      @err = err
    end

    def run(argv = ARGV)
      options = parse_args(argv)
      return 1 unless valid_options?(options)

      BandcampDlRb::Downloader.cleanup_old_partial_downloads(options[:temp_dir])

      prepare_run(options)
      return 1 unless load_state(options)

      identity = authenticate(options)
      return 1 unless identity
      return 1 unless state_writable?(options)

      client = Client.new(identity, page_size: options[:page_size])
      items = acquire_items(client, options)
      return 1 unless items

      finalize(client, options, items)
    ensure
      Progress.current.close
    end

    def parse_args(argv = ARGV)
      options = self.class.default_options.transform_values { |value| value.is_a?(Array) ? value.dup : value }

      parser = build_parser(options)
      parser.parse!(argv)
      options[:positional_args] = argv.dup
      options[:parser] = parser
      options
    end

    private

    def valid_options?(options)
      username_resolved?(options) && valid_jobs?(options) && valid_page_size?(options) &&
        valid_progress_interval?(options) && valid_mode?(options)
    end

    def username_resolved?(options)
      positional = options[:positional_args]
      return true if positional.empty?
      return false unless single_positional?(options, positional)
      return false unless matches_username_flag?(options, positional.first)

      @err.puts 'WARNING: passing the username as a positional argument is deprecated; use -u/--username instead.'
      options[:username] = positional.first
      true
    end

    def single_positional?(options, positional)
      return true if positional.one?

      usage_error("unexpected argument(s): #{positional.drop(1).join(' ')}", options)
      false
    end

    def matches_username_flag?(options, name)
      return true if options[:username].nil? || options[:username] == name

      usage_error("conflicting usernames: -u #{options[:username]} vs positional #{name}", options)
      false
    end

    def usage_error(message, options)
      @err.puts "ERROR: #{message}"
      @err.puts(options[:parser])
    end

    def valid_mode?(options)
      return true if valid_requirements?(options)

      @err.puts 'ERROR: a Bandcamp username is required.' if options[:library]
      @err.puts(options[:parser])
      false
    end

    def valid_requirements?(options)
      return false unless options[:library]

      !options[:username].to_s.strip.empty?
    end

    def valid_jobs?(options)
      jobs = options[:jobs]
      return true unless jobs
      return true if (1..MAX_JOBS).cover?(jobs)

      @err.puts "ERROR: --jobs must be between 1 and #{MAX_JOBS}."
      @err.puts(options[:parser])
      false
    end

    def valid_page_size?(options)
      page_size = options[:page_size]
      return true unless page_size
      return true if (1..BandcampDlRb::MAX_PAGE_SIZE).cover?(page_size)

      @err.puts "ERROR: --page-size must be between 1 and #{BandcampDlRb::MAX_PAGE_SIZE}."
      @err.puts(options[:parser])
      false
    end

    def valid_progress_interval?(options)
      interval = options[:progress_interval]
      return true unless interval
      return true if interval.is_a?(Numeric) && interval.positive?

      @err.puts 'ERROR: --progress-interval must be a positive number.'
      @err.puts(options[:parser])
      false
    end

    def prepare_run(options)
      Progress.current.enabled = options[:progress]
      Progress.current.refresh_interval = options[:progress_interval] if options[:progress_interval]
      FileUtils.mkdir_p(options[:library])
    end

    def authenticate(options)
      identity = CookieExtractor.get_identity_cookie(options[:browser], options[:cookie_file])
      unless identity
        print_cookie_error
        return
      end

      BandcampDlRb.log 'Authenticated with Bandcamp.'
      identity
    end

    def acquire_items(client, options)
      items = fetch_items(client, options)
      if items.nil? || items.empty?
        BandcampDlRb.log "\nNo downloadable items found."
        return
      end

      BandcampDlRb.log "\nFound #{items.length} downloadable item(s)."
      items
    end

    def fetch_items(client, options)
      return resolve_url_items(client, options) if options[:urls].any?
      return filter_collection_items(client, options) if options[:items]
      return filter_collection_by_regex(client, options) if options[:filter]

      fetch_collection(client, options)
    end

    def fetch_collection(client, options)
      items = client.get_collection(
        options[:username],
        include_hidden: options[:include_hidden],
        since: options[:since],
        until_date: options[:until_date]
      )

      if items.empty?
        BandcampDlRb.log "\nNo downloadable items found. Check your username and ensure you're logged in."
        return nil
      end

      BandcampDlRb.log "\nFound #{items.length} downloadable items in collection."
      items
    end

    def filter_collection_items(client, options)
      all_items = get_all_collection(client, options)
      return nil if all_items.empty?

      items = client.filter_by_ids(all_items, options[:items])
      if items.empty?
        BandcampDlRb.log "\nNo matching items found for: #{options[:items]}"
        BandcampDlRb.log "Available item IDs: #{all_items.keys.join(', ')}"
        return nil
      end

      BandcampDlRb.log "Matched #{items.length} item(s) from collection."
      items
    end

    def filter_collection_by_regex(client, options)
      regex = compile_filter(options[:filter])
      return unless regex

      all_items = get_all_collection(client, options)
      return nil if all_items.empty?

      items = client.filter_collection(all_items, regex)
      if items.empty?
        BandcampDlRb.log "\nNo matching items found for: #{options[:filter]}"
        return nil
      end

      BandcampDlRb.log "Matched #{items.length} item(s) from collection."
      items
    end

    def compile_filter(pattern)
      Regexp.new(pattern, Regexp::IGNORECASE)
    rescue RegexpError => e
      BandcampDlRb.log "Invalid --filter regex: #{e.message}"
      nil
    end

    def get_all_collection(client, options)
      BandcampDlRb.log "Fetching collection for #{options[:username]}..."
      all_items = client.get_collection(
        options[:username],
        include_hidden: options[:include_hidden]
      )
      if all_items.empty?
        BandcampDlRb.log "\nNo items found in collection. Check your username and ensure you're logged in."
        return {}
      end

      all_items
    end

    def resolve_url_items(client, options)
      options[:urls].filter_map { |url| resolve_url(client, url, options) }
                    .to_h { |item| [item_key(item), item] }
    end

    def resolve_url(client, url, options)
      BandcampDlRb.log "Fetching #{url}..."
      tralbum = fetch_tralbum(client, url)
      return unless tralbum

      BandcampDlRb.log "  #{tralbum['band_name']} - #{tralbum['item_title']}"
      item = resolve_item_from_tralbum(client, tralbum, options)
      BandcampDlRb.log '  Not found in collection or no download available' unless item
      item
    end

    def fetch_tralbum(client, url)
      html = client.get_html(url)
      unless html
        BandcampDlRb.log "  Failed to fetch page: #{url}"
        return
      end

      tralbum = client.parse_tralbum(html)
      BandcampDlRb.log "  Could not parse album data from: #{url}" unless tralbum
      tralbum
    end

    def resolve_item_from_tralbum(client, tralbum, options)
      username = options[:username]
      BandcampDlRb.log '  Searching collection for this item...'
      client.find_item_in_collection(cached_collection(client, username, options), tralbum)
    end

    def cached_collection(client, username, options)
      key = [username, options[:include_hidden]]
      @collection_cache ||= {}
      @collection_cache[key] ||= client.get_collection(username, include_hidden: options[:include_hidden])
    end

    def item_key(item)
      StateFile.key_for(item)
    end

    def finalize(client, options, items)
      if options[:dry_run]
        print_dry_run(client, items, options[:format], @state, library: options[:library])
        return 0
      end

      download_items(client, items, options)
      save_state(options)
      print_summary(stats, items, options)
      stats[:failed].positive? ? 1 : 0
    end

    # rubocop:disable Metrics/AbcSize
    def build_parser(options)
      OptionParser.new do |opts|
        opts.banner = "Usage: #{$PROGRAM_NAME} [options] -u <bandcamp-username>"
        opts.separator ''
        opts.separator 'Downloads Bandcamp purchases and organizes them for Plex.'
        opts.separator '--username is required; --url, --items and --filter pick specific items.'
        opts.separator ''
        opts.separator 'Authentication:'
        opts.separator '  The script reads your identity cookie from Firefox or Safari automatically ' \
                       '(Safari: macOS only).'
        opts.separator '  If that fails, export your cookies from your browser and use --cookie-file.'
        opts.separator '  Or provide the raw identity cookie value with --cookie-file.'
        opts.separator ''
        opts.separator 'To get your username: visit bandcamp.com, go to your profile, and look at the URL.'
        opts.separator '  It will be something like bandcamp.com/yourname'
        opts.separator ''

        opts.separator 'Options:'
        opts.on('-l', '--library PATH', 'Plex library root path (required)') { |v| options[:library] = v }
        opts.on('-u', '--username NAME', 'Bandcamp username to download from') { |v| options[:username] = v }
        opts.on('-f', '--format FORMAT', BandcampDlRb::FORMAT_MAP.keys, 'Audio format (default: flac)') { |v| options[:format] = v }
        opts.on('-b', '--browser BROWSER', %w[firefox safari auto],
                'Browser to extract cookies from (default: auto)') { |v| options[:browser] = v }
        opts.on('-c', '--cookie-file PATH', 'Path to cookies.txt file, or raw identity cookie value') do |v|
          options[:cookie_file] = v
        end
        opts.on('-H', '--include-hidden', 'Also download hidden items') { options[:include_hidden] = true }
        opts.on('--since DATE', 'Only download items purchased on or after this date (YYYY-MM-DD)') do |v|
          options[:since] = Date.parse(v)
        end
        opts.on('--until DATE', 'Only download items purchased before this date (YYYY-MM-DD)') do |v|
          options[:until_date] = Date.parse(v)
        end
        opts.on('--force', 'Re-download even if the album was downloaded before') { options[:force] = true }
        opts.on('--no-unzip', 'Save album downloads as ZIPs without extracting track files') { options[:unzip] = false }
        opts.on('--entry-encoding ENC',
                'Source encoding for non-UTF-8 zip entry names (default: auto-detect)') do |v|
          options[:entry_encoding] = v
        end
        opts.on('--temp-dir PATH',
                'Directory for temporary download files (default: a cache dir on disk). ' \
                'Override to place working files on a specific filesystem') do |v|
          options[:temp_dir] = v
        end
        opts.on('--state-file PATH',
                'Path for the state file recording downloaded albums (default: <library>/.bandcamp-sync.json)') do |v|
          options[:state_file] = v
        end
        opts.on('--no-state-file', 'Do not read or write a state file; skip only albums found in the library') do
          options[:state_file] = false
        end
        opts.on('--dry-run', 'Show what would be downloaded without downloading') { options[:dry_run] = true }
        opts.on('--url URL', 'Download a specific album/track by Bandcamp URL (repeatable, requires username)') do |v|
          options[:urls] << v
        end
        opts.on('-j', '--jobs N', Integer,
                "Download up to N albums in parallel (1-#{MAX_JOBS}, default: 1)") do |v|
          options[:jobs] = v
        end
        opts.on('--page-size N', Integer,
                "Collection page size to request (1-#{BandcampDlRb::MAX_PAGE_SIZE}, " \
                "default: #{BandcampDlRb::DEFAULT_PAGE_SIZE})") do |v|
          options[:page_size] = v
        end
        opts.on('--items IDS', 'Download specific items by ID, e.g. a100,t200 (requires -u)') do |v|
          options[:items] = v
        end
        opts.on('--filter REGEX', 'Download only items whose artist or title matches REGEX (requires -u)') do |v|
          options[:filter] = v
        end
        opts.on('--no-progress', 'Do not draw progress bars for downloads') { options[:progress] = false }
        opts.on('--progress-interval SECONDS', Float,
                'Repaint progress bars at most once every SECONDS seconds (default: 1.0)') do |v|
          options[:progress_interval] = v
        end
        opts.on('-v', '--verbose', 'Verbose output') { BandcampDlRb.verbose = true }
        opts.on('-h', '--help', 'Show this help') do
          @out.puts opts
          exit
        end
        opts.on('-V', '--version', 'Show version') do
          @out.puts "bandcamp_dl_rb #{BandcampDlRb::VERSION}"
          exit
        end
      end
    end
    # rubocop:enable Metrics/AbcSize

    def print_cookie_error
      @err.puts "\nERROR: Could not find Bandcamp identity cookie."
      @err.puts "\nTo fix this, try one of:"
      @err.puts '  1. Log in to bandcamp.com in Firefox or Safari and run this script again.'
      @err.puts "  2. Use a browser extension (e.g., 'Get cookies.txt LOCALLY') to export cookies,"
      @err.puts '     then pass the file with: --cookie-file /path/to/cookies.txt'
      @err.puts "  3. Open DevTools (F12) > Application > Cookies > bandcamp.com, find 'identity',"
      @err.puts '     copy its value and pass it with: --cookie-file <raw-value>'
    end

    def print_dry_run(client, items, format, state = nil, library: nil)
      BandcampDlRb.log "\n--- Dry Run ---"
      known, pending = items.partition { |key, _item| state&.downloaded?(key) }.map(&:to_h)
      on_disk, pending = pending.partition { |_key, item| in_library?(item, library) }.map(&:to_h)
      total_line = print_dry_run_items(client, pending, format)
      BandcampDlRb.log "  #{known.length} already downloaded (in #{state.path})" if known.any?
      BandcampDlRb.log "  #{on_disk.length} already in the library" if on_disk.any?
      BandcampDlRb.log "\nTotal: #{pending.length} items, #{total_line} would be downloaded"
    end

    def in_library?(item, library)
      library && Downloader.album_exists?(Downloader.album_dir_for(item, library))
    end

    def print_dry_run_items(client, items, format)
      total_bytes = 0
      unknown = 0

      items.each do |key, item|
        artist = item['band_name'] || 'Unknown Artist'
        title = item['item_title'] || 'Unknown Album'
        size = download_size_for(client, item, format)
        if size
          total_bytes += size
          size_line = BandcampDlRb::Utils.human_size(size)
        else
          unknown += 1
          size_line = 'unknown size'
        end
        BandcampDlRb.log "  [#{key}] #{artist} - #{title} (#{size_line})"
      end

      total_line = BandcampDlRb::Utils.human_size(total_bytes)
      total_line += " (+#{unknown} unknown)" if unknown.positive?
      total_line
    end

    def download_size_for(client, item, format)
      download = Downloader.get_download_url(client, item['redownload_url'], format)
      return nil unless download

      Downloader.size_bytes(download) || Downloader.download_size(client, download[:url])
    end

    def download_items(client, items, options)
      @stats = { downloaded: 0, skipped: 0, failed: 0, unavailable: 0 }
      if (options[:jobs] || 1) > 1
        download_items_parallel(client, items, options)
      else
        download_items_serial(client, items, options)
      end
    end

    def download_items_serial(client, items, options)
      items.each_value do |item|
        @stats[download_one(client, item, options)] += 1
      end
    end

    def download_one(client, item, options)
      Downloader.download_album(
        client, item, options[:library], options[:format],
        force: options[:force], unzip: options[:unzip], encoding: options[:entry_encoding],
        temp_dir: options[:temp_dir], state: @state
      )
    end

    def download_items_parallel(client, items, options)
      queue = Queue.new
      items.each_value { |item| queue << item }
      stats_mutex = Mutex.new

      workers = Array.new(options[:jobs]) { download_worker(client, queue, options, stats_mutex) }
      workers.each(&:join)
    end

    def download_worker(client, queue, options, stats_mutex)
      Thread.new do
        loop do
          item = queue.pop(true)
          result = download_one(client, item, options)
          stats_mutex.synchronize { @stats[result] += 1 }
        rescue ThreadError
          break
        rescue StandardError => e
          BandcampDlRb.log "  Error downloading #{item_label(item)}: #{e.message}"
          stats_mutex.synchronize { @stats[:failed] += 1 }
        end
      end
    end

    def item_label(item)
      "#{item['band_name'] || 'Unknown Artist'} - #{item['item_title'] || 'Unknown Album'}"
    end

    # nil means the default path; only --no-state-file sets false.
    def state_file_disabled?(options)
      options[:state_file] == false
    end

    def state_file_path(options)
      options[:state_file] || File.join(options[:library], '.bandcamp-sync.json')
    end

    def load_state(options)
      @state = nil
      return true if state_file_disabled?(options)

      @state = StateFile.load(state_file_path(options))
      true
    rescue StateFile::Error => e
      report_state_error(e)
      false
    end

    def state_writable?(options)
      @state&.save unless options[:dry_run]
      true
    rescue StateFile::Error => e
      report_state_error(e)
      false
    end

    def report_state_error(error)
      @err.puts "ERROR: #{error.message}"
      @err.puts '  Fix or delete the file, or pass --no-state-file to skip it.'
    end

    def save_state(options)
      return unless @state

      @state.save(username: options[:username], touch_sync: true)
      BandcampDlRb.log "\nSync state saved to #{@state.path}"
    rescue StateFile::Error => e
      BandcampDlRb.log "\nWARNING: #{e.message}"
    end

    def print_summary(stats, _items, options)
      BandcampDlRb.log "\n--- Summary ---"
      BandcampDlRb.log "  Downloaded:  #{stats[:downloaded]}"
      BandcampDlRb.log "  Skipped:     #{stats[:skipped]}"
      BandcampDlRb.log "  Unavailable: #{stats[:unavailable]}"
      BandcampDlRb.log "  Failed:      #{stats[:failed]}"
      BandcampDlRb.log "  Library:     #{options[:library]}"
    end

    def stats
      @stats ||= { downloaded: 0, skipped: 0, failed: 0, unavailable: 0 }
    end
  end
end
