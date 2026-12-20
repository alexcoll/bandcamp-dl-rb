# frozen_string_literal: true

module BandcampDlRb
  class Progress
    # Not thread-safe: the renderer accesses entries under its own lock.
    class Entry
      def initialize(label:, total:)
        @label = label
        @total = total&.positive? ? total : nil
        @current = 0
        @started_at = monotonic
        @painted_at = nil
        @samples = []
      end

      attr_reader :label, :total, :current

      # Bandcamp rounds sizes, so a transfer can run slightly past the total.
      def ratio
        return 0.0 unless @total

        [@current.to_f / @total, 1.0].min
      end

      def percent
        ratio * 100
      end

      def elapsed
        monotonic - @started_at
      end

      def add(bytes)
        @current += bytes
      end

      def reset
        @current = 0
        @samples = []
        @started_at = monotonic
        @painted_at = nil
      end

      def painted!
        @painted_at = monotonic
        now = @painted_at
        @samples << [now, @current]
        @samples.shift while @samples.size > 2 && @samples.first[0] < now - Progress::RATE_WINDOW
      end

      def rate
        first = @samples.first
        last = @samples.last
        return 0.0 unless first && last && last[0] > first[0]

        (last[1] - first[1]) / (last[0] - first[0])
      end

      def eta(rate)
        return nil unless @total && rate.positive?

        (@total - @current) / rate
      end

      private

      def monotonic
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
