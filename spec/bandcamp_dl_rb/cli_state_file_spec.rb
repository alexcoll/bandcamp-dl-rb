# frozen_string_literal: true

require_relative '../spec_helper'

# What whole CLI runs leave behind in the sync state file.
RSpec.describe BandcampDlRb::CLI do
  include BandcampFixtures

  include_context 'with a temporary directory'

  let(:state_file) { File.join(dest, '.bandcamp-sync.json') }
  let(:collection_items) do
    [
      sale_item(id: 100, artist: 'Radiohead', title: 'Kid A', 'purchased' => '01 Jan 2020 00:00:00 GMT'),
      sale_item(id: 200, artist: 'Radiohead', title: 'Amnesiac', 'purchased' => '01 Jan 2021 00:00:00 GMT'),
      sale_item(id: 300, artist: 'Aphex Twin', title: 'Windowlicker', type: 't',
                'tralbum_id' => 777, 'purchased' => '01 Jan 2022 00:00:00 GMT'),
      sale_item(id: 400, artist: 'Burial', title: 'Untrue', 'purchased' => '01 Jan 2023 00:00:00 GMT')
    ]
  end
  let(:track_url) { 'https://aphextwin.bandcamp.com/track/windowlicker' }
  # Result per sale_item_id; anything unlisted is downloaded.
  let(:outcomes) { {} }

  before do
    allow(BandcampDlRb::Downloader).to receive(:cleanup_old_partial_downloads)
    allow(BandcampDlRb::CookieExtractor).to receive(:get_identity_cookie).and_return('test-identity')
    allow(BandcampDlRb::Downloader).to receive(:download_album) do |_client, item, *_args, **_kwargs|
      outcome = outcomes.fetch(item['sale_item_id'], :downloaded)
      outcome == :raise ? raise('boom') : outcome
    end
    stub_request(:get, 'https://bandcamp.com/testuser')
      .to_return(body: pagedata_page(collection_blob(collection_items)))
    stub_request(:get, track_url)
      .to_return(body: tralbum_page(artist: 'Aphex Twin', title: 'Windowlicker', id: 777, item_type: 'track'))
  end

  # BandcampDlRb.log writes with `warn`, so $stderr has to be taken over too.
  def sync(*flags)
    warnings = StringIO.new
    previous = $stderr
    begin
      $stderr = warnings
      code = described_class.run(['--library', dest, *flags, 'testuser'], out: StringIO.new, err: warnings)
    ensure
      $stderr = previous
    end
    { exit_code: code, output: warnings.string }
  end

  def state
    JSON.parse(File.read(state_file))
  end

  def results
    state['items'].transform_values { |entry| entry['result'] }
  end

  describe 'per-item results' do
    let(:outcomes) { { 200 => :skipped, 300 => :failed, 400 => :unavailable } }
    let(:expected) do
      { 'a100' => 'downloaded', 'a200' => 'skipped', 't300' => 'failed', 'a400' => 'unavailable' }
    end

    it 'records what happened to each item' do
      sync
      expect(results).to eq(expected)
    end

    it 'records the same in parallel' do
      sync('--jobs', '3')
      expect(results).to eq(expected)
    end

    it 'records an item whose download raised in a worker as failed' do
      outcomes[100] = :raise
      sync('--jobs', '2')
      expect(results['a100']).to eq('failed')
    end

    it 'stamps each item with the time of the run' do
      sync
      expect(state['items']['a100']['at']).to eq(state['last_sync'])
    end

    it 'replaces an earlier result when the item is attempted again' do
      sync
      outcomes[300] = :downloaded
      sync
      expect(results['t300']).to eq('downloaded')
    end
  end

  # Removing, renaming or retyping any of these is a MAJOR version change (see
  # CLAUDE.md): 1.5.1 and earlier wrote exactly these four.
  describe 'the keys written by 1.5.1' do
    let(:outcomes) { { 200 => :skipped, 300 => :failed, 400 => :unavailable } }

    before { sync }

    it 'keeps each of them with its type' do
      expect(state).to include('last_sync' => String, 'username' => String, 'item_count' => Integer,
                               'item_ids' => all(be_a(String)))
    end

    it 'keeps last_sync in ISO 8601' do
      expect { Time.iso8601(state['last_sync']) }.not_to raise_error
    end

    it 'lists only the items that are in the library' do
      expect(state['item_ids']).to contain_exactly('a100', 'a200')
    end

    it 'counts the listed ids' do
      expect(state['item_count']).to eq(2)
    end

    it 'keeps the other ids through a partial run' do
      sync('--items', 'a100')
      expect(state['item_ids']).to contain_exactly('a100', 'a200')
    end

    it 'adds an item once it downloads' do
      outcomes[300] = :downloaded
      sync('--items', 't300')
      expect(state['item_ids']).to contain_exactly('a100', 'a200', 't300')
    end

    it 'drops an item whose latest attempt failed' do
      outcomes[100] = :failed
      sync('--items', 'a100')
      expect(state.values_at('item_ids', 'item_count')).to eq([['a200'], 1])
    end
  end

  describe 'a full run' do
    it 'records the full sync' do
      sync
      expect(state['last_full_sync']).to include('username' => 'testuser', 'item_count' => 4, 'include_hidden' => false)
    end

    it 'records that hidden items were included' do
      sync('--include-hidden')
      expect(state['last_full_sync']).to include('include_hidden' => true)
    end

    it 'records the full sync even when some items failed' do
      outcomes[300] = :failed
      sync
      expect(state['last_full_sync']).to include('item_count' => 4)
    end
  end

  describe 'a partial run after a full one' do
    before { sync }

    # Backdated so that a rewrite would show even within the same second.
    let!(:full_sync) do
      sync
      data = state
      data['last_full_sync']&.store('at', '2001-01-01T00:00:00+00:00')
      File.write(state_file, JSON.generate(data))
      data['last_full_sync']
    end

    {
      '--items' => ['--items', 'a100'],
      '--filter' => ['--filter', 'aphex'],
      '--url' => ['--url', 'https://aphextwin.bandcamp.com/track/windowlicker'],
      '--since' => ['--since', '2022-06-01'],
      '--until' => ['--until', '2020-06-01']
    }.each do |flag, argv|
      context "with #{flag}" do
        before { sync(*argv) }

        it 'keeps the full-sync record' do
          expect(state['last_full_sync']).to eq(full_sync)
        end

        it 'keeps the items it did not attempt' do
          expect(results.keys).to contain_exactly('a100', 'a200', 't300', 'a400')
        end
      end
    end

    it 'updates the result of the items it did attempt' do
      outcomes[100] = :skipped
      sync('--items', 'a100')
      expect(results).to include('a100' => 'skipped', 'a200' => 'downloaded')
    end
  end

  context 'with only a partial run' do
    it 'claims no full sync' do
      sync('--items', 'a100')
      expect(state).not_to have_key('last_full_sync')
    end
  end

  context 'with a state file written by an earlier release' do
    let(:old) do
      { 'last_sync' => '2025-01-01T00:00:00+00:00', 'username' => 'testuser',
        'item_count' => 1, 'item_ids' => ['a999'] }
    end

    before { File.write(state_file, JSON.generate(old)) }

    it 'finishes the run' do
      expect(sync[:exit_code]).to eq(0)
    end

    it 'merges into its ids rather than replacing them' do
      sync('--items', 'a100')
      expect(state['item_ids']).to contain_exactly('a999', 'a100')
    end

    it 'invents no results for the ids it carried over' do
      sync('--items', 'a100')
      expect(results.keys).to eq(['a100'])
    end
  end

  context 'with a corrupt state file' do
    before { File.write(state_file, '{"items": {') }

    it 'finishes the run' do
      expect(sync[:exit_code]).to eq(0)
    end

    it 'records the run in a fresh file' do
      sync('--items', 'a100')
      expect(results).to eq('a100' => 'downloaded')
    end
  end

  context 'when the state file cannot be written' do
    before { Dir.mkdir(state_file) }

    it 'still prints the summary and exits successfully' do
      run = sync
      expect([run[:exit_code], run[:output]]).to match([0, include('Downloaded:  4')])
    end
  end

  context 'with --dry-run' do
    before { stub_request(:get, %r{\Ahttps://bandcamp\.com/redownload/}).to_return(status: 404) }

    it 'leaves the state file alone' do
      sync('--dry-run')
      expect(File.exist?(state_file)).to be(false)
    end
  end
end
