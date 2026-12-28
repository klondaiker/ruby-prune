require "stringio"
require "fileutils"
require "minitest/autorun"
require "tmpdir"
require_relative "../lib/ruby_prune"

class PruneTest < Minitest::Test
  def setup
    @saved = ENV.to_h
    @home = File.realpath(Dir.mktmpdir)
    ENV["HOME"] = @home
    ENV.delete("ASDF_DATA_DIR")
    ENV.delete("rvm_path")
    @projects = File.join(@home, "projects")
    Dir.mkdir(@projects)
    @row = {version: "3.2.1", reasons: []}
  end

  def teardown
    ENV.replace(@saved)
    FileUtils.remove_entry(@home)
  end

  def test_compact_and_verbose_reports
    row = @row.merge(id: "mise:3.2.1", kib: 1024**2, command: %w[mise uninstall ruby@3.2.1])
    rows = [row.merge(reasons: ["/project/.ruby-version"]), row, row]
    compact, = capture_io { RubyPrune.report(rows) }
    assert_equal ["project", "—", "—"],
                 compact.lines.grep(/^mise/).map { |line| line.split.last }
    refute_includes compact, "/project/"
    assert_includes compact, "2 unreferenced installations (2.00 GiB)"
    assert_equal 2, compact.scan("mise uninstall").size
    verbose, = capture_io { RubyPrune.report(rows.take(1), verbose: true) }
    assert_includes verbose, "/project/.ruby-version"
    refute_includes verbose, "uninstall"
  end

  def test_last_gem
    row = @row.merge(id: "rvm:ruby-3.2.1", path: @projects, kib: 1024)
    assert_nil RubyPrune.last_gem(row)
    time = Time.local(2025, 6, 12, 14, 30)
    { "lib/ruby/gems/3.2.0/specifications/old-1.gemspec" => -60,
      "lib/ruby/gems/3.2.0/specifications/default/default-1.gemspec" => 60,
      "gems/ruby-3.2.1/specifications/base-1.gemspec" => -30,
      "gems/ruby-3.2.1@api/specifications/api-2.gemspec" => 0,
      "gems/ruby-3.2.10/specifications/other-3.gemspec" => 60 }.each do |name, offset|
      path = File.join(@projects, name)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "raise 'never evaluate gemspecs'")
      File.utime(time, time + offset, path)
    end
    ENV["rvm_path"] = @projects
    assert_equal "old-1", RubyPrune.last_gem(row.merge(id: "mise:3.2.1"))[:name]
    row[:last_gem] = RubyPrune.last_gem(row)
    assert_equal({ name: "api-2", modified_at: time.iso8601 }, row[:last_gem])
    out, = capture_io { RubyPrune.report([row], verbose: true) }
    assert_includes out, "Gem updated"
    assert_includes out, "2025-06-12"
    refute_includes out, "14:30"
    assert_includes out, "Gem: api-2"
  end

  def test_progress_clears_on_interrupt
    io = StringIO.new
    progress = RubyPrune::Progress.new(io)
    assert_raises(Interrupt) { progress.run { raise Interrupt } }
    assert_includes io.string, "Detecting Ruby installations"
    assert io.string.end_with?(RubyPrune::Progress::CLEAR)
  end

  def test_project_progress_counts_distinct_directories
    File.write("#{@projects}/.ruby-version", "3.2.1")
    File.write("#{@projects}/Gemfile", "")
    nested = File.join(@projects, "app")
    Dir.mkdir(nested)
    File.write("#{nested}/Gemfile", "")
    counts = []
    RubyPrune::Projects.new([]).scan([@projects, nested]) { |count| counts << count }
    assert_equal [1, 2], counts
  end

  def test_used_by
    assert_equal "current, global", RubyPrune.used_by(["active or configured", "running ruby-prune",
      "running process", "#{Dir.home}/.tool-versions"])
    assert_equal "global, running", RubyPrune.used_by(["#{Dir.home}/.tool-versions", "running process"])
    assert_equal "app, worker", RubyPrune.used_by(["active or configured", "/code/app/.ruby-version",
      "/code/app/Gemfile.lock", "/code/app/gems/worker/.ruby-version"])
    assert_equal "one/app, two/app", RubyPrune.used_by(["#{Dir.home}/one/app/Gemfile", "#{Dir.home}/two/app/Gemfile"])
    assert_equal "incomplete scan", RubyPrune.used_by(["incomplete scan"])
  end

  def test_project_files
    {".ruby-version" => "ruby-3.2.1@foo", ".tool-versions" => "ruby 3.1.1 3.2.1",
     "mise.toml" => "ruby = '3.2'", "Gemfile" => "ruby '3.2.1'",
     "Gemfile.lock" => "RUBY VERSION\n   ruby 3.2.1p10",
     ".rvmrc" => "rvm use 3.2.1"}.each do |name, text|
      path = File.join(@projects, name)
      File.write(path, text)
      RubyPrune::Projects.new([@row]).scan([@projects])
      assert_includes @row[:reasons], path
      File.delete(path)
    end
  end

  def install(path)
    FileUtils.mkdir_p("#{path}/bin")
    File.write("#{path}/bin/ruby", "")
    File.chmod(0755, "#{path}/bin/ruby")
    path
  end

  def test_managers
    asdf = install("#{@home}/.asdf/installs/ruby/3.2.1")
    mise = install("#{@home}/mise/3.2.1")
    rbenv = install("#{@home}/rbenv/3.2.1")
    rvm = install("#{@home}/.rvm/rubies/ruby-3.2.1")
    File.symlink(rvm, "#{@home}/.rvm/rubies/default")
    data = [{version: "3.2.1", install_path: mise}].to_json
    replies = {"asdf current ruby" => "ruby 3.2.1", "asdf list ruby" => "*3.2.1",
      "asdf where ruby 3.2.1" => asdf, "mise ls ruby --installed --json" => data,
      "mise ls ruby --prunable --json" => data, "rbenv version-name" => "system",
      "rbenv global" => "system", "rbenv commands" => "uninstall",
      "rbenv versions --bare" => "3.2.1", "rbenv prefix 3.2.1" => rbenv,
      "rvm current" => "system", "rvm list strings" => "ruby-3.2.1"}
    m = RubyPrune::Managers.new
    m.define_singleton_method(:available?) { |_| true }
    m.define_singleton_method(:capture) { |*args| replies.fetch(args.join(" ")) }
    rows, errors = m.entries
    assert_empty errors
    assert_equal %w[mise:3.2.1 asdf:3.2.1 rbenv:3.2.1 rvm:ruby-3.2.1], rows.map { |r| r[:id] }
    assert_equal [true,false,true,false], rows.map { |r| r[:reasons].empty? }
  end

  def test_read_only_cli
    path = install("#{@home}/rbenv/3.2.1")
    bin = "#{@home}/bin"
    Dir.mkdir(bin)
    ENV["PATH"] = bin
    File.write("#{bin}/rbenv", <<~SH)
      #!/bin/sh
      case "$1" in
        version-name|global) echo system ;;
        commands) echo uninstall ;;
        versions) echo 3.2.1 ;;
        prefix) echo "#{path}" ;;
        uninstall) [ "$2" = 3.2.1 ] && /bin/mv "#{path}" "#{path}.removed" ;;
      esac
    SH
    File.write("#{bin}/du", "#!/bin/sh\necho 1000\n")
    File.write("#{bin}/lsof", "#!/bin/sh\necho n/usr/bin/ruby\n")
    Dir["#{bin}/*"].each { |f| File.chmod(0755, f) }
    args = [RbConfig.ruby, File.expand_path("../exe/ruby-prune", __dir__)]
    out, status = Open3.capture2e(*args, chdir: @projects)
    assert status.success?, out
    refute_includes out, "\e["
    assert_includes out, "1 unreferenced installation"
    assert_includes out, "rbenv uninstall 3.2.1"
    assert File.directory?(path)

    File.write("#{@projects}/.ruby-version", "3.2.1")
    out, status = Open3.capture2e(*args, @projects, bin, "--json")
    assert status.success?, out
    row = JSON.parse(out).first
    assert_includes row.fetch("reasons"), "#{@projects}/.ruby-version"
    refute row.key?("command")
    refute row.key?("last_seen")
    assert File.directory?(path)
  end
end
