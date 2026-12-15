# frozen_string_literal: true

require_relative '../spec_helper'
require 'timeout'

# Artist/Title does not identify a release: a title track and its album, two
# artists whose names sanitize alike, or a remaster all land on the same path.
RSpec.describe BandcampDlRb::Downloader do
  describe '.download_album with a shared Artist/Title' do
    include BandcampFixtures

    include_context 'with a temporary directory'

    let(:client) { BandcampDlRb::Client.new('ident') }
    let(:album) { release(1) }
    let(:track) { release(2, type: 't') }
    let(:album_dir) { File.join(dest, 'Radiohead', 'Kid A') }
    let(:marker) { File.join(album_dir, '.bandcamp-item.json') }

    before do
      serve(album)
      serve(track)
    end

    def release(id, type: 'a', artist: 'Radiohead', title: 'Kid A', tralbum_id: id * 10)
      sale_item(id: id, type: type, artist: artist, title: title,
                'tralbum_id' => tralbum_id, 'redownload_url' => redownload_url("#{type}#{id}"))
    end

    # The album in +album+, bought a second time under another sale item.
    def second_purchase
      release(5, type: 'p', tralbum_id: 10).merge('tralbum_type' => 'a')
    end

    # Serves the item's download page and a one-track archive named after its
    # sale key, so the library listing shows which release landed where. The
    # optional block runs while the download page is being requested.
    def serve(item, &on_request)
      key = item_key(item)
      file_url = "https://bcbits.com/#{key}.zip"
      page = pagedata_page('download_items' => [{ 'downloads' => { 'flac' => { 'url' => file_url } } }])
      stub_request(:get, item['redownload_url']).to_return do
        on_request&.call
        { body: page }
      end
      stub_request(:get, file_url).to_return(body: archive("#{key}.flac"))
    end

    def archive(name)
      Zip::OutputStream.write_buffer do |zip|
        zip.put_next_entry(name)
        zip.write('audio')
      end.string
    end

    # Bounded, so a claim that is never released fails instead of hanging.
    def download(item, **)
      Timeout.timeout(10) { described_class.download_album(client, item, dest, 'flac', **) }
    end

    def library
      Dir.glob('*/*/*.{flac,zip}', base: dest).sort
    end

    def existing_file(*path, content: 'old')
      full = File.join(dest, *path)
      FileUtils.mkdir_p(File.dirname(full))
      File.write(full, content)
      full
    end

    def marker_in(folder)
      JSON.parse(File.read(File.join(dest, 'Radiohead', folder, '.bandcamp-item.json')))
    end

    def downloads_of(item)
      a_request(:get, "https://bcbits.com/#{item_key(item)}.zip")
    end

    context 'with a track and an album of the same title' do
      before { download(album) }

      it 'downloads the second one too' do
        expect(download(track)).to eq(:downloaded)
      end

      it 'gives the second one its own folder, named after its release id' do
        download(track)
        expect(library).to eq(['Radiohead/Kid A [t20]/t2.flac', 'Radiohead/Kid A/a1.flac'])
      end

      it 'skips both on the next run' do
        download(track)
        expect([download(album), download(track)]).to eq(%i[skipped skipped])
      end

      it 'does not fetch either archive again' do
        [track, album, track].each { |item| download(item) }
        expect([downloads_of(album), downloads_of(track)]).to all(have_been_made.once)
      end
    end

    context 'with artist names that sanitize to the same folder' do
      let(:album) { release(1, artist: 'AC/DC') }
      let(:track) { release(2, artist: 'AC-DC') }

      it 'keeps both releases' do
        [album, track].each { |item| download(item) }
        expect(library).to eq(['AC-DC/Kid A [a20]/a2.flac', 'AC-DC/Kid A/a1.flac'])
      end
    end

    context 'with three releases of one title' do
      let(:remaster) { release(3) }

      before { serve(remaster) }

      it 'gives each its own folder' do
        [album, track, remaster].each { |item| download(item) }
        expect(library.map { |path| File.dirname(path) })
          .to contain_exactly('Radiohead/Kid A', 'Radiohead/Kid A [t20]', 'Radiohead/Kid A [a30]')
      end
    end

    context 'with a release id containing path separators' do
      let(:track) { release(2, tralbum_id: '/../../escaped') }

      it 'keeps the suffix inside the artist folder' do
        [album, track].each { |item| download(item) }
        expect(Dir.children(File.join(dest, 'Radiohead'))).to contain_exactly('Kid A', 'Kid A [a-..-..-escaped]')
      end
    end

    describe 'the item marker' do
      it 'records the sale item and the release' do
        download(album)
        expect(marker_in('Kid A')).to eq('sale_item_type' => 'a', 'sale_item_id' => 1,
                                         'tralbum_type' => 'a', 'tralbum_id' => 10)
      end

      it 'is written in a disambiguated folder too' do
        [album, track].each { |item| download(item) }
        expect(marker_in('Kid A [t20]')).to include('sale_item_id' => 2)
      end

      # The same album bought twice, say digitally and then on vinyl, is one
      # release and must not be stored twice.
      context 'when the same release was bought twice' do
        let(:vinyl) { second_purchase }

        before do
          serve(vinyl)
          download(album)
        end

        it 'skips the second purchase' do
          expect(download(vinyl)).to eq(:skipped)
        end
      end

      context 'when items carry no tralbum id' do
        let(:album) { release(1, tralbum_id: nil) }
        let(:track) { release(2, type: 't', tralbum_id: nil) }

        it 'disambiguates by the sale item' do
          [album, track].each { |item| download(item) }
          expect(library).to eq(['Radiohead/Kid A [t2]/t2.flac', 'Radiohead/Kid A/a1.flac'])
        end
      end

      context 'when the item has no ids at all' do
        let(:album) { super().slice('band_name', 'item_title', 'redownload_url') }

        before { serve(release(1)) }

        it 'downloads without writing one' do
          download(album)
          expect(Dir.children(album_dir)).to eq(['a1.flac'])
        end
      end

      context 'when it cannot be written' do
        before { FileUtils.mkdir_p(marker) }

        it 'still downloads the release' do
          expect(download(album)).to eq(:downloaded)
        end
      end

      ['not json', '[1, 2]', '{}'].each do |content|
        context "when it reads #{content}" do
          before { existing_file('Radiohead', 'Kid A', '.bandcamp-item.json', content: content) }

          it 'counts the folder as unclaimed' do
            download(album)
            expect(library).to eq(['Radiohead/Kid A/a1.flac'])
          end
        end
      end

      context 'when the item offers no download' do
        before do
          stub_request(:get, album['redownload_url']).to_return(body: pagedata_page('download_items' => []))
          download(album)
        end

        it 'leaves the folder for another release' do
          download(track)
          expect(library).to eq(['Radiohead/Kid A/t2.flac'])
        end
      end

      context 'when the download fails' do
        before do
          stub_request(:get, 'https://bcbits.com/a1.zip').to_return(status: 500).times(3).then
                                                         .to_return(body: archive('a1.flac'))
          allow(described_class).to receive(:sleep)
          download(album)
        end

        it 'retries into the same folder' do
          [track, album].each { |item| download(item) }
          expect(library).to eq(['Radiohead/Kid A [t20]/t2.flac', 'Radiohead/Kid A/a1.flac'])
        end
      end

      context 'when the other release has no audio left' do
        before do
          download(album)
          File.delete(File.join(album_dir, 'a1.flac'))
        end

        it 'does not take over its folder' do
          download(track)
          expect(library).to eq(['Radiohead/Kid A [t20]/t2.flac'])
        end

        it 're-downloads the owner into it' do
          download(album)
          expect(library).to eq(['Radiohead/Kid A/a1.flac'])
        end
      end

      context 'when the plain folder is freed up after a release was disambiguated' do
        before do
          [album, track].each { |item| download(item) }
          FileUtils.rm_rf(album_dir)
        end

        it 'leaves the disambiguated release where it is' do
          expect(download(track)).to eq(:skipped)
        end
      end
    end

    # "[t20]" is a character class to Dir.glob, so the skip check has to treat the
    # folder name literally.
    context 'with glob metacharacters in the title' do
      let(:album) { release(1, title: 'Kid A [Remaster] {2}') }

      it 'skips the release on the next run' do
        download(album)
        expect(download(album)).to eq(:skipped)
      end
    end

    # Folders downloaded before markers existed carry nothing to say which release
    # they hold. Guessing would risk downloading a duplicate, so they keep the old
    # rule: audio present means done.
    describe 'a folder from a library without markers' do
      context 'with tracks' do
        before { existing_file('Radiohead', 'Kid A', '01.flac') }

        it 'is skipped for every release that maps to it' do
          expect([download(album), download(track)]).to eq(%i[skipped skipped])
        end

        it 'is neither duplicated nor re-downloaded' do
          [album, track].each { |item| download(item) }
          expect(library).to eq(['Radiohead/Kid A/01.flac'])
        end

        it 'is not attributed to whichever release came first' do
          download(album)
          expect(File).not_to exist(marker)
        end

        it 'does not request anything' do
          download(album)
          expect(a_request(:any, //)).not_to have_been_made
        end
      end

      context 'with only a kept zip' do
        before { existing_file('Radiohead', 'Kid A', 'Kid A.zip') }

        it 'is skipped' do
          expect(download(album)).to eq(:skipped)
        end
      end

      context 'with only a cover and album info' do
        before do
          existing_file('Radiohead', 'Kid A', 'cover.jpg')
          existing_file('Radiohead', 'Kid A', 'album.json')
        end

        it 'is downloaded into' do
          download(album)
          expect(library).to eq(['Radiohead/Kid A/a1.flac'])
        end
      end

      context 'with a marker the owner wrote by hand' do
        before do
          existing_file('Radiohead', 'Kid A', '01.flac')
          existing_file('Radiohead', 'Kid A', '.bandcamp-item.json',
                        content: '{"sale_item_type":"a","sale_item_id":1}')
        end

        it 'lets the other release download beside it' do
          [album, track].each { |item| download(item) }
          expect(library).to eq(['Radiohead/Kid A [t20]/t2.flac', 'Radiohead/Kid A/01.flac'])
        end
      end
    end

    describe 'with force' do
      context 'with both releases already downloaded' do
        before { [album, track].each { |item| download(item) } }

        it 're-downloads each into its own folder' do
          [track, album].each { |item| download(item, force: true) }
          expect(library.grep(/flac\z/)).to eq(['Radiohead/Kid A [t20]/t2.flac', 'Radiohead/Kid A/a1.flac'])
        end
      end

      context 'with a folder from a library without markers' do
        before { existing_file('Radiohead', 'Kid A', '01.flac') }

        it 'attributes the folder to the first release and separates the second' do
          [album, track].each { |item| download(item, force: true) }
          expect(library).to eq(['Radiohead/Kid A [t20]/t2.flac', 'Radiohead/Kid A/01.flac',
                                 'Radiohead/Kid A/a1.flac'])
        end
      end
    end

    describe 'parallel workers' do
      let(:arrived) { Queue.new }
      let(:gate) { Queue.new }

      def hold(*items)
        items.each do |item|
          serve(item) do
            arrived << true
            gate.pop
          end
        end
      end

      def worker(item, **)
        Thread.new { download(item, **) }
      end

      # Bounded, so a worker left waiting fails the example instead of hanging.
      def results(workers)
        workers.map { |thread| thread.join(5)&.value }
      end

      # Runs both downloads so that each has picked its folder before either one
      # has written a byte to it.
      def race(**)
        hold(album, track)
        workers = [album, track].map { |item| worker(item, **) }
        workers.map { arrived.pop(timeout: 5) }.each { gate << true }
        results(workers)
      end

      def folders
        library.map { |path| File.dirname(path) }
      end

      it 'never shares a folder between releases' do
        race
        expect(folders).to contain_exactly('Radiohead/Kid A', a_string_starting_with('Radiohead/Kid A ['))
      end

      it 'never shares a folder when forced over one without a marker' do
        existing_file('Radiohead', 'Kid A', '01.flac')
        race(force: true)
        expect(folders.uniq.size).to eq(2)
      end

      context 'with folder names differing only in case' do
        let(:album) { release(1, title: 'KID A') }

        it 'keeps the releases apart on any filesystem' do
          race
          expect(folders.uniq.size).to eq(2)
        end
      end

      context 'with the same release bought twice' do
        let(:track) { second_purchase }

        # Starts the second purchase while the first is mid-download. Not a let:
        # RSpec holds a lock while evaluating one, which the workers need too.
        def start_both
          hold(album, track)
          first = worker(album)
          arrived.pop(timeout: 5)
          [first, worker(track)]
        end

        def finish(workers)
          2.times { gate << true }
          results(workers)
        end

        it 'makes the second wait for the first' do
          workers = start_both
          expect(workers.last.join(0.2)).to be_nil
          finish(workers)
        end

        it 'downloads it once' do
          workers = start_both
          workers.last.join(0.2)
          expect(finish(workers)).to eq(%i[downloaded skipped])
        end
      end

      context 'when the first of the same release raises' do
        let(:vinyl) { second_purchase }

        before do
          serve(vinyl)
          allow(client).to receive(:get_pagedata).and_raise('boom')
          abort_download(album)
          allow(client).to receive(:get_pagedata).and_call_original
        end

        def abort_download(item)
          download(item)
        rescue RuntimeError => e
          e.message
        end

        it 'does not leave the second one waiting' do
          expect(worker(vinyl).join(5)&.value).to eq(:downloaded)
        end
      end
    end
  end
end
