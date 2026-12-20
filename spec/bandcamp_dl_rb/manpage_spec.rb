# frozen_string_literal: true

require_relative '../spec_helper'

RSpec.describe 'man/bandcamp_dl_rb.1', :parity do
  subject(:manpage) { source.gsub('\\', '') }

  let(:source) { File.read(File.expand_path('../../man/bandcamp_dl_rb.1', __dir__)) }

  let(:cli_help) { BandcampDlRb::CLI.parse_args([])[:parser].to_s }

  let(:cli_long_options) do
    cli_help.scan(/^\s*(?:-[A-Za-z], )?--([a-z][a-z0-9-]*)/).flatten.uniq.map { |name| "--#{name}" }
  end

  let(:options_section) { manpage[/\.SH OPTIONS(.*?)\.SH FORMATS/m, 1] }

  let(:manpage_option_flags) do
    options_section.scan(/--([a-z][a-z0-9-]*)/).flatten.uniq.map { |name| "--#{name}" }
  end

  context 'with a header' do
    it 'names the manual page' do
      expect(manpage).to include('.TH BANDCAMP_DL_RB 1')
    end

    it 'carries the current version' do
      expect(manpage).to include(%("bandcamp-dl-rb #{BandcampDlRb::VERSION}"))
    end

    it 'has a NAME section' do
      expect(manpage).to include('.SH NAME')
    end
  end

  context 'with the section layout' do
    it 'carries every required section' do
      required = %w[NAME SYNOPSIS DESCRIPTION AUTHENTICATION OPTIONS
                    FORMATS EXAMPLES FILES] + ['EXIT STATUS']
      expect(required - manpage.scan(/^\.SH ([A-Z][A-Z ]*)/).flatten).to be_empty
    end
  end

  context 'with the option list' do
    it 'documents every CLI long option' do
      missing = cli_long_options.reject { |flag| manpage.include?(flag) }
      expect(missing).to be_empty, "manpage is missing #{missing.join(', ')}"
    end

    it 'documents no options the CLI lacks' do
      extras = manpage_option_flags - cli_long_options
      expect(extras).to be_empty, "manpage documents unknown options: #{extras.join(', ')}"
    end
  end

  context 'with the username wording' do
    # The page as a reader sees it: font macros and escapes removed, on one line.
    let(:prose) { source.gsub(/\\f[BIR]/, '').gsub(/^\.(?:BR|BI|IR|B|I) /, '').gsub('\\', '').gsub(/\s+/, ' ') }

    let(:examples) do
      section = source[/^\.SH EXAMPLES(.*?)^\.SH /m, 1]
      joined = section.gsub(/\\\\\n\s*/, '').gsub('\\', '')
      joined.lines(chomp: true).grep(/^bandcamp_dl_rb /)
    end

    it 'says in the description that a username is always required' do
      expect(prose).to include('Your Bandcamp username is always required')
    end

    it 'never calls the username optional' do
      expect(prose).not_to match(/required unless/i)
    end

    it 'passes -u in the --url synopsis' do
      expect(prose).to include('--url url ... -u bandcamp-username')
    end

    it 'passes the username with -u in every example', :aggregate_failures do
      expect(examples).not_to be_empty
      expect(examples).to all(match(/ -u yourname$/))
    end
  end

  context 'when the gem is built' do
    it 'ships in the built gem' do
      spec = Gem::Specification.load(File.expand_path('../../bandcamp-dl-rb.gemspec', __dir__))
      expect(spec.files).to include('man/bandcamp_dl_rb.1')
    end
  end
end
