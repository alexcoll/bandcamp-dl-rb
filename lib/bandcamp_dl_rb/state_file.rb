# frozen_string_literal: true

module BandcampDlRb
  # The sync state file: a record of every album downloaded into the library,
  # keyed by Bandcamp item, so an album is not downloaded again after its
  # folder is moved or renamed.
  class StateFile
    class Error < StandardError; end

    VERSION = 2
    LEGACY_KEYS = %w[item_ids item_count].freeze

    attr_reader :path

    def self.key_for(item)
      "#{item['sale_item_type']}#{item['sale_item_id']}"
    end

    def self.load(path)
      new(path, read(path))
    end

    def self.read(path)
      return {} unless File.exist?(path)

      data = JSON.parse(File.read(path))
      raise Error, "State file #{path} is not a JSON object" unless data.is_a?(Hash)

      if data['version'].to_i > VERSION
        raise Error, "State file #{path} was written by a newer version (format #{data['version']})"
      end

      legacy = !data.key?('version')
      data = data.except(*LEGACY_KEYS)
      data['downloaded'] = {} if legacy
      unless data.fetch('downloaded', {}).is_a?(Hash)
        raise Error, "State file #{path} has a malformed \"downloaded\" section"
      end

      data
    rescue JSON::ParserError, SystemCallError => e
      raise Error, "Cannot read state file #{path}: #{e.message}"
    end
    private_class_method :read

    def initialize(path, data)
      @path = path
      @data = data
      @downloaded = data['downloaded'] || {}
      @mutex = Mutex.new
    end

    def downloaded?(key)
      @mutex.synchronize { @downloaded.key?(key) }
    end

    def count
      @mutex.synchronize { @downloaded.size }
    end

    def record(item, format, save: true)
      @mutex.synchronize do
        @downloaded[self.class.key_for(item)] = {
          'artist' => item['band_name'],
          'title' => item['item_title'],
          'format' => format,
          'downloaded_at' => Time.now.iso8601
        }
        write if save
      end
    end

    def save(username: nil, touch_sync: false)
      @mutex.synchronize do
        if touch_sync
          @data['last_sync'] = Time.now.iso8601
          @data['username'] = username unless username.nil?
        end
        write
      end
    end

    private

    def write_synced(file, content)
      File.open(file, 'w') do |f|
        f.write(content)
        f.flush
        f.fsync
      end
    end

    def write
      tmp = "#{path}.tmp"
      FileUtils.mkdir_p(File.dirname(path))
      write_synced(tmp, JSON.pretty_generate(@data.merge('version' => VERSION, 'downloaded' => @downloaded)))
      File.rename(tmp, path)
    rescue SystemCallError => e
      FileUtils.rm_f(tmp)
      raise Error, "Cannot write state file #{path}: #{e.message}"
    end
  end
end
