# frozen_string_literal: true

require 'net/http'
require 'uri'
require 'json'
require 'optparse'
require 'fileutils'
require 'tmpdir'
require 'zip'
require 'sqlite3'
require 'cgi'
require 'date'
require 'time'

require 'bandcamp_dl_rb/version'
require 'bandcamp_dl_rb/utils'
require 'bandcamp_dl_rb/cookie_extractor'
require 'bandcamp_dl_rb/progress/entry'
require 'bandcamp_dl_rb/progress'
require 'bandcamp_dl_rb/profile_page'
require 'bandcamp_dl_rb/client'
require 'bandcamp_dl_rb/downloader'
require 'bandcamp_dl_rb/cli'
require 'bandcamp_dl_rb/completions_generator'

# Downloads all your Bandcamp purchases and organizes them for a Plex library.
module BandcampDlRb
  USER_URL = 'https://bandcamp.com/%s'
  COLLECTION_SUMMARY_URL = 'https://bandcamp.com/api/fan/2/collection_summary'
  COLLECTION_ITEMS_URL = 'https://bandcamp.com/api/fancollection/1/collection_items'
  HIDDEN_ITEMS_URL = 'https://bandcamp.com/api/fancollection/1/hidden_items'

  FORMAT_MAP = {
    'flac' => '.flac',
    'mp3-320' => '.mp3',
    'mp3-v0' => '.mp3',
    'wav' => '.wav',
    'aiff-lossless' => '.aiff',
    'aac-hi' => '.m4a',
    'alac' => '.m4a',
    'vorbis' => '.ogg'
  }.freeze

  AUDIO_EXTENSIONS = /\.(flac|mp3|wav|m4a|aiff|ogg)$/i
  QUALITY_ORDER = %w[flac wav aiff-lossless alac aac-hi mp3-320 mp3-v0 vorbis].freeze

  # Collection paging. Bandcamp's fancollection endpoints treat `count` as a
  # page size whose pages overlap, so the only reliable end-of-collection
  # signal is the response's own `more_available` flag.
  DEFAULT_PAGE_SIZE = 100
  MAX_PAGE_SIZE = 500

  class << self
    attr_accessor :verbose
  end

  def self.bc_host?(host)
    host == 'bandcamp.com' || host.end_with?('.bandcamp.com')
  end

  def self.download_host?(host)
    bc_host?(host) || host == 'bcbits.com' || host.end_with?('.bcbits.com')
  end

  # Both log paths go through the progress renderer rather than straight to
  # $stderr: while bars are being painted, a bare write would land in the
  # middle of the block and leave the cursor in the wrong place.
  def self.log(msg)
    Progress.current.log(msg)
  end

  def self.log_verbose(msg)
    log(msg) if verbose
  end

  # Convenience entrypoint; delegates to the CLI.
  def self.run(argv = ARGV, out: $stdout, err: $stderr)
    CLI.run(argv, out: out, err: err)
  end
end
