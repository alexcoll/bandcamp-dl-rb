# frozen_string_literal: true

require_relative '../spec_helper'
require 'open3'

RSpec.describe BandcampDlRb::CompletionsGenerator do
  let(:generator) { described_class.new }
  let(:switches) { BandcampDlRb::CLI.option_parser.top.list.grep(OptionParser::Switch) }
  let(:long_options) { switches.flat_map(&:long) }
  let(:completions_dir) { File.expand_path('../../completions', __dir__) }
  let(:negated_flags) { %w[--no-unzip --no-state-file --no-progress] }

  describe 'committed completion files' do
    it 'match what the generator produces (run `rake completions:generate` to refresh)' do
      Dir.mktmpdir do |dir|
        described_class.generate(output_dir: dir)
        described_class::FILES.each_value do |name|
          expect(File.read(File.join(completions_dir, name))).to eq(File.read(File.join(dir, name))), "#{name} is stale"
        end
      end
    end
  end

  describe '.generate' do
    it 'creates the directory and writes one file per shell' do
      Dir.mktmpdir do |dir|
        target = File.join(dir, 'nested', 'out')
        described_class.generate(output_dir: target)
        expect(Dir.children(target)).to match_array(described_class::FILES.values)
      end
    end
  end

  describe '#bash' do
    let(:script) { generator.bash }

    it 'offers every CLI long option and nothing else' do
      offered = script[/local opts="(.*?)"/, 1].split
      expect(offered).to match_array(long_options)
    end

    it 'completes enumerated values for --format and --browser', :aggregate_failures do
      expect(script).to include('local format_values="flac ', 'local browser_values="firefox safari auto"')
      expect(script).to match(/--format\|-f\) COMPREPLY=.*\$format_values/)
    end

    it 'suppresses completion after options taking a free-form argument' do
      free_form = script[/^    (--library[^\n]*\)) return ;;$/, 1]
      expect(free_form).to include('--library|-l', '--cookie-file|-c', '--jobs|-j', '--filter')
    end

    def replies_after(flag)
      harness = <<~BASH
        #{script}
        COMP_WORDS=(bandcamp_dl_rb #{flag} '')
        COMP_CWORD=2
        _bandcamp_dl_rb
        echo "${COMPREPLY[*]}"
      BASH
      out, err, status = Open3.capture3('bash', stdin_data: harness)
      raise err unless status.success?

      out.split
    end

    it 'offers the next option, not boolean words, after a negated flag' do
      expect(negated_flags.map { |flag| replies_after(flag) }).to all(eq(long_options))
    end

    it 'is valid bash' do
      _out, err, status = Open3.capture3('bash', '-n', stdin_data: script)
      expect(status).to be_success, err
    end
  end

  describe '#zsh' do
    let(:script) { generator.zsh }
    let(:spec_lines) { script.lines.grep(/^    '/) }

    it 'says --url needs a username' do
      expect(script).to match(/'--url\[[^\]]*requires username\)\]/)
    end

    it 'offers every CLI long option' do
      long_options.each { |long| expect(script).to include(long) }
    end

    it 'continues every _arguments spec except the last with a backslash', :aggregate_failures do
      expect(spec_lines.size).to eq(switches.size)
      expect(spec_lines[0..-2]).to all(end_with(" \\\n"))
      expect(spec_lines.last).not_to end_with(" \\\n")
    end

    it 'puts short and long forms in a brace group' do
      expect(script).to include("'{-l,--library}[")
    end

    it 'leaves flags without an argument bare and completes paths and enums', :aggregate_failures do
      expect(script).to include("'--force[Re-download even if the album was downloaded before]' \\")
      expect(script).to include('{-l,--library}[Plex library root path (required)]:file:_files')
      expect(script).to include(':FORMAT:(${(j: :)format_values})')
    end

    it 'defines no value list for negated flags' do
      expect(script).not_to match(/no_\w+_values/)
    end

    context 'with brackets and quotes in a description' do
      let(:parser) { OptionParser.new { |opts| opts.on('--odd [X]', "it's [odd]") } }
      let(:script) { described_class.new(parser).zsh }

      it 'escapes them' do
        expect(script).to include("--odd[it'\\''s \\[odd\\]]")
      end
    end
  end

  describe '#fish' do
    let(:script) { generator.fish }

    it 'says --url needs a username' do
      expect(script).to match(/-l url -d '[^']*requires username/)
    end

    it 'emits one complete line per option, using short flags where defined', :aggregate_failures do
      expect(script.lines.size).to eq(switches.size)
      expect(script).to include("-s l -l library -d 'Plex library root path (required)' -r -F")
      expect(script).to include('-l force -d')
    end

    it 'restricts enumerated options to their values' do
      expect(script).to match(/-l browser .* -x -a 'firefox safari auto'/)
    end

    it 'takes no argument after a negated flag' do
      lines = negated_flags.map { |flag| script[/^.* -l #{flag.delete_prefix('--')} .*$/] }

      expect(lines).to all(match(/ -d '[^']*'\z/))
    end

    context 'with an enumerated option whose argument is optional' do
      let(:parser) { OptionParser.new { |opts| opts.on('--mode [MODE]', %w[fast slow], 'Mode') } }
      let(:script) { described_class.new(parser).fish }

      it 'still restricts it to its values' do
        expect(script).to include("-x -a 'fast slow'")
      end
    end

    context 'with a single quote in a description' do
      let(:parser) { OptionParser.new { |opts| opts.on('--odd', "it's odd") } }
      let(:script) { described_class.new(parser).fish }

      it 'escapes it' do
        expect(script).to include("-d 'it\\'s odd'")
      end
    end
  end
end
