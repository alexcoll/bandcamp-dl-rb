# frozen_string_literal: true

class FrozenClock
  def initialize(now = Process.clock_gettime(Process::CLOCK_MONOTONIC))
    @now = now
  end

  attr_reader :now

  def advance(seconds)
    @now += seconds
    self
  end
end

RSpec.shared_context 'with a frozen clock' do
  let(:clock) { FrozenClock.new }

  def freeze_clock
    @frozen_clock = clock
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { @frozen_clock.now }
  end

  def tick(seconds = 1)
    @frozen_clock.advance(seconds)
  end
end
