# frozen_string_literal: true

require_relative '../spec_helper'

RSpec.describe BandcampDlRb::Downloader do
  describe '.cleanup_old_partial_downloads' do
    subject(:cleanup) { described_class.cleanup_old_partial_downloads(base) }

    let(:base) { Dir.mktmpdir }

    before { allow(BandcampDlRb).to receive(:log) }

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

        it 'logs how many were removed, the space freed and where' do
          File.write(File.join(entry, 'download.flac'), 'x' * 2048)
          File.utime(entry_mtime, entry_mtime, entry) # the write refreshed it
          cleanup
          expect(BandcampDlRb).to have_received(:log)
            .with("Removed 1 stale partial download (2.0 KB) from #{base}")
        end
      end

      context 'with several stale directories' do
        let(:second) { File.join(base, 'bc20240101-5678-def456') }

        before do
          FileUtils.mkdir_p(second)
          File.utime(entry_mtime, entry_mtime, second)
        end

        it 'pluralises the summary' do
          cleanup
          expect(BandcampDlRb).to have_received(:log).with(/\ARemoved 2 stale partial downloads /)
        end
      end

      context 'when a stale directory survives removal' do
        before do
          allow(FileUtils).to receive(:rm_rf).and_call_original
          allow(FileUtils).to receive(:rm_rf).with(entry)
        end

        it 'does not report it as removed' do
          cleanup
          expect(BandcampDlRb).not_to have_received(:log)
        end
      end

      context 'with a recent directory (another run may be using it)' do
        let(:entry_mtime) { Time.now }

        it 'leaves it alone' do
          cleanup
          expect(Dir.exist?(entry)).to be true
        end

        it 'logs nothing' do
          cleanup
          expect(BandcampDlRb).not_to have_received(:log)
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

      context 'when the base is an empty string' do
        subject(:cleanup) { described_class.cleanup_old_partial_downloads('') }

        before { allow(described_class).to receive(:default_temp_base).and_return(base) }

        it 'sweeps the default cache directory' do
          cleanup
          expect(Dir.exist?(entry)).to be false
        end
      end

      context 'with a custom max_age' do
        subject(:cleanup) { described_class.cleanup_old_partial_downloads(base, max_age: 60) }

        let(:entry_mtime) { Time.now - 120 }

        it 'removes directories older than it' do
          cleanup
          expect(Dir.exist?(entry)).to be false
        end
      end

      context 'with a regular file matching the pattern' do
        before do
          FileUtils.rm_rf(entry)
          File.write(entry, 'not ours')
          File.utime(entry_mtime, entry_mtime, entry)
        end

        it 'leaves it alone' do
          cleanup
          expect(File.exist?(entry)).to be true
        end
      end

      context 'with a symlink matching the pattern' do
        let(:target) { Dir.mktmpdir }
        let(:target_file) { File.join(target, 'precious') }
        let(:link) { File.join(base, 'bc20240101-1234-link') }

        before do
          File.write(target_file, 'keep me')
          File.symlink(target, link)
        end

        after { FileUtils.rm_rf(target) }

        it 'does not remove the link' do
          cleanup
          expect(File.symlink?(link)).to be true
        end

        it 'does not touch what it points to' do
          cleanup
          expect(File.exist?(target_file)).to be true
        end
      end

      context 'when an entry vanishes while being inspected (a concurrent run removed it)' do
        before do
          allow(File).to receive(:mtime).and_call_original
          allow(File).to receive(:mtime).with(entry).and_raise(Errno::ENOENT)
        end

        it 'does not raise' do
          expect { cleanup }.not_to raise_error
        end
      end
    end

    context 'when the base directory cannot be read' do
      before do
        allow(Dir).to receive(:children).and_call_original
        allow(Dir).to receive(:children).with(base).and_raise(Errno::EACCES)
      end

      it 'does not raise' do
        expect { cleanup }.not_to raise_error
      end

      it 'returns false' do
        expect(cleanup).to be false
      end

      it 'logs why' do
        cleanup
        expect(BandcampDlRb).to have_received(:log)
          .with(/\ACould not clean up partial downloads in #{Regexp.escape(base)}: /)
      end
    end

    context 'with a directory made by temp_dir_for' do
      let(:entry) { described_class.temp_dir_for(nil, base) }
      let(:old) { Time.now - (48 * 60 * 60) }

      before { File.utime(old, old, entry) }

      it 'recognises it as a partial download' do
        cleanup
        expect(Dir.exist?(entry)).to be false
      end
    end
  end
end
