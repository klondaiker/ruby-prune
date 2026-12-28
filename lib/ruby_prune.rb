require "time"
require "json"
require "open3"
require "optparse"
require "find"
require "shellwords"
require_relative "ruby_prune/version"
require_relative "ruby_prune/managers"
require_relative "ruby_prune/projects"
require_relative "ruby_prune/progress"

module RubyPrune
  extend self

  def scan(roots, managers = Managers.new, progress: nil)
    rows, errors = managers.entries
    progress&.projects = 0
    Projects.new(rows).scan(roots) { |count| progress&.projects = count }
    unless rows.empty?
      progress&.message = "Checking running processes..."
      begin
        files = managers.capture("lsof", "-nP", "-a", "-u", Process.uid.to_s, "-d", "txt", "-Fn")
        raise "No process information" unless files.match?(/^n\//)
      rescue StandardError => e
        errors << "Process check: #{e.message}"
        files = ""
      end
      rows.each_with_index do |row, index|
        progress&.message = "Calculating disk usage... #{index + 1}/#{rows.size}"
        path = row[:path]
        row[:reasons] << "running process" if files.include?("n#{path}/")
        row[:reasons] << "incomplete scan" unless errors.empty?
        row[:reasons].uniq!
        row.delete(:command) unless row[:reasons].empty?
        row[:last_gem] = last_gem(row)
        row[:kib] = Integer(managers.capture("du", "-sk", path).split.first)
      end
    end
    [rows, errors]
  end

  def last_gem(row)
    dirs = Dir.glob("lib/ruby/gems/*", base: row[:path]).map { |dir| File.join(row[:path], dir) }
    if row[:id].start_with?("rvm:")
      base = File.join(File.expand_path(ENV.fetch("rvm_path", "~/.rvm")), "gems")
      ruby = row[:id].delete_prefix("rvm:")
      Dir.glob("*", base: base).each do |dir|
        dirs << File.join(base, dir) if dir == ruby || dir.start_with?("#{ruby}@")
      end
    end

    latest = nil
    dirs.each do |dir|
      Dir.glob("specifications/*.gemspec", base: dir) do |file|
        stat = File.stat(File.join(dir, file))
        next unless stat.file? && (!latest || stat.mtime > latest[:mtime])

        latest = { name: File.basename(file, ".gemspec"), mtime: stat.mtime }
      rescue SystemCallError
        next # A gem may have been removed during the scan.
      end
    end
    latest && { name: latest[:name], modified_at: latest[:mtime].iso8601 }
  end

  def used_by(reasons)
    files, flags = reasons.partition { |reason| reason.start_with?("/") }
    dirs = files.map { |file| File.dirname(file) }.uniq
    labels = []
    current = flags.include?("running ruby-prune")
    labels << "current" if current
    labels << "global" if dirs.delete(Dir.home)
    labels << "running" if !current && flags.include?("running process")
    names = dirs.map { |dir| File.basename(dir) }.tally
    dirs.each do |dir|
      name = File.basename(dir)
      labels << (names[name] == 1 ? name : dir.delete_prefix(Dir.home + "/"))
    end
    flags.each do |flag|
      next if ["running ruby-prune", "running process"].include?(flag)
      next if flag == "active or configured" && !labels.empty?
      labels << flag
    end
    labels.empty? ? "—" : labels.join(", ")
  end

  def report(rows, verbose: false)
    width = [12, *rows.map { |row| row[:id].size }].max
    layout = "%-#{width}s  %9s  %-11s  %s"
    puts layout % ["Installation", "Size", "Gem updated", "Used by"]
    rows.each do |row|
      gem = row[:last_gem]
      date = gem ? Time.iso8601(gem[:modified_at]).strftime("%Y-%m-%d") : "—"
      puts layout % [row[:id], "#{row[:kib] / 1024} MiB", date, used_by(row[:reasons])]
      next unless verbose

      puts "  #{row[:path]}"
      puts "  Gem: #{gem[:name]}" if gem
      row[:reasons].each { |reason| puts "  - #{reason}" }
    end

    candidates = rows.select { |row| row[:command] && row[:reasons].empty? }
    return puts("No removal suggestions.") if candidates.empty?

    kib = candidates.sum { |row| row[:kib] }
    size = kib >= 1024**2 ? format("%.2f GiB", kib.fdiv(1024**2)) : format("%.1f MiB", kib.fdiv(1024))
    noun = candidates.one? ? "installation" : "installations"
    puts
    puts "#{candidates.size} unreferenced #{noun} (#{size})"
    puts
    puts "To remove:"
    candidates.each { |row| puts "  #{row[:command].shelljoin}" }
  end

  def run(args)
    verbose = json = false
    parser = OptionParser.new do |o|
      o.banner = "Usage: ruby-prune [DIR ...] [--json | --verbose]"
      o.on("--verbose", "Show full paths and protection reasons") { verbose = true }
      o.on("--json", "Print the report as JSON") { json = true }
      o.on("-v", "--version") { puts VERSION; return 0 }
      o.on("-h", "--help") { puts o; return 0 }
    end
    parser.parse!(args)
    raise parser.to_s if verbose && json

    roots = (args.empty? ? [Dir.pwd] : args).map { |p| File.expand_path(p) }
    puts "Scanning #{roots.join(', ')}" unless json
    if !json && $stdout.tty? && $stderr.tty? && ENV["TERM"] != "dumb"
      progress = Progress.new
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      rows, errors = progress.run { scan(roots, progress: progress) }
      seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      noun = progress.projects == 1 ? "project" : "projects"
      puts format("Scanned %d %s in %.1fs", progress.projects, noun, seconds)
    else
      rows, errors = scan(roots)
    end
    errors.each { |msg| warn msg }
    raise "Incomplete inventory" if rows.empty? && errors.any?
    json ? puts(JSON.pretty_generate(rows)) : report(rows, verbose: verbose)
    0
  rescue Interrupt
    warn "Scan cancelled."
    130
  rescue StandardError => e
    warn e.message
    1
  end
end
