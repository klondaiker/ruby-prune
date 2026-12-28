# Standalone RUBYOPT hook. Never prevent the host program from starting.
begin
  require "rbconfig"
  root = File.realpath(RbConfig::CONFIG.fetch("prefix"))
  stat = File.stat(root)
  marker = File.join(__dir__, "#{stat.dev}-#{stat.ino}.seen")
  File.open(marker, "w", 0600) { |io| io.puts Time.now.to_i }
rescue StandardError
  nil
end
