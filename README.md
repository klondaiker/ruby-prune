# ruby-prune

See which projects use each Ruby and how much space you could free up.
Works with **mise, asdf, rbenv and RVM** on macOS and Linux.

```sh
gem install ruby-prune
ruby-prune ~/code
```

```text
Installation       Size  Gem updated  Used by
mise:3.1.2       84 MiB  2026-12-28   current, global
mise:3.4.8      116 MiB  2026-03-25   lms
asdf:3.2.0      100 MiB  2023-01-02   —

1 unreferenced installation (100.0 MiB)

To remove:
  asdf uninstall ruby 3.2.0
```

**Nothing is deleted.** A dash under **Used by** means the scan found no references.
Include all your project folders before running a suggested command.

**Gem updated** shows when the newest gemspec was modified. It only estimates
the install time and never affects removal suggestions.

```sh
ruby-prune                       # Scan the current directory
ruby-prune ~/code ~/work         # Scan multiple folders
ruby-prune ~/code --verbose      # Show paths and gem names
ruby-prune ~/code --json         # Export as JSON
```

Requires Ruby 3.1+, `du` and `lsof`.
