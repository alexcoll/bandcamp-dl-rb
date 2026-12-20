# frozen_string_literal: true

module BandcampDlRb
  class Progress
    attr_accessor :refresh_interval

    REFRESH_INTERVAL = 1.0
    # Keep several repaints long, or the displayed rate jumps.
    RATE_WINDOW = 5.0
    MIN_WIDTH = 20
    DEFAULT_WIDTH = 80
    MIN_BAR_WIDTH = 8
    LABEL_RESERVE = 12
    ELLIPSIS = '...'
    SPINNER_PERIOD = 0.9
    SPINNER_WIDTH = 3

    class << self
      def current
        @current ||= new
      end

      attr_writer :current

      attr_accessor :refresh_interval
    end

    def initialize(out: nil, refresh_interval: nil, **options)
      @out = out
      @enabled = true
      @lock = Mutex.new
      @entries = []
      @painted = 0
      resolved = refresh_interval ||
                 options[:refresh_interval] || options[:interval] ||
                 options[:progress_interval] || options[:update_interval] ||
                 Progress.refresh_interval
      @refresh_interval = resolved.nil? ? REFRESH_INTERVAL : resolved
      @drawn = []
    end

    # Not memoized, so a swapped $stderr is honored.
    def out
      @out || $stderr
    end

    def enabled=(value)
      @enabled = value
      clear
    end

    def enabled?
      @enabled && tty?
    end

    def start(label, total: nil)
      return Null.new unless enabled?

      entry = Entry.new(label: label, total: total)
      @lock.synchronize do
        @entries << entry
        paint
      end
      Handle.new(self, entry)
    end

    def advance(entry, bytes)
      return unless enabled?
      return if bytes.nil? || bytes <= 0

      @lock.synchronize do
        entry.add(bytes)
        paint if ready_to_repaint?
      end
    end

    def ready_to_repaint?
      return true if @last_paint.nil?

      Process.clock_gettime(Process::CLOCK_MONOTONIC) - @last_paint >= refresh_interval
    end

    def reset(entry)
      return unless enabled?

      @lock.synchronize do
        entry.reset
        paint
      end
    end

    def finish(entry)
      return unless enabled?

      @lock.synchronize do
        @entries.delete(entry)
        paint
      end
    end

    def log(msg)
      return out.puts(msg) unless enabled?

      @lock.synchronize do
        erase
        out.puts(msg)
        paint
      end
    end

    def close
      return unless enabled?

      clear
    end

    def clear
      @lock.synchronize do
        erase
        @entries.clear
        @drawn = []
      end
    end

    private

    def tty?
      out.respond_to?(:tty?) && out.tty?
    end

    def erase
      return if @painted.zero?

      out.print("\e[#{@painted}A\e[J")
      @painted = 0
      @drawn = []
    end

    def paint
      # Sample first, or the throughput lags a frame.
      @entries.each(&:painted!)
      lines = @entries.flat_map { |entry| lines_for(entry) }
      return if lines == @drawn

      erase if @painted.positive?
      lines.each { |line| out.print("\r\e[2K#{line}\n") }
      @painted = lines.length
      @drawn = lines
      @last_paint = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      out.flush
    end

    def lines_for(entry)
      width = terminal_width
      stats = stats_for(entry, width)
      stats = truncate(stats, width)
      return [stats] if width < LABEL_RESERVE

      bar_width = clamp(width - 4, MIN_BAR_WIDTH, width - 4)
      [stats, "[#{bar_for(entry, bar_width)}]"]
    end

    def stats_for(entry, width)
      tail = tail_for(entry)
      return truncate(entry.label, width) if tail.empty?

      label_budget = width - tail.length - 2
      if label_budget >= ELLIPSIS.length
        "#{truncate(entry.label, label_budget)}  #{tail}"
      elsif width >= tail.length
        tail
      else
        truncate(tail, width)
      end
    end

    def tail_for(entry)
      parts = [entry.total ? transfer_summary(entry) : Utils.human_size(entry.current)]
      add_rate(entry, parts)
      parts.join(' ')
    end

    def transfer_summary(entry)
      format('%<percent>5.1f%% %<current>s/%<total>s',
             percent: entry.percent,
             current: Utils.human_size(entry.current),
             total: Utils.human_size(entry.total))
    end

    def add_rate(entry, parts)
      rate = entry.rate
      return unless rate.positive?

      parts << "#{Utils.human_size(rate)}/s"
    end

    def bar_for(entry, width)
      return indeterminate_bar(entry, width) unless entry.total

      ('=' * (width * entry.ratio).round).ljust(width, ' ')
    end

    def indeterminate_bar(entry, width)
      cycle = (entry.elapsed / SPINNER_PERIOD) % 2.0
      travel = cycle <= 1.0 ? cycle : 2.0 - cycle
      head = [(travel * (width + SPINNER_WIDTH)).round, width - SPINNER_WIDTH].min
      buffer = [' '] * width
      SPINNER_WIDTH.times { |i| buffer[head + i] = '=' if head + i < width }
      buffer.join
    end

    def truncate(label, budget)
      return label if label.length <= budget

      "#{label[0, budget - ELLIPSIS.length]}#{ELLIPSIS}"
    end

    def terminal_width
      width = out.winsize.last if out.respond_to?(:winsize)
      return DEFAULT_WIDTH unless width&.positive?

      [width, MIN_WIDTH].max
    rescue StandardError
      DEFAULT_WIDTH
    end

    def clamp(value, low, high)
      value.clamp(low, high)
    end

    class Null
      def advance(_bytes); end

      def reset; end

      def finish; end
    end

    class Handle
      def initialize(progress, entry)
        @progress = progress
        @entry = entry
      end

      def advance(bytes)
        @progress.advance(@entry, bytes)
      end

      def reset
        @progress.reset(@entry)
      end

      def finish
        @progress.finish(@entry)
      end
    end
  end
end
