module RubyPrune
  class Projects
    SKIP = %w[.git node_modules vendor tmp coverage .bundle].freeze
    FILES = %w[.ruby-version .tool-versions mise.toml .mise.toml mise.local.toml .mise.local.toml
               Gemfile Gemfile.lock .rvmrc].freeze

    def initialize(rows)
      @rows = rows
    end

    def scan(roots)
      FILES.each do |name|
        path = File.join(Dir.home, name)
        read(path) if File.file?(path)
      end
      directories = {}
      roots.each do |root|
        raise "Missing project directory: #{root}" unless File.directory?(root)
        Find.find(File.realpath(root), ignore_error: false) do |path|
          name = File.basename(path)
          Find.prune if SKIP.include?(name)
          next unless FILES.include?(name) && File.file?(path)

          read(path)
          dir = File.dirname(path)
          next if directories.key?(dir)

          directories[dir] = true
          yield directories.size if block_given?
        end
      end
    end

    def read(path)
      text = File.read(path, encoding: "UTF-8")
      case File.basename(path)
      when ".ruby-version", ".rvmrc"
        match(text, path)
      when "Gemfile.lock"
        match($1, path) if text =~ /^RUBY VERSION\s*\n\s*ruby (.+)$/
      when "Gemfile"
        text.each_line { |line| match(line, path) if line.match?(/^\s*ruby\b/) && !line.include?(".ruby-version") }
      when ".tool-versions"
        text.each_line { |line| match(line, path) if line.match?(/^\s*ruby\s/) }
      else
        text.each_line { |line| match(line, path) if line.match?(/\bruby\b/) && !line.lstrip.start_with?("#") }
      end
    end

    def match(line, path)
      line = line.sub(/#.*/, "")
      versions = line.scan(/\d+(?:\.\d+){0,2}/)
      broad = versions.empty? || line.match?(/[<>~]|latest|system|\bref:/)
      @rows.each do |row|
        if broad || versions.any? { |v| row[:version] == v || row[:version].start_with?(v + ".") }
          row[:reasons] << path
        end
      end
    end
  end
end
