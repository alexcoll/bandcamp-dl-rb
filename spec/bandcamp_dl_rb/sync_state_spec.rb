# frozen_string_literal: true

require_relative '../spec_helper'

RSpec.describe BandcampDlRb::SyncState do
  include_context 'with a temporary directory'

  let(:path) { File.join(dest, '.bandcamp-sync.json') }

  before { allow(BandcampDlRb).to receive(:log) }

  def record(results = { 'a1' => :downloaded }, full: false, at: path)
    described_class.new(at).record(results, username: 'testuser', include_hidden: false, full: full)
  end

  def state(at = path)
    JSON.parse(File.read(at))
  end

  context 'with no file yet' do
    it 'writes the keys in order, old ones first' do
      record(full: true)
      expect(state.keys).to eq(%w[last_sync username item_count item_ids items last_full_sync])
    end

    it 'stores each result under its item key' do
      record({ 'a1' => :downloaded, 't2' => :failed })
      expect(state['items'].transform_values { |e| e['result'] }).to eq('a1' => 'downloaded', 't2' => 'failed')
    end

    it 'creates a missing parent directory' do
      nested = File.join(dest, 'a', 'b', 'state.json')
      record(at: nested)
      expect(File.file?(nested)).to be(true)
    end

    it 'says where it saved' do
      record
      expect(BandcampDlRb).to have_received(:log).with("\nSync state saved to #{path}")
    end
  end

  context 'with an existing file' do
    before { record({ 'a1' => :downloaded }, full: true) }

    it 'merges new items into it' do
      record({ 'a2' => :skipped })
      expect(state['items'].keys).to contain_exactly('a1', 'a2')
    end

    it 'keeps the full-sync record through a partial run' do
      expect { record({ 'a2' => :skipped }) }.not_to(change { state['last_full_sync'] })
    end

    it 'replaces the full-sync record on the next full run' do
      record({ 'a1' => :skipped, 'a2' => :downloaded }, full: true)
      expect(state['last_full_sync']).to include('item_count' => 2)
    end

    it 'leaves no temporary file behind' do
      record
      expect(Dir.children(dest)).to eq(['.bandcamp-sync.json'])
    end
  end

  context 'with a file from 1.5.1 or earlier' do
    let(:old) do
      { 'last_sync' => '2025-01-01T00:00:00+00:00', 'username' => 'u', 'item_count' => 2, 'item_ids' => %w[a8 a9] }
    end

    before { File.write(path, JSON.generate(old)) }

    it 'merges its ids with the new ones' do
      record
      expect(state.values_at('item_ids', 'item_count')).to eq([%w[a8 a9 a1], 3])
    end

    it 'drops a carried-over id once that item fails' do
      record({ 'a9' => :failed })
      expect(state['item_ids']).to eq(['a8'])
    end

    it 'does not set the file aside' do
      record
      expect(File.exist?("#{path}.corrupt")).to be(false)
    end
  end

  context 'with keys it does not know' do
    before do
      File.write(path, JSON.generate('item_ids' => [], 'items' => {}, 'note' => 'mine'))
      record
    end

    it 'keeps them' do
      expect(state['note']).to eq('mine')
    end
  end

  {
    'invalid JSON' => '{"items": {',
    'an empty file' => '',
    'bytes that are not UTF-8' => "{\"item_ids\": [\"\xFF\"]}".b,
    'a JSON array' => '[1, 2]',
    'JSON null' => 'null',
    'ids that are not a list' => '{"item_ids": "a1"}',
    'items that are not an object' => '{"item_ids": [], "items": []}',
    'an unrelated object' => '{"hello": "world"}'
  }.each do |description, content|
    context "with #{description}" do
      before do
        File.binwrite(path, content)
        record
      end

      it 'starts a fresh record' do
        expect(state['items'].keys).to eq(['a1'])
      end

      it 'keeps the unreadable file beside it' do
        expect(File.binread("#{path}.corrupt")).to eq(content.b)
      end

      it 'says what it did' do
        expect(BandcampDlRb).to have_received(:log).with(/Unrecognized sync state file moved to .*\.corrupt/)
      end
    end
  end

  # Stands in for a full disk or a killed process: whatever goes wrong before
  # the new file is in place, the old one must survive.
  context 'when the new file cannot be put in place' do
    before do
      record({ 'a1' => :downloaded })
      allow(File).to receive(:rename).and_raise(Errno::ENOSPC)
    end

    it 'leaves the previous contents intact' do
      expect { record({ 'a2' => :failed }) }.not_to(change { File.read(path) })
    end

    it 'removes the temporary file' do
      record({ 'a2' => :failed })
      expect(Dir.children(dest)).to eq(['.bandcamp-sync.json'])
    end

    it 'does not raise' do
      expect { record({ 'a2' => :failed }) }.not_to raise_error
    end

    it 'says why' do
      record({ 'a2' => :failed })
      expect(BandcampDlRb).to have_received(:log).with(/Could not save sync state to .*No space left/i)
    end
  end

  context 'when the path is a directory' do
    before { Dir.mkdir(path) }

    it 'says it could not save' do
      record
      expect(BandcampDlRb).to have_received(:log).with(/Could not save sync state to .*not a regular file/)
    end

    it 'leaves it in place' do
      record
      expect(File.directory?(path)).to be(true)
    end
  end

  # e.g. --state-file /dev/null, which must not be replaced or moved aside.
  context 'when the path is a device' do
    it 'leaves it alone' do
      allow(File).to receive(:rename)
      record(at: File::NULL)
      expect(File).not_to have_received(:rename)
    end
  end

  context 'when the existing file cannot be read' do
    before do
      File.write(path, 'precious')
      allow(File).to receive(:read).and_call_original
      allow(File).to receive(:read).with(File.realpath(path), any_args).and_raise(Errno::EACCES)
    end

    it 'does not overwrite it' do
      record
      expect(File.binread(path)).to eq('precious')
    end
  end

  context 'when the path is a symlink' do
    let(:target) { File.join(dest, 'elsewhere.json') }

    before { File.symlink(target, path) }

    it 'writes through to the target' do
      record
      expect(state(target)['items'].keys).to eq(['a1'])
    end

    it 'keeps the link' do
      2.times { record }
      expect(File.symlink?(path)).to be(true)
    end
  end
end
