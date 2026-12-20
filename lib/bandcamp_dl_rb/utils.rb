# frozen_string_literal: true

module BandcampDlRb
  module Utils
    module_function

    # A title must never resolve above its parent directory.
    def sanitize_path(name)
      cleaned = name.gsub(%r{[/\\:*?"<>|]}, '-')
      cleaned = '-' if cleaned.match?(/\A[.\s]+\z/)
      trimmed = cleaned.sub(/\A[.\s]+/, '').sub(/[.\s]+\z/, '')
      trimmed.empty? ? '-' : trimmed
    end

    def human_size(bytes)
      return '0 B' if bytes.nil? || bytes.zero?

      value = bytes.to_f
      %w[B KB MB GB TB].each do |unit|
        return format('%.1<size>f %<unit>s', size: value, unit: unit) if value < 1024 || unit == 'TB'

        value /= 1024
      end
    end
  end
end
