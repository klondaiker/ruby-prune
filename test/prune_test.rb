require "minitest/autorun"
require "tmpdir"
require_relative "../lib/ruby_prune"

class PruneTest < Minitest::Test
  def setup
    @saved = ENV.to_h
    @home = File.realpath(Dir.mktmpdir)
    ENV["HOME"] = @home
    ENV["XDG_STATE_HOME"] = @home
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
    row = @row.merge(id: "mise:3.2.1", kib: 2048)
    rows = [row.merge(reasons: ["/project/.ruby-version"]), row,
            row.merge(last_seen: Time.now.iso8601),
            row.merge(last_seen: (Time.now - 91 * 86400).iso8601)]
    compact, = capture_io { RubyPrune.report(rows, days: 90) }
    assert_equal ["Protected", "No usage history", "Recently used", "Eligible for removal"],
                 compact.lines.grep(/^mise/).map { |line| line.split("MiB").last.strip }
    refute_includes compact, "/project/"
    refute_includes compact, "unknown"
    verbose, = capture_io { RubyPrune.report(rows, days: 180, verbose: true) }
    assert_includes verbose, "/project/.ruby-version"
    assert_includes verbose, "Last seen:"
    refute_includes verbose, "Eligible for removal"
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

  def test_unknown_recent_old_and_protected
    assert_raises(RuntimeError) { RubyPrune.check(@row, 90, false) }
    RubyPrune.check(@row, 90, true)
    @row[:last_seen] = Time.now.iso8601
    assert_raises(RuntimeError) { RubyPrune.check(@row, 90, true) }
    @row[:last_seen] = (Time.now - 100 * 86400).iso8601
    RubyPrune.check(@row, 90, false)
    @row[:reasons] << "active"
    assert_raises(RuntimeError) { RubyPrune.check(@row, 90, true) }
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

  def test_tracker
    capture_io { RubyPrune.tracking }
    assert system(RbConfig.ruby, "-r#{RubyPrune.state}/tracker.rb", "-e", "exit")
    assert_equal 1, Dir["#{RubyPrune.state}/*.seen"].size
  end

  def test_interactive_removal_in_isolation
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
    args = [RbConfig.ruby, File.expand_path("../exe/ruby-prune", __dir__), "clean", "rbenv:3.2.1", @projects, "--include-unknown"]
    [ [["--dry-run"], "rbenv:3.2.1", true], [[], "no", false], [[], "rbenv:3.2.1", true] ].each do |flags, answer, expected|
      out, status = Open3.capture2e(*args, *flags, stdin_data: answer + "\n")
      assert_equal expected, status.success?, out
      assert_equal flags.empty? && expected, File.exist?("#{path}.removed")
    end
  end
end
