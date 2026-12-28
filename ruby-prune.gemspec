require_relative "lib/ruby_prune/version"
Gem::Specification.new do |s|
  s.name = "ruby-prune"
  s.version = RubyPrune::VERSION
  s.authors = ["Alexandr Zavgorodnev"]
  s.email = "klondaiker@bk.ru"
  s.license = "MIT"
  s.homepage = "https://github.com/klondaiker/ruby-prune"
  s.metadata = { "source_code_uri" => s.homepage, "allowed_push_host" => "https://rubygems.org" }
  s.summary = "Find and interactively remove unused Ruby installations across version managers"
  s.description = "Check local project references, disk usage and optional launch history for mise, asdf, rbenv and RVM."
  s.required_ruby_version = ">= 3.1"
  s.files = Dir["lib/**/*.rb", "exe/*", "README.md", "LICENSE.txt"]
  s.bindir = "exe"
  s.executables = ["ruby-prune"]
end
