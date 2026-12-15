# frozen_string_literal: true

require 'fileutils'

module BandcampDlRb
  # Generates shell completion scripts from the CLI's OptionParser so they can
  # never drift from the options the program actually defines.
  class CompletionsGenerator
    FILES = {
      bash: 'bandcamp_dl_rb.bash',
      zsh: '_bandcamp_dl_rb',
      fish: 'bandcamp_dl_rb.fish'
    }.freeze

    def self.generate(output_dir:)
      new.write(output_dir)
    end

    def initialize(parser = CLI.option_parser)
      @switches = parser.top.list.grep(OptionParser::Switch)
    end

    def write(output_dir)
      FileUtils.mkdir_p(output_dir)
      FILES.each { |shell, name| File.write(File.join(output_dir, name), public_send(shell)) }
      output_dir
    end

    def bash
      lines = ['_bandcamp_dl_rb() {', '  local cur prev', '  cur="${COMP_WORDS[COMP_CWORD]}"',
               '  prev="${COMP_WORDS[COMP_CWORD-1]}"', '', "  local opts=\"#{@switches.flat_map(&:long).join(' ')}\""]
      enumerated_switches.each { |switch, values| lines << "  local #{variable_name(switch)}=\"#{values.join(' ')}\"" }
      lines.push('', '  case "$prev" in', *bash_cases, '  esac', '', '  COMPREPLY=( $(compgen -W "$opts" -- "$cur") )',
                 '}', '', 'complete -o default -F _bandcamp_dl_rb bandcamp_dl_rb')
      "#{lines.join("\n")}\n"
    end

    def zsh
      lines = ['#compdef bandcamp_dl_rb', '', '_bandcamp_dl_rb() {']
      enumerated_switches.each do |switch, values|
        lines.push("  local -a #{variable_name(switch)}", "  #{variable_name(switch)}=(#{values.join(' ')})")
      end
      lines << '' unless enumerated_switches.empty?

      # The username positional goes last; every spec before it ends in a
      # line continuation.
      specs = @switches.map { |switch| zsh_spec(switch) } << "'*:bandcamp username:_users'"
      lines.push('  _arguments \\', specs.map { |spec| "    #{spec}" }.join(" \\\n"), '}', '', '_bandcamp_dl_rb "$@"')
      "#{lines.join("\n")}\n"
    end

    def fish
      "#{@switches.map { |switch| fish_line(switch) }.join("\n")}\n"
    end

    private

    def bash_cases
      enum = enumerated_switches.keys.map do |switch|
        words = "$#{variable_name(switch)}"
        "    #{tokens(switch).join('|')}) COMPREPLY=( $(compgen -W \"#{words}\" -- \"$cur\") ); return ;;"
      end
      # Any other option that takes a free-form argument: offer nothing.
      free_form = (@switches.select(&:arg) - enumerated_switches.keys).flat_map { |switch| tokens(switch) }
      free_form.empty? ? enum : enum << "    #{free_form.join('|')}) return ;;"
    end

    # { switch => [values] } for options restricted to a fixed set of values.
    # OptionParser gives bare --no-* flags a boolean pattern too, so only
    # switches that take an argument count.
    def enumerated_switches
      @enumerated_switches ||= @switches.select { |switch| switch.arg && switch.pattern.is_a?(Hash) }
                                        .to_h { |switch| [switch, switch.pattern.keys.map(&:to_s)] }
                                        .reject { |_, values| values.empty? }
    end

    def tokens(switch)
      switch.long + switch.short
    end

    def variable_name(switch)
      "#{switch.long.first.delete_prefix('--').tr('-', '_')}_values"
    end

    def path_switch?(switch)
      switch.arg.to_s.match?(/PATH|DIR|FILE/i)
    end

    def zsh_spec(switch)
      names = tokens(switch).sort_by { |token| token.start_with?('--') ? 1 : 0 }
      names = names.one? ? names.first : "{#{names.join(',')}}"
      description = switch.desc.join(' ').gsub('[', '\\[').gsub(']', '\\]').gsub("'") { "'\\''" }
      "'#{names}[#{description}]#{zsh_argument(switch)}'"
    end

    def zsh_argument(switch)
      return '' unless switch.arg

      label = switch.arg.strip
      if enumerated_switches.key?(switch)
        ":#{label}:(${(j: :)#{variable_name(switch)}})"
      elsif path_switch?(switch)
        ':file:_files'
      else
        ":#{label}"
      end
    end

    def fish_line(switch)
      parts = %w[complete -c bandcamp_dl_rb]
      parts.push('-s', switch.short.first.delete_prefix('-')) if switch.short.any?
      parts.push('-l', switch.long.first.delete_prefix('--'))
      parts << "-d '#{switch.desc.join(' ').gsub("'") { "\\'" }}'"
      (parts + fish_argument(switch)).join(' ')
    end

    def fish_argument(switch)
      if enumerated_switches.key?(switch)
        ['-x', "-a '#{enumerated_switches[switch].join(' ')}'"]
      elsif path_switch?(switch)
        %w[-r -F]
      else
        switch.arg ? ['-r'] : []
      end
    end
  end
end
