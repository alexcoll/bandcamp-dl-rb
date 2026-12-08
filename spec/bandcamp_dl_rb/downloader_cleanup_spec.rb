# frozen_string_literal: true

require_relative '../spec_helper'

RSpec.describe BandcampDlRb::Downloader do
  describe '.cleanup_old_partial_downloads' do
    subject(:cleanup) { described_class.cleanup_old_partial_downloads(base) }

    let(:base) { Dir.mktmpdir }

    after { FileUtils.rm_rf(base) }

    context 'when the base directory is missing' do
      let(:base) { '/no/such/path' }

      it 'does not raise' do
        expect { cleanup }.not_to raise_error
      end
    end

    context 'when the base directory exists' do
      let(:entry_name) { 'bc20240101-1234-abc123' }
      let(:entry_mtime) { Time.now - (48 * 60 * 60) }
      let(:entry) { File.join(base, entry_name) }

      before do
        FileUtils.mkdir_p(entry)
        File.utime(entry_mtime, entry_mtime, entry)
      end

      context 'with a stale directory created by Dir.mktmpdir("bc")' do
        it 'removes it' do
          cleanup
          expect(Dir.exist?(entry)).to be false
        end

        it 'returns true' do
          expect(cleanup).to be true
        end
      end

      context 'with a recent directory (another run may be using it)' do
        let(:entry_mtime) { Time.now }

        it 'leaves it alone' do
          cleanup
          expect(Dir.exist?(entry)).to be true
        end
      end

      context 'with a bc-prefixed look-alike name' do
        let(:entry_name) { 'bcache' }

        it 'leaves it alone' do
          cleanup
          expect(Dir.exist?(entry)).to be true
        end
      end

      context 'with an unrelated entry' do
        let(:entry_name) { 'keep' }

        it 'leaves it alone' do
          cleanup
          expect(Dir.exist?(entry)).to be true
        end
      end

      context 'when no base is given' do
        subject(:cleanup) { described_class.cleanup_old_partial_downloads }

        before { allow(described_class).to receive(:default_temp_base).and_return(base) }

        it 'sweeps the default cache directory' do
          cleanup
          expect(Dir.exist?(entry)).to be false
        end
      end
    end
  end
end
