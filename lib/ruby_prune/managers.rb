module RubyPrune
  class Managers
    def capture(*args)
      # Let Open3 finish joining its pipe readers after a terminal interrupt.
      reader = Thread.new do
        Thread.current.report_on_exception = false
        Open3.capture3(*args)
      end
      out, err, status = reader.value
      raise "#{args.join(' ')} failed: #{err.strip}" unless status.success?
      out.strip
    ensure
      reader&.join if reader&.alive?
    end

    def available?(name)
      ENV.fetch("PATH").split(":").any? { |dir| File.executable?(File.join(dir, name)) }
    end

    def entries
      @rows = []
      @errors = []
      %w[mise asdf rbenv rvm].each do |manager|
        next unless available?(manager)
        send(manager)
      rescue StandardError => e
        @errors << "#{manager}: #{e.message}"
      end
      @rows.group_by { |row| row[:path] }.each_value do |group|
        group.each { |row| row[:reasons] << "shared path" } if group.size > 1
      end
      [@rows, @errors]
    end

    def add(manager, version, path, active, command)
      real = File.realpath(path)
      reasons = []
      reasons << "active or configured" if active
      reasons << "non-standard version" unless version.match?(/\A(?:ruby-)?\d+\.\d+\.\d+\z/)
      reasons << "external or linked installation" unless real.start_with?(File.realpath(Dir.home) + "/") &&
        !File.symlink?(path) && File.basename(real) == version && File.executable?("#{real}/bin/ruby") &&
        File.realpath("#{real}/bin/ruby").start_with?(real + "/")
      reasons << "running ruby-prune" if File.realpath(RbConfig.ruby).start_with?(real + "/")
      @rows << { id: "#{manager}:#{version}", version: version.delete_prefix("ruby-"),
                 path: real, reasons: reasons, command: command }
    end

    def mise
      installed = JSON.parse(capture("mise", "ls", "ruby", "--installed", "--json"))
      prunable = JSON.parse(capture("mise", "ls", "ruby", "--prunable", "--json"))
      installed.each do |item|
        v = item.fetch("version")
        path = item.fetch("install_path")
        unused = prunable.any? { |p| p["version"] == v && p["install_path"] == path }
        add("mise", v, path, item["active"] || !unused, ["mise", "uninstall", "ruby@#{v}"])
      end
    end

    def asdf
      base = File.join(ENV.fetch("ASDF_DATA_DIR", "~/.asdf"), "installs/ruby")
      return unless Dir.exist?(File.expand_path(base))
      current = capture("asdf", "current", "ruby")
      capture("asdf", "list", "ruby").lines.each do |line|
        v = line.strip.delete_prefix("*").strip
        next if v.empty?
        path = capture("asdf", "where", "ruby", v)
        active = line.include?("*") || current.split.include?(v) || path != File.expand_path(File.join(base, v))
        add("asdf", v, path, active, ["asdf", "uninstall", "ruby", v])
      end
    end

    def rbenv
      active = [capture("rbenv", "version-name"), capture("rbenv", "global")].join(" ").split(/[\s:]+/)
      removable = capture("rbenv", "commands").lines.map(&:strip).include?("uninstall")
      capture("rbenv", "versions", "--bare").split.each do |v|
        next if v == "system"
        path = capture("rbenv", "prefix", v)
        add("rbenv", v, path, active.include?(v), ["rbenv", "uninstall", v])
        @rows.last[:reasons] << "missing ruby-build" unless removable
      end
    end

    def rvm
      base = File.expand_path(ENV.fetch("rvm_path", "~/.rvm"))
      current = capture("rvm", "current").split("@").first
      default = File.join(base, "rubies/default")
      capture("rvm", "list", "strings").split.each do |v|
        next unless v.start_with?("ruby-")
        path = File.join(base, "rubies", v)
        active = current == v || !File.exist?(default) || File.identical?(path, default)
        add("rvm", v, path, active, ["rvm", "remove", v])
      end
    end
  end
end
