# frozen_string_literal: true

require_relative '../spec_helper'

RSpec.describe BandcampDlRb::StateFile do
  include_context 'with a temporary directory'

  let(:path) { File.join(dest, '.bandcamp-sync.json') }
  let(:item) do
    { 'sale_item_type' => 'a', 'sale_item_id' => 7, 'band_name' => 'Radiohead', 'item_title' => 'Kid A' }
  end

  def item_for(id)
    { 'sale_item_type' => 'a', 'sale_item_id' => id, 'band_name' => "Band #{id}", 'item_title' => "Album #{id}" }
  end

  def write_json(data)
    File.write(path, JSON.generate(data))
  end

  def stored
    JSON.parse(File.read(path))
  end

  describe '.key_for' do
    it 'joins the sale item type and id' do
      expect(described_class.key_for({ 'sale_item_type' => 'a', 'sale_item_id' => 100 })).to eq('a100')
    end
  end

  describe '.load' do
    context 'when the file is missing' do
      subject(:state) { described_class.load(path) }

      it 'has no records' do
        expect(state.count).to eq(0)
      end

      it 'reports nothing as downloaded' do
        expect(state.downloaded?('a100')).to be(false)
      end

      it 'does not create the file' do
        state
        expect(File.exist?(path)).to be(false)
      end
    end

    context 'with a version 1 file' do
      subject(:state) { described_class.load(path) }

      before do
        write_json('last_sync' => '2026-01-01T00:00:00Z', 'username' => 'u',
                   'item_count' => 1, 'item_ids' => ['a100'])
      end

      it 'does not trust its item ids' do
        expect(state.downloaded?('a100')).to be(false)
      end

      it 'drops item_ids and item_count when saved' do
        state.save
        expect(stored.keys).not_to include('item_ids', 'item_count')
      end

      it 'keeps the username and last sync when saved' do
        state.save
        expect(stored).to include('username' => 'u', 'last_sync' => '2026-01-01T00:00:00Z', 'version' => 2)
      end
    end

    context 'with a version 2 file' do
      before { write_json('version' => 2, 'downloaded' => { 'a100' => { 'format' => 'flac' } }) }

      it 'reports recorded items as downloaded' do
        expect(described_class.load(path).downloaded?('a100')).to be(true)
      end
    end

    context 'with a stray temp file from an interrupted save' do
      before do
        write_json('version' => 2, 'downloaded' => { 'a100' => {} })
        File.write("#{path}.tmp", '{half')
      end

      it 'loads the real file' do
        expect(described_class.load(path).downloaded?('a100')).to be(true)
      end

      it 'replaces the temp file on the next save' do
        described_class.load(path).record(item, 'flac')
        expect(File.exist?("#{path}.tmp")).to be(false)
      end
    end

    {
      'invalid JSON' => '{not json',
      'a top-level array' => '[]',
      'a non-object downloaded' => '{"version":2,"downloaded":[]}',
      'a null downloaded' => '{"version":2,"downloaded":null}'
    }.each do |description, content|
      context "with #{description}" do
        before { File.write(path, content) }

        it 'raises an error naming the file' do
          expect { described_class.load(path) }.to raise_error(described_class::Error, /#{Regexp.escape(path)}/)
        end
      end
    end

    context 'with a file written by a newer version' do
      before { File.write(path, '{"version":3,"downloaded":{}}') }

      it 'raises an error saying so' do
        expect { described_class.load(path) }.to raise_error(described_class::Error, /newer version/)
      end

      it 'leaves the file as it was' do
        begin
          described_class.load(path)
        rescue described_class::Error
          nil
        end
        expect(File.read(path)).to eq('{"version":3,"downloaded":{}}')
      end
    end

    context 'when the path is a directory' do
      before { FileUtils.mkdir_p(path) }

      it 'raises an error naming the file' do
        expect { described_class.load(path) }.to raise_error(described_class::Error, /#{Regexp.escape(path)}/)
      end
    end
  end

  describe '#record' do
    subject(:state) { described_class.load(path) }

    it 'saves the entry straight away' do
      state.record(item, 'flac')
      expect(stored['downloaded']['a7']).to include('artist' => 'Radiohead', 'title' => 'Kid A', 'format' => 'flac',
                                                    'downloaded_at' => a_kind_of(String))
    end

    it 'writes a version 2 file' do
      state.record(item, 'flac')
      expect(stored['version']).to eq(2)
    end

    it 'leaves no temp file behind' do
      state.record(item, 'flac')
      expect(File.exist?("#{path}.tmp")).to be(false)
    end

    it 'keeps records from earlier runs' do
      write_json('version' => 2, 'downloaded' => { 'a100' => { 'format' => 'flac' } })
      state.record(item, 'flac')
      expect(stored['downloaded'].keys).to contain_exactly('a100', 'a7')
    end

    it 'updates an existing entry instead of adding another' do
      state.record(item, 'flac')
      expect { state.record(item, 'flac') }.not_to(change(state, :count))
    end

    it 'refreshes downloaded_at for an existing entry' do
      allow(Time).to receive(:now).and_return(Time.utc(2026, 1, 1), Time.utc(2026, 6, 1))
      state.record(item, 'flac')
      state.record(item, 'flac')
      expect(stored['downloaded']['a7']['downloaded_at']).to eq(Time.utc(2026, 6, 1).iso8601)
    end

    it 'keeps every record when threads record at once' do
      Array.new(8) { |i| Thread.new { state.record(item_for(i), 'flac') } }.each(&:join)
      expect(described_class.load(path).count).to eq(8)
    end

    context 'with save: false' do
      before { state.record(item, 'flac', save: false) }

      it 'does not write the file' do
        expect(File).not_to exist(path)
      end

      it 'counts the album as downloaded' do
        expect(state.downloaded?('a7')).to be(true)
      end

      it 'writes the entry on the next save' do
        state.save
        expect(stored['downloaded']).to have_key('a7')
      end
    end
  end

  describe '#save' do
    subject(:state) { described_class.load(path) }

    it 'stamps the username and sync time when asked' do
      state.save(username: 'me', touch_sync: true)
      expect(stored['username']).to eq('me')
    end

    it 'writes a parseable sync time when asked' do
      state.save(username: 'me', touch_sync: true)
      expect { Time.iso8601(stored['last_sync']) }.not_to raise_error
    end

    it 'leaves the sync time alone by default' do
      state.save
      expect(stored).not_to have_key('last_sync')
    end

    it 'creates a missing parent directory' do
      nested = described_class.load(File.join(dest, 'a', 'b', 'state.json'))
      nested.save
      expect(File.exist?(File.join(dest, 'a', 'b', 'state.json'))).to be(true)
    end

    it 'raises an error when the parent is a regular file' do
      File.write(File.join(dest, 'blocker'), '')
      blocked = described_class.load(File.join(dest, 'blocker', 'state.json'))
      expect { blocked.save }.to raise_error(described_class::Error, /blocker/)
    end

    it 'syncs the temp file to disk before renaming it' do
      allow(File).to receive(:open).and_wrap_original do |original, *args, &block|
        original.call(*args) do |file|
          allow(file).to receive(:fsync).and_call_original
          block.call(file).tap { expect(file).to have_received(:fsync) }
        end
      end
      state.save
    end

    context 'when the rename fails' do
      before do
        File.write(path, '{"version":2,"downloaded":{"a1":{}}}')
        allow(File).to receive(:rename).and_raise(Errno::EACCES)
      end

      it 'raises an error naming the file' do
        expect { state.save }.to raise_error(described_class::Error, /#{Regexp.escape(path)}/)
      end

      it 'keeps the earlier file' do
        begin
          state.save
        rescue described_class::Error
          nil
        end
        expect(stored['downloaded']).to eq('a1' => {})
      end

      it 'removes the temp file' do
        begin
          state.save
        rescue described_class::Error
          nil
        end
        expect(File.exist?("#{path}.tmp")).to be(false)
      end
    end
  end
end
