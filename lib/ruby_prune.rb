require "json"
require "open3"
require "optparse"
require "find"
require "fileutils"
require "shellwords"
require "time"
require_relative "ruby_prune/version"
require_relative "ruby_prune/managers"
require_relative "ruby_prune/projects"

module RubyPrune
  extend self

  def state
    File.expand_path("ruby-prune", ENV.fetch("XDG_STATE_HOME", File.expand_path("~/.local/state")))
  end

  def tracking
    FileUtils.mkdir_p(state, mode: 0700)
    hook = File.join(state, "tracker.rb")
    raise "RUBYOPT needs a path without whitespace" if hook.match?(/\s/)
    FileUtils.cp(File.join(__dir__, "ruby_prune/tracker.rb"), hook)
    puts 'export RUBYOPT="-r' + hook.gsub(/["`$\\]/) { |c| "\\" + c } + '${RUBYOPT:+ $RUBYOPT}"'
  end

  def scan(roots, managers = Managers.new)
    rows, errors = managers.entries
    Projects.new(rows).scan(roots)
    unless rows.empty?
      begin
        files = managers.capture("lsof", "-nP", "-a", "-u", Process.uid.to_s, "-d", "txt", "-Fn")
        raise "No process information" unless files.match?(/^n\//)
      rescue StandardError => e
        errors << "Process check: #{e.message}"
        files = ""
      end
      rows.each do |row|
        path = row[:path]
        row[:reasons] << "running process" if files.include?("n#{path}/")
        row[:reasons] << "incomplete scan" unless errors.empty?
        row[:reasons].uniq!
        marker = File.join(state, "#{row[:key]}.seen")
        row[:last_seen] = Time.at(Integer(File.read(marker))).utc.iso8601 if File.file?(marker)
        row[:kib] = Integer(managers.capture("du", "-sk", path).split.first)
      end
    end
    errors.each { |msg| warn msg }
    raise "Incomplete inventory" if rows.empty? && errors.any?
    rows
  end

  def recent?(row, days)
    Time.iso8601(row[:last_seen]) > Time.now - days * 86_400
  end

  def check(row, days, unknown)
    raise "Protected: #{row[:reasons].join(', ')}" unless row[:reasons].empty?
    if row[:last_seen]
      raise "Recently seen" if recent?(row, days)
    elsif !unknown
      raise "Unknown history. Review manually before using --include-unknown"
    end
  end

  def select_row(rows, id)
    matches = rows.select { |r| r[:id] == id }
    raise "Expected exactly one installation for #{id.inspect}" unless matches.one?
    matches.first
  end

  def clean(row, roots, options)
    check(row, options[:days], options[:unknown])
    puts "#{row[:path]} (#{row[:kib] / 1024} MiB), last seen: #{row[:last_seen] || 'unknown'}"
    puts "Command: #{row[:command].shelljoin}"
    return if options[:dry]
    print "Type #{row[:id]} to remove this installation and its local data: "
    raise "Cancelled" unless $stdin.gets&.chomp == row[:id]
    fresh = select_row(scan(roots), row[:id])
    raise "Installation changed" unless fresh.values_at(:path, :key, :command) == row.values_at(:path, :key, :command)
    check(fresh, options[:days], options[:unknown])
    raise "Uninstall failed" unless system(*fresh[:command])
    raise "Installation still exists" if File.exist?(row[:path])
    puts "Removed #{row[:id]}"
  end

  def report(rows, days:, verbose: false)
    width = [12, *rows.map { |row| row[:id].size }].max
    format = "%-#{width}s  %9s  %s"
    puts format % ["Installation", "Size", "Status"]
    rows.each do |row|
      status = if row[:reasons].any?
                 "Protected"
               elsif !row[:last_seen]
                 "No usage history"
               elsif recent?(row, days)
                 "Recently used"
               else
                 "Eligible for removal"
               end
      puts format % [row[:id], "#{row[:kib] / 1024} MiB", status]
      next unless verbose

      puts "  Last seen: #{row[:last_seen] || 'unknown'}"
      row[:reasons].each { |reason| puts "  - #{reason}" }
    end
    puts "#{rows.size} installations"
    puts "Use --verbose for protection reasons and last seen dates." unless verbose || rows.empty?
  end

  def run(args)
    opts = { days: 90 }
    parser = OptionParser.new do |o|
      o.banner = "Usage: ruby-prune scan [DIR ...] [--json | --verbose]\n       ruby-prune clean MANAGER:VERSION DIR ... [options]\n       ruby-prune tracking"
      o.on("--verbose", "Show protection reasons and last seen dates") { opts[:verbose] = true }
      o.on("--json", "Scan as JSON") { opts[:json] = true }
      o.on("--dry-run", "Preview removal") { opts[:dry] = true }
      o.on("--older-than DAYS", /\A[1-9]\d*d?\z/, "Minimum days since last observation (default 90)") { |n| opts[:days] = n.to_i }
      o.on("--include-unknown", "Allow manual removal without recorded history") { opts[:unknown] = true }
      o.on("-v", "--version") { puts VERSION; return 0 }
      o.on("-h", "--help") { puts o; return 0 }
    end
    parser.parse!(args)
    command = args.shift || "scan"
    if command == "tracking"
      tracking
      return 0
    end
    raise parser.to_s unless %w[scan clean].include?(command)
    id = args.shift if command == "clean"
    raise parser.to_s if command == "clean" && (!id || args.empty? || opts[:json])
    roots = (args.empty? ? [Dir.pwd] : args).map { |p| File.expand_path(p) }
    puts "Scanning #{roots.join(', ')}" if id
    rows = scan(roots)
    if id
      clean(select_row(rows, id), roots, opts)
    elsif opts[:json]
      puts JSON.pretty_generate(rows)
    else
      puts "Scanning #{roots.join(', ')}"
      report(rows, days: opts[:days], verbose: opts[:verbose])
    end
    0
  rescue StandardError => e
    warn e.message
    1
  end
end
