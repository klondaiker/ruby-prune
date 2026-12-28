# ruby-prune

Inspect Ruby installations managed by mise, asdf, rbenv and RVM on macOS and Linux.
See disk usage and project references, optionally record launches, and remove one
reviewed installation at a time through its manager.

## Install

```sh
gem install ruby-prune
ruby-prune scan ~/code ~/work
ruby-prune scan ~/code --verbose
ruby-prune scan ~/code --json
```

Requires Ruby 3.1+, du, lsof and the relevant manager executables on PATH.
Use a recent mise with `mise ls --prunable`, ruby-build for rbenv uninstall,
and an RVM executable accessible outside shell functions.
RVM discovery covers MRI installations with names like `ruby-3.2.1`.

## Read the report

Scanning defaults to the current directory. Supply all project roots you care
about. The scan also checks version files directly in your home directory.
Use `--verbose` to see protection reasons and exact last seen dates.

| Status | Meaning |
| --- | --- |
| Protected | A project, process or safety check blocks removal. |
| No usage history | No launch was recorded. Removal is blocked by default. |
| Recently used | A launch was recorded within the last 90 days. |
| Eligible for removal | The last recorded launch is old enough and no protection was found. Confirmation is still required. |

Use `--older-than 180d` to change the threshold for either scan or clean.

The scanner reads .ruby-version, .tool-versions, common mise TOML files, Gemfile,
Gemfile.lock and .rvmrc as text. Matching a version protects it across managers.
Simple prefixes match all corresponding patch releases. Broad constraints may
protect extra versions. Dynamic Ruby code, custom configuration, multiline TOML
and aliases can be missed. The scanner skips symlinked directories and directories
named .git, node_modules, vendor, tmp, coverage or .bundle. Manager commands
still use their own configuration. Run from a trusted directory.

Sizes come from du on each installation directory. External gemsets and caches
are excluded. Process detection checks executable mappings visible to lsof for
the current user. Avoid shared installations. Stop related jobs before removal.

## Optional launch tracking

Run `ruby-prune tracking` and copy its printed export into a bash or zsh session
or startup file. The command installs a small standalone Ruby hook under
`$XDG_STATE_HOME/ruby-prune` (default `~/.local/state/ruby-prune`).
It leaves your shell files untouched. Remove the export and start a fresh shell
to disable tracking before deleting the hook.

Ruby processes inheriting RUBYOPT record a local Unix timestamp keyed by
installation device and inode. No command arguments or project names are logged.
IDEs, services, separate shells and programs ignoring RUBYOPT may be missed.
An old timestamp only tells you when this hook last saw a launch. Tracking
cannot reconstruct prior usage. Review the report before every removal.

## Remove one installation

Use the exact ID from the report and specify at least one project root.

```sh
ruby-prune clean mise:3.2.1 ~/code --older-than 90d --dry-run
ruby-prune clean mise:3.2.1 ~/code --older-than 90d
```

The default minimum age is 90 days. Unknown history blocks removal unless
you explicitly pass `--include-unknown`. This flag never bypasses protection
or the minimum age of a recorded launch.

```sh
ruby-prune clean rvm:ruby-3.2.1 ~/code --include-unknown --dry-run
```

Review the path and command. Back up any gems and local data you need.
Removal can permanently delete local data, including RVM aliases and wrappers.
Type the full installation ID to confirm. The tool rescans before invoking
the manager, which may also prompt you. There is no bulk or unattended deletion.

## Development

Run `ruby test/prune_test.rb` with Minitest installed. Build with
`gem build ruby-prune.gemspec`. Tests use simulated managers for removal.

MIT licensed.
