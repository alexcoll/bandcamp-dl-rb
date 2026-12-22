# frozen_string_literal: true

require_relative '../spec_helper'

RSpec.shared_examples 'a JSON API reader' do
  subject(:parsed) { client.public_send(reader_method, *reader_args) }

  before { stub_request(:post, api_url).to_return(body: api_body) }

  context 'when the server returns JSON' do
    it 'parses the body' do
      expect(parsed).to eq(expected)
    end
  end

  context 'when the server rejects the request' do
    before { stub_request(:post, api_url).to_return(status: 500, body: 'boom') }

    it { is_expected.to be_nil }
  end

  context 'when the request fails' do
    before { stub_request(:post, api_url).to_raise(StandardError) }

    it { is_expected.to be_nil }
  end
end

RSpec.shared_examples 'a paged collection request' do
  it 'sends the fan id, page size and cursor' do
    stub_request(:post, api_url).to_return(body: api_body)
    client.public_send(reader_method, *reader_args)
    body = { 'fan_id' => BandcampFixtures::FAN_ID, 'count' => 100, 'older_than_token' => 'token' }
    expect(a_request(:post, api_url).with(body: body)).to have_been_made
  end
end

RSpec.describe BandcampDlRb::Client do
  subject(:client) { described_class.new(identity) }

  let(:identity) { 'test-identity-value' }
  let(:username) { 'testuser' }
  let(:profile_url) { 'https://bandcamp.com/testuser' }

  let(:sending_args) { [] }

  include BandcampFixtures

  shared_examples 'an unauthenticated request' do
    it 'omits the Cookie header' do
      client.public_send(sending_method, url, *sending_args)
      expect(a_request(:any, url).with { |req| !req.headers.key?('Cookie') }).to have_been_made
    end
  end

  it 'exposes the identity' do
    expect(client.identity).to eq(identity)
  end

  describe '#get' do
    subject(:response) { client.get(url) }

    let(:url) { 'https://bandcamp.com/api/test' }

    before { stub_request(:get, url).to_return(body: '{}') }

    context 'with the apex domain' do
      let(:url) { 'https://bandcamp.com/api/test' }

      it 'sends the identity cookie' do
        client.get(url)
        expect(a_request(:get, url).with(headers: { 'Cookie' => "identity=#{identity}" })).to have_been_made
      end
    end

    context 'with a bandcamp.com subdomain' do
      let(:url) { 'https://radiohead.bandcamp.com/album/in-rainbows' }

      it 'sends the identity cookie' do
        client.get(url)
        expect(a_request(:get, url).with(headers: { 'Cookie' => "identity=#{identity}" })).to have_been_made
      end
    end

    context 'with a host off the allowlist' do
      let(:url) { 'https://example.com/api/test' }
      let(:sending_method) { :get }

      it_behaves_like 'an unauthenticated request'
    end

    context 'with a lookalike domain' do
      let(:url) { 'https://notbandcamp.com/api/test' }
      let(:sending_method) { :get }

      it_behaves_like 'an unauthenticated request'
    end

    context 'when the server responds' do
      it 'returns the response' do
        expect(response.code).to eq('200')
      end
    end
  end

  describe '#post_json' do
    subject(:response) { client.post_json(url, payload) }

    let(:url) { 'https://bandcamp.com/api/x' }
    let(:payload) { { 'a' => 1 } }

    before { stub_request(:post, url).to_return(body: '{}') }

    context 'with an allowlisted host' do
      let(:sending_args) { [payload] }

      it 'sends the JSON body' do
        client.post_json(url, payload)
        expect(a_request(:post, url).with(body: '{"a":1}')).to have_been_made
      end

      it 'sets a JSON content type' do
        client.post_json(url, payload)
        expect(a_request(:post, url).with(headers: { 'Content-Type' => 'application/json' })).to have_been_made
      end

      it 'sends the identity cookie' do
        client.post_json(url, payload)
        expect(a_request(:post, url).with(headers: { 'Cookie' => "identity=#{identity}" })).to have_been_made
      end
    end

    context 'with a host off the allowlist' do
      let(:url) { 'https://example.com/api/x' }
      let(:sending_method) { :post_json }
      let(:sending_args) { [payload] }

      it_behaves_like 'an unauthenticated request'
    end

    context 'when the server responds' do
      it 'returns the response' do
        expect(response.code).to eq('200')
      end
    end
  end

  describe '#get_pagedata' do
    subject(:pagedata) { client.get_pagedata(profile_url) }

    context 'with a pagedata div' do
      let(:blob) { { 'collection_count' => 1, 'fan_data' => { 'fan_id' => 4242 } } }

      before { stub_request(:get, profile_url).to_return(body: pagedata_page(blob)) }

      it 'returns the decoded data-blob' do
        expect(pagedata).to eq(blob)
      end
    end

    context 'without a pagedata div' do
      before { stub_request(:get, profile_url).to_return(body: '<html>No pagedata here</html>') }

      it { is_expected.to be_nil }
    end

    context 'when the server rejects the request' do
      before { stub_request(:get, profile_url).to_return(status: 404) }

      it { is_expected.to be_nil }
    end

    context 'when the request fails' do
      before { stub_request(:get, profile_url).to_raise(StandardError) }

      it { is_expected.to be_nil }
    end

    context 'with a value for a removed page' do
      subject(:pagedata) { client.get_pagedata(profile_url, gone: :gone) }

      [404, 410].each do |status|
        it "returns it on #{status}" do
          stub_request(:get, profile_url).to_return(status: status)
          expect(pagedata).to eq(:gone)
        end
      end

      it 'still returns nil on a server error' do
        stub_request(:get, profile_url).to_return(status: 500)
        expect(pagedata).to be_nil
      end
    end
  end

  describe '#get_html' do
    subject(:html) { client.get_html(url) }

    let(:url) { 'https://radiohead.bandcamp.com/album/in-rainbows' }

    context 'when the page loads' do
      before { stub_request(:get, url).to_return(body: '<html>OK</html>') }

      it { is_expected.to eq('<html>OK</html>') }
    end

    context 'when the page does not exist' do
      let(:url) { 'https://radiohead.bandcamp.com/album/missing' }

      before { stub_request(:get, url).to_return(status: 404) }

      it { is_expected.to be_nil }
    end

    context 'when the request fails' do
      before { stub_request(:get, url).to_raise(StandardError) }

      it { is_expected.to be_nil }
    end
  end

  describe '#get_collection' do
    subject(:items) { client.get_collection(username, **options) }

    let(:options) { {} }
    let(:albums) { [sale_item(id: 100, artist: 'Artist One', title: 'Album One')] }
    let(:blob) { collection_blob(albums) }

    before { stub_request(:get, profile_url).to_return(body: pagedata_page(blob)) }

    context 'when the profile page lists a purchase' do
      it 'keys the item by sale item id' do
        expect(items.keys).to eq(['a100'])
      end

      it 'attaches the redownload url' do
        expect(items['a100']['redownload_url']).to eq(redownload_url('a100'))
      end
    end

    context 'when an item has no redownload url' do
      let(:blob) { collection_blob(albums, downloadable: false) }

      it 'drops the item' do
        expect(items).to eq({})
      end
    end

    context 'when the profile page has no pagedata' do
      before { stub_request(:get, profile_url).to_return(status: 404) }

      it { is_expected.to eq({}) }
    end

    context 'when the page carries no collection count' do
      let(:blob) { { 'fan_data' => { 'fan_id' => BandcampFixtures::FAN_ID } } }

      it { is_expected.to eq({}) }
    end

    context 'when the page has an unexpected shape' do
      let(:message) do
        "Could not read collection data for 'testuser'; " \
          "the profile may be private or Bandcamp's page format may have changed"
      end

      {
        'no fan_data' => ->(page) { page.delete('fan_data') },
        'a fan_data that is not an object' => ->(page) { page['fan_data'] = 'private' },
        'no fan_id' => ->(page) { page['fan_data'].delete('fan_id') },
        'no item_cache' => ->(page) { page.delete('item_cache') },
        'an item_cache that is not an object' => ->(page) { page['item_cache'] = [] },
        'no cached collection' => ->(page) { page['item_cache'].delete('collection') },
        'a cached collection that is a list' => ->(page) { page['item_cache']['collection'] = [] },
        'no collection_data' => ->(page) { page.delete('collection_data') },
        'a collection_data that is not an object' => ->(page) { page['collection_data'] = 'private' }
      }.each do |shape, damage|
        context "with #{shape}" do
          let(:blob) { collection_blob(albums, last_token: 'tok-0').tap { |page| damage.call(page) } }

          it { is_expected.to eq({}) }

          it 'explains why' do
            expect { items }.to output(a_string_including(message)).to_stderr
          end

          it 'does not page through the collection' do
            items
            expect(a_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL)).not_to have_been_made
          end
        end
      end

      context 'with a blob that is not an object' do
        let(:blob) { ['unexpected'] }

        it { is_expected.to eq({}) }

        it 'explains why' do
          expect { items }.to output(a_string_including(message)).to_stderr
        end
      end
    end

    context 'when the collection is empty' do
      let(:albums) { [] }

      it 'does not report an unreadable page' do
        expect { items }.not_to output(/Could not read collection data/).to_stderr
      end
    end

    context 'when the cached collection holds an entry that is not an object' do
      let(:blob) do
        collection_blob(albums).tap { |page| page['item_cache']['collection']['junk'] = 'private' }
      end

      it 'keeps the real items' do
        expect(items.keys).to eq(['a100'])
      end
    end

    context 'when redownload_urls is not an object' do
      let(:blob) do
        collection_blob(albums).tap { |page| page['collection_data']['redownload_urls'] = [] }
      end

      it 'drops the items it cannot link' do
        expect(items).to eq({})
      end
    end

    context 'when hidden items are requested but the hidden cache is not an object' do
      let(:blob) { collection_blob(albums).tap { |page| page['item_cache']['hidden'] = [] } }
      let(:options) { { include_hidden: true } }

      it 'keeps the visible items' do
        expect(items.keys).to eq(['a100'])
      end
    end

    context 'when hidden items are requested from a page without any' do
      let(:blob) do
        collection_blob(albums).tap do |page|
          page['item_cache'].delete('hidden')
          page.delete('hidden_data')
        end
      end
      let(:options) { { include_hidden: true } }

      it 'keeps the visible items' do
        expect(items.keys).to eq(['a100'])
      end
    end

    context 'when hidden items are requested' do
      let(:hidden) { [sale_item(id: 300, artist: 'Hidden Artist', title: 'Hidden Album')] }
      let(:blob) { collection_blob(albums, hidden: hidden) }
      let(:options) { { include_hidden: true } }

      it 'includes the hidden items' do
        expect(items.keys).to contain_exactly('a100', 'a300')
      end

      it 'resolves the hidden download url' do
        expect(items['a300']['redownload_url']).to eq(redownload_url('a300'))
      end
    end

    context 'when the hidden list runs past the profile page' do
      let(:hidden) { [sale_item(id: 300, artist: 'Hidden Artist', title: 'Hidden Album')] }
      let(:paged) { sale_item(id: 301, artist: 'Hidden Artist', title: 'Paged Album') }
      let(:blob) { collection_blob(albums, hidden: hidden, hidden_last_token: 'hidden-tok') }
      let(:options) { { include_hidden: true } }

      before do
        stub_request(:post, BandcampDlRb::HIDDEN_ITEMS_URL)
          .to_return(body: JSON.generate(page_response([paged])))
      end

      it 'includes the paged hidden items' do
        expect(items.keys).to contain_exactly('a100', 'a300', 'a301')
      end

      it 'attaches the paged download url' do
        expect(items['a301']['redownload_url']).to eq(redownload_url('a301'))
      end

      it 'pages from the hidden cursor' do
        items
        body = hash_including('fan_id' => BandcampFixtures::FAN_ID, 'older_than_token' => 'hidden-tok')
        expect(a_request(:post, BandcampDlRb::HIDDEN_ITEMS_URL).with(body: body)).to have_been_made.once
      end
    end

    context 'when hidden items are not requested' do
      let(:hidden) { [sale_item(id: 300, artist: 'Hidden Artist', title: 'Hidden Album')] }
      let(:blob) { collection_blob(albums, hidden: hidden, hidden_last_token: 'hidden-tok') }

      it 'leaves them out' do
        expect(items.keys).to eq(['a100'])
      end
    end

    context 'when the hidden item count is null' do
      # Bandcamp omits the count if the hidden list was never paginated.
      let(:hidden) { [sale_item(id: 300, artist: 'Hidden Artist', title: 'Hidden Album')] }
      let(:blob) do
        collection_blob(albums, hidden: hidden).tap { |b| b['hidden_data']['item_count'] = nil }
      end
      let(:options) { { include_hidden: true } }

      it 'still finds the visible and hidden items' do
        expect(items.keys).to contain_exactly('a100', 'a300')
      end
    end

    context 'when date filters are given' do
      let(:albums) do
        [
          sale_item(id: 100, artist: 'One', title: 'Album One',
                    'purchased' => '01 Jan 2023 00:00:00 GMT'),
          sale_item(id: 200, artist: 'Two', title: 'Album Two',
                    'purchased' => '01 Jan 2024 00:00:00 GMT'),
          sale_item(id: 300, artist: 'Three', title: 'Album Three',
                    'purchased' => '01 Jan 2025 00:00:00 GMT')
        ]
      end

      context 'with a since date' do
        let(:options) { { since: Date.new(2024, 1, 1) } }

        it 'keeps purchases on or after it' do
          expect(items.keys).to contain_exactly('a200', 'a300')
        end
      end

      context 'with an until date' do
        let(:options) { { until_date: Date.new(2024, 1, 1) } }

        it 'keeps purchases before it' do
          expect(items.keys).to contain_exactly('a100')
        end
      end

      context 'with a date range' do
        let(:options) { { since: Date.new(2024, 1, 1), until_date: Date.new(2025, 1, 1) } }

        it 'keeps purchases inside it' do
          expect(items.keys).to contain_exactly('a200')
        end
      end

      context 'without a filter' do
        it 'keeps every purchase' do
          expect(items.keys).to contain_exactly('a100', 'a200', 'a300')
        end
      end

      context 'with an item bought before filtering existed' do
        let(:albums) do
          [sale_item(id: 400, artist: 'Four', title: 'Album Four')]
        end
        let(:options) { { since: Date.new(2024, 1, 1) } }

        it 'keeps the item' do
          expect(items.keys).to eq(['a400'])
        end
      end

      context 'with an unparseable purchase date' do
        let(:albums) do
          [sale_item(id: 400, artist: 'Four', title: 'Album Four', 'purchased' => 'not-a-date')]
        end
        let(:options) { { since: Date.new(2024, 1, 1) } }

        it 'keeps the item' do
          expect(items.keys).to eq(['a400'])
        end
      end
    end

    # Bandcamp's cursor advances by less than a page, so consecutive pages overlap.
    context 'when pages overlap' do
      let(:cursor_step) { 20 }
      let(:total_items) { 172 }
      let(:page_size) { BandcampDlRb::DEFAULT_PAGE_SIZE }
      let(:requested_counts) { [] }
      let(:all_items) do
        Array.new(total_items) { |n| sale_item(id: 1_000_000 + n, artist: "Artist #{n}", title: "Album #{n}") }
      end
      let(:blob) { collection_blob([], last_token: 'tok-0') }

      def page_from(offset)
        window = all_items[offset, page_size] || []
        next_offset = [offset + cursor_step, total_items].min
        page_response(window, more_available: next_offset < total_items, last_token: "tok-#{next_offset}")
      end

      before do
        stub_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL).to_return do |request|
          payload = JSON.parse(request.body)
          requested_counts << payload['count']
          offset = payload.fetch('older_than_token').split('-').last.to_i
          { body: JSON.generate(page_from(offset)) }
        end
      end

      it 'walks past the first page' do
        expect(items.length).to eq(total_items)
      end

      it 'reaches the tail of the collection' do
        expect(items.keys).to include(item_key(all_items.last))
      end

      it 'defaults the page size' do
        items
        expect(requested_counts).to all(eq(BandcampDlRb::DEFAULT_PAGE_SIZE))
      end

      context 'with a configured page size' do
        subject(:client) { described_class.new(identity, page_size: page_size) }

        let(:page_size) { 40 }

        it 'asks for that many per page' do
          items
          expect(requested_counts).to all(eq(40))
        end
      end

      context 'when the server never runs out of pages' do
        before do
          stub_const('BandcampDlRb::Client::MAX_PAGES', 3)
          page = 0
          stub_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL).to_return do
            page += 1
            response = page_response(all_items.first(3), more_available: page < 10, last_token: "tok-#{page}")
            { body: JSON.generate(response) }
          end
        end

        it 'stops at the page cap' do
          items
          expect(a_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL)).to have_been_made.times(3)
        end
      end

      context 'when the cursor stops advancing' do
        before do
          stub_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL).to_return(
            body: JSON.generate(page_response(all_items.first(3), more_available: true, last_token: 'tok-0'))
          )
        end

        it 'stops after one page' do
          items
          expect(a_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL)).to have_been_made.once
        end
      end

      context 'when a page comes back empty' do
        before do
          stub_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL).to_return(
            body: JSON.generate(page_response([], more_available: true, last_token: 'tok-9'))
          )
        end

        it 'stops after one page' do
          items
          expect(a_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL)).to have_been_made.once
        end
      end

      context 'when a page returns no token' do
        before do
          stub_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL).to_return(
            body: JSON.generate(page_response(all_items.first(3), more_available: true, last_token: nil))
          )
        end

        it 'stops after one page' do
          items
          expect(a_request(:post, BandcampDlRb::COLLECTION_ITEMS_URL)).to have_been_made.once
        end
      end
    end
  end

  describe '#collection_summary' do
    let(:expected) { { 'item_count' => 42 } }
    let(:api_body) { '{"collection_summary": {"item_count": 42}}' }
    let(:api_url) { BandcampDlRb::COLLECTION_SUMMARY_URL }
    let(:reader_args) { [] }
    let(:reader_method) { :collection_summary }

    it_behaves_like 'a JSON API reader'
  end

  describe '#fetch_collection_items' do
    let(:expected) { { 'items' => [{ 'id' => 1 }], 'more_available' => false } }
    let(:api_body) { '{"items": [{"id": 1}], "more_available": false}' }
    let(:api_url) { BandcampDlRb::COLLECTION_ITEMS_URL }
    let(:reader_args) { [BandcampFixtures::FAN_ID, 'token', 100] }
    let(:reader_method) { :fetch_collection_items }

    it_behaves_like 'a JSON API reader'
    it_behaves_like 'a paged collection request'
  end

  describe '#fetch_hidden_items' do
    let(:expected) { { 'items' => [{ 'id' => 1 }], 'more_available' => false } }
    let(:api_body) { '{"items": [{"id": 1}], "more_available": false}' }
    let(:api_url) { BandcampDlRb::HIDDEN_ITEMS_URL }
    let(:reader_args) { [BandcampFixtures::FAN_ID, 'token', 100] }
    let(:reader_method) { :fetch_hidden_items }

    it_behaves_like 'a JSON API reader'
    it_behaves_like 'a paged collection request'
  end

  describe '#parse_tralbum' do
    subject(:parsed) { client.parse_tralbum(html) }

    context 'with an album page' do
      let(:html) { tralbum_page(artist: 'Radiohead', title: 'In Rainbows', id: 2_162_872_411) }

      let(:expected_item) do
        {
          'band_name' => 'Radiohead',
          'item_title' => 'In Rainbows',
          'tralbum_id' => 2_162_872_411,
          'tralbum_type' => 'a'
        }
      end

      it 'maps the page onto a download item' do
        expect(parsed).to eq(
          expected_item
        )
      end
    end

    context 'with a track page' do
      let(:html) { tralbum_page(artist: 'Aphex Twin', title: 'Windowlicker', id: 123_456, item_type: 'track') }

      it { expect(parsed['tralbum_type']).to eq('t') }
    end

    context 'with a single-quoted attribute' do
      let(:html) do
        %(<div data-tralbum='{"artist":"Radiohead","current":{"title":"Amnesiac"},"id":7,"item_type":"album"}'></div>)
      end

      it { expect(parsed['item_title']).to eq('Amnesiac') }
    end

    context 'without a tralbum attribute' do
      let(:html) { '<html><body>No data here</body></html>' }

      it { is_expected.to be_nil }
    end

    context 'with malformed tralbum JSON' do
      let(:html) { '<div data-tralbum="NOT_JSON"></div>' }

      it { is_expected.to be_nil }
    end
  end

  describe '#find_item_in_collection' do
    subject(:found) { client.find_item_in_collection(items, tralbum) }

    let(:items) do
      {
        'p403398974' => sale_item(id: 403_398_974, artist: 'Dizgo', title: 'Globe Hall', type: 'p',
                                  'tralbum_id' => 1_546_900_568, 'tralbum_type' => 'a'),
        'i390012675' => sale_item(id: 390_012_675, artist: 'Aphex Twin', title: 'Windowlicker', type: 'i',
                                  'tralbum_id' => 1_188_310_021, 'tralbum_type' => 't')
      }
    end

    context 'with a matching album' do
      let(:tralbum) { { 'tralbum_id' => 1_546_900_568, 'tralbum_type' => 'a' } }

      it { is_expected.to eq(items['p403398974']) }
    end

    context 'with a matching track' do
      let(:tralbum) { { 'tralbum_id' => 1_188_310_021, 'tralbum_type' => 't' } }

      it { is_expected.to eq(items['i390012675']) }
    end

    context 'with no matching tralbum id' do
      let(:tralbum) { { 'tralbum_id' => 999, 'tralbum_type' => 'a' } }

      it { is_expected.to be_nil }
    end

    context 'with a matching id but a different type' do
      let(:tralbum) { { 'tralbum_id' => 1_546_900_568, 'tralbum_type' => 't' } }

      it { is_expected.to be_nil }
    end

    context 'without any tralbum id' do
      let(:tralbum) { { 'tralbum_type' => 'a' } }

      it { is_expected.to be_nil }
    end

    # A tralbum id is not a sale id: an entry whose key happens to spell
    # "a<tralbum id>" is a different purchase.
    context 'with another purchase keyed like the tralbum id' do
      subject(:found) { client.find_item_in_collection({ 'a1546900568' => decoy }.merge(items), tralbum) }

      let(:decoy) do
        sale_item(id: 1_546_900_568, artist: 'Other', title: 'Other', 'tralbum_id' => 1, 'tralbum_type' => 'a')
      end
      let(:tralbum) { { 'tralbum_id' => 1_546_900_568, 'tralbum_type' => 'a' } }

      it { is_expected.to eq(items['p403398974']) }
    end
  end

  describe '#filter_by_ids' do
    subject(:filtered) { client.filter_by_ids(items, ids) }

    let(:items) do
      {
        'a100' => { 'band_name' => 'Radiohead', 'item_title' => 'Kid A' },
        'a200' => { 'band_name' => 'Radiohead', 'item_title' => 'Amnesiac' },
        't300' => { 'band_name' => 'Aphex Twin', 'item_title' => 'Windowlicker' }
      }
    end

    context 'with a single id' do
      let(:ids) { 'a100' }

      it { expect(filtered.keys).to eq(['a100']) }
    end

    context 'with comma-separated ids' do
      let(:ids) { 'a100,t300' }

      it { expect(filtered.keys).to contain_exactly('a100', 't300') }
    end

    context 'with an array of ids' do
      let(:ids) { %w[a100 a200] }

      it { expect(filtered.keys).to contain_exactly('a100', 'a200') }
    end

    context 'with padded ids' do
      let(:ids) { ' a100 , t300 ' }

      it { expect(filtered.keys).to contain_exactly('a100', 't300') }
    end

    context 'with an id the collection does not hold' do
      let(:ids) { 'a999' }

      it { is_expected.to eq({}) }
    end

    context 'with an empty list' do
      let(:ids) { '' }

      it { is_expected.to eq({}) }
    end
  end

  describe '#filter_collection' do
    subject(:filtered) { client.filter_collection(items, pattern) }

    let(:items) do
      {
        'a100' => { 'band_name' => 'Radiohead', 'item_title' => 'Kid A' },
        'a200' => { 'band_name' => 'Radiohead', 'item_title' => 'Amnesiac' },
        't300' => { 'band_name' => 'Aphex Twin', 'item_title' => 'Windowlicker' },
        't400' => { 'band_name' => nil, 'item_title' => 'Kid A Mnesia' }
      }
    end

    context 'with an artist substring' do
      let(:pattern) { 'Aphex' }

      it { expect(filtered.keys).to eq(['t300']) }
    end

    context 'with a title substring' do
      let(:pattern) { 'windowlicker' }

      it { expect(filtered.keys).to eq(['t300']) }
    end

    context 'with a differently cased pattern' do
      let(:pattern) { 'AMNESIAC' }

      it { expect(filtered.keys).to eq(['a200']) }
    end

    context 'with a substring spanning both fields' do
      let(:pattern) { 'kid' }

      it { expect(filtered.keys).to contain_exactly('a100', 't400') }
    end

    context 'with a precompiled Regexp' do
      let(:pattern) { Regexp.new('aphex', Regexp::IGNORECASE) }

      it { expect(filtered.keys).to eq(['t300']) }
    end

    context 'with a pattern nothing matches' do
      let(:pattern) { 'zzzz' }

      it { is_expected.to eq({}) }
    end

    context 'with an item whose artist is nil' do
      # "a mnesia" rather than "mnesia": the latter is a substring of
      # "Amnesiac" and would silently match the wrong item.
      let(:pattern) { 'a mnesia' }

      it { expect(filtered.keys).to eq(['t400']) }
    end
  end
end
