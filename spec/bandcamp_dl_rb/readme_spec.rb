# frozen_string_literal: true

require_relative '../spec_helper'
require 'open3'

# Checks the README claims that can be tested against the code.
RSpec.describe 'README.md' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:readme) { File.read(File.join(root, 'README.md')) }
  let(:gemspec) { Gem::Specification.load(File.join(root, 'bandcamp-dl-rb.gemspec')) }

  describe 'the options table' do
    let(:documented) { readme[/^### Options$(.*?)^### /m, 1].scan(/^\| `[^`]*?(--[a-z-]+)/).flatten }
    let(:defined_options) do
      BandcampDlRb::CLI.option_parser.top.list.grep(OptionParser::Switch).flat_map(&:long)
    end

    it 'lists exactly the options the CLI defines' do
      expect(documented).to match_array(defined_options)
    end
  end

  describe 'the project layout' do
    let(:layout) { readme[/^## Project layout\n+```\n(.*?)^```/m, 1] }
    let(:entries) { layout.lines.map { |line| line.split.first } }
    let(:directories) { entries.select { |entry| entry.end_with?('/') } }

    it 'covers every library and completion file' do
      missing = Dir.glob('{lib/**/*.rb,completions/*}', base: root).reject do |file|
        entries.include?(file) || directories.any? { |dir| file.start_with?(dir) }
      end
      expect(missing).to be_empty
    end

    it 'mentions the completions rake task' do
      expect(layout).to include('completions:generate')
    end
  end

  describe 'the shell completion instructions' do
    let(:snippets) { readme[/^## Shell completion$.*?^```bash\n(.*?)^```/m, 1] }

    it 'name the gem as the gemspec does' do
      expect(readme.scan(/gem contents ([\w-]+)/).flatten.uniq).to eq([gemspec.name])
    end

    # Runs a documented snippet in a clean shell. `gem` is replaced by a
    # function listing the files the built gem would contain.
    def run_snippet(shell, flags, snippet, check)
      Dir.mktmpdir do |home|
        list = File.join(home, 'gem-contents')
        File.write(list, gemspec.files.map { |file| "#{File.join(root, file)}\n" }.join)
        script = "gem() { cat '#{list}'; }\n#{snippet}\n#{check}"
        Open3.capture2e({ 'HOME' => home, 'ZDOTDIR' => home }, shell, *flags, '-c', script).first
      end
    end

    it 'register the completion in bash' do
      snippet = snippets[/^# bash\n(.*?)(?=^# |\z)/m, 1]
      output = run_snippet('bash', %w[--norc --noprofile], snippet, 'complete -p bandcamp_dl_rb')
      expect(output).to include('-F _bandcamp_dl_rb bandcamp_dl_rb')
    end

    it 'register the completion in zsh' do
      skip 'zsh is not installed' unless system('command -v zsh >/dev/null')

      # -u and -D stop compinit prompting about directory ownership or writing a dump.
      snippet = snippets[/^# zsh.*?\n(.*?)(?=^# |\z)/m, 1].sub(/&& compinit$/, '&& compinit -u -D')
      output = run_snippet('zsh', %w[-f], snippet, 'print -r -- "registered=${_comps[bandcamp_dl_rb]}"')
      expect(output).to eq("registered=_bandcamp_dl_rb\n")
    end
  end
end
