# frozen_string_literal: true

require_relative '../spec_helper'

RSpec.describe BandcampDlRb::Downloader do
  describe '.cleanup_old_partial_downloads' do
    subject(:cleanup) { described_class.cleanup_old_partial_downloads(base) }

    let(:base) { Dir.mktmpdir }
    let(:old_time) { Time.now - (48 * 60 * 60) }

    def make_dir(name, mtime: old_time)
      path = File.join(base, name)
      FileUtils.mkdir_p(path)
      File.utime(mtime, mtime, path)
      path
    end

    after { FileUtils.rm_rf(base) }

    it 'removes stale directories created by Dir.mktmpdir("bc")' do
      stale = make_dir('bc20240101-1234-abc123')
      cleanup
      expect(Dir.exist?(stale)).to be false
    end

    it 'leaves recent directories alone (another run may be using them)' do
      recent = make_dir('bc20240101-1234-abc123', mtime: Time.now)
      cleanup
      expect(Dir.exist?(recent)).to be true
    end

    it 'leaves look-alike names alone' do
      other = make_dir('bcache')
      cleanup
      expect(Dir.exist?(other)).to be true
    end

    it 'leaves unrelated entries alone' do
      keep = make_dir('keep')
      cleanup
      expect(Dir.exist?(keep)).to be true
    end

    it 'returns true' do
      expect(cleanup).to be true
    end

    context 'when the base directory is missing' do
      let(:base) { '/no/such/path' }

      it 'does not raise' do
        expect { cleanup }.not_to raise_error
      end
    end

    context 'when no base is given' do
      subject(:cleanup) { described_class.cleanup_old_partial_downloads }

      before { allow(described_class).to receive(:default_temp_base).and_return(base) }

      it 'sweeps the default cache dir' do
        stale = make_dir('bc20240101-1234-abc123')
        cleanup
        expect(Dir.exist?(stale)).to be false
      end
    end
  end
end
