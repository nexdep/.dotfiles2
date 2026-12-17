# Machines and tiers

Each tier is a superset of the one below it (laptop ⊃ wsl ⊃ server):

| Tier  | Machines       | Programs                                          |
|-------|----------------|---------------------------------------------------|
| core  | all            | zsh (default shell), sudo (passwordless for the sudo group), gopass (+ password store), gnupg (+ personal GPG key, scdaemon), starship, Ubuntu Mono Nerd Font (+ fontconfig, xz-utils), Noto core fonts, neovim (+ LazyVim config and its toolchain: build-essential, npm, luarocks, sqlite3, fd, tree-sitter via Rust), cargo-update, systemctl-tui, vim-gtk3 (+ vimrc), tmux (+ config), ssh config, git (+ config), WezTerm config, git-lfs, gh (official repo), lazygit, prompts, ripgrep, fzf, bat, zoxide, eza, fastfetch, jq, btop, restic, sshfs (+ fuse3), openssh-server, mosh, tailscale, rclone, Claude Code (+ bubblewrap), Codex CLI, Cursor Agent CLI, GitHub Copilot CLI, Pi CLI, opencode, Herdr (+ config), uv, ouch, curl, chezmoi |
| extra | laptop, wsl    | gomi (+ config), conda (miniforge), yazi (+ config, previews: imagemagick, ffmpeg, poppler, chafa, 7z), rga (+ pandoc), dezoomify-rs, LaTeX (texlive + biber + latexmk), zathura, qt6-wayland |
| gui   | laptop         | Firefox Developer Edition, Thunderbird Beta, WezTerm (nightly), VS Code Insiders, Obsidian, Evolution (+ EWS), Google Chrome, Slack, Zoom, ParaView, VLC, Zotero, Clockify, LibreOffice (+ en-US help), Spotify, OneDrive client, libfuse2t64 (AppImage support) |

Docker is a deliberate machine-specific exception to the tier hierarchy:

| Machine selector | Machines       | Programs |
|------------------|----------------|----------|
| docker host      | server, laptop | Docker Engine and CLI, containerd, Buildx, Docker Compose |

Docker is not installed on WSL, where containers are expected to be provided
separately (for example by Docker Desktop's WSL integration).

On every machine, bootstrap validates `lib/90-dotfiles-nopasswd` and installs
it as `/etc/sudoers.d/90-dotfiles-nopasswd`, owned by root with mode `0440`.
It grants `NOPASSWD: ALL` to Ubuntu's `sudo` group. The first bootstrap may
need the account's existing sudo password before the policy is installed;
later sudo commands and bootstrap runs do not prompt.

The `.zshrc` is layered the same way: a core fragment for every machine
(vi-mode line editing, EDITOR=nvim, completion styles + `~/.dircolors`,
eza aliases with auto-listing on cd, a zoxide-backed `cd` (frecency
jumps), the acp/mkcd/scroll/showpath helpers, and a background
update that fast-forward pulls `~/.dotfiles` and applies the dotfiles up to
once every 12 hours), a wsl fragment (clip/start interop
aliases, an `explorer` alias for Windows Explorer, Windows VS Code on PATH),
a workstation fragment for laptop/wsl,
and a server fragment for servers. The
fragments live in `home/.chezmoitemplates/` and are assembled by
`home/dot_zshrc.tmpl` based on the machine type stored in chezmoi's data;
the assembled shell does not automatically start or attach to tmux. tmux
remains installed and configured for manual use.

The interactive sugar is deliberately kept harmless to scripts and
coding agents (whose harnesses replay snapshotted functions into
non-interactive shells): the zoxide `cd` wrapper and the eza auto-listing
`chpwd` hook check `[[ -o interactive && -t 1 ]]` at call time and fall
back to the plain builtin / a no-op, and fzf keybindings only load with a
TTY. A mistyped `cd` path in a script therefore fails loudly instead of
frecency-jumping somewhere unexpected.

The auto-listing style is controlled by `CD_LS` (`full` — the default,
long listing with git status; `short` — just the names, one per line; `off`).
`cdls` toggles between full and short for the current session; `off` is
never reached by toggling and must be asked for with `cdls off` (or
`cdls <mode>` to pick any mode). `export CD_LS=<mode>` in a
`~/.zsh/*.zsh` drop-in changes the default on one machine.

The core zshrc also sources every file in `~/.zsh/`, a machine-local
drop-in dir that chezmoi leaves unmanaged — with two exceptions:
`~/.zsh/codex.zsh` (the `codex-mr` / `codex-me` aliases, which run Codex with
`CODEX_HOME` set to `~/.codex-mit-research` / `~/.codex-mit-enterprise`) is
deployed on every machine, and `~/.zsh/neutronics.zsh` (OpenFOAM lazy-loader,
OpenMC data paths) is deployed on laptop and wsl (not servers), gated in
`home/.chezmoiignore`. A guarded `~/.config/secrets.env` is sourced too,
for machine-local secrets that never enter the repo.

The SSH client config (`home/private_dot_ssh/config`) is deployed to
`~/.ssh/config` on every machine — only the config (host aliases) is
versioned, never private keys. The `private_` prefix keeps `~/.ssh` at mode
`0700`, and chezmoi manages just that one file, leaving existing keys and
`known_hosts` in place. On WSL, a chezmoi `run_after` script
(`home/.chezmoiscripts/`) additionally mirrors the config into the Windows
user's home as `.ssh/config_dotfiles` and prepends
`Include config_dotfiles` to the Windows `.ssh/config` (creating it if
missing), so Windows-side tools resolve the same host aliases while
Windows-only hosts stay in the Windows file. The script no-ops when WSL
interop is unavailable (as in CI containers).

The Yazi config is also mirrored from WSL into the Windows host by a
`run_after` script. It copies the four managed TOML files to
`%AppData%\yazi\config`, overwriting those files when their dotfile sources
change while leaving Windows-side plugins and unrelated files untouched. The
script does not install plugins for Windows and no-ops without WSL interop.

The shared WezTerm config (`home/dot_wezterm.lua`) deploys to `~/.wezterm.lua`
on every machine. A Linux laptop uses it directly; on WSL, a `run_after`
script atomically mirrors it to `%USERPROFILE%\.wezterm.lua` for Windows
WezTerm. The config selects Gnome- or Windows-style integrated title buttons
at runtime; native Linux uses its login shell, while Windows defaults to WSL
in the default Linux user's home and offers WSL and PowerShell launchers. The
mirror owns the Windows file and no-ops when WSL interop is unavailable. The
WSL zsh fragment emits OSC 7 before each prompt so Windows WezTerm sees the
real Linux working directory instead of the `wsl.exe` process directory. Its
`Ctrl-a` leader mirrors the tmux
pane and tab workflow: `|` / `-` split right/below, `Ctrl-h/j/k/l` navigate
panes, `x` closes a pane, `r` reloads the config, `c` opens a tab at home,
`v` opens one immediately to the right with the current working directory,
`[` enters vi-style copy mode, and `Shift-v` copies the latest prompt, command,
and output as one block. The latter uses OSC 133 semantic zones, excludes the
new empty prompt after a completed command, and copies partial output while a
command is still running. The same chord works through tmux: its raw markers
drive tmux prompt navigation, explicitly wrapped markers reach WezTerm, and
tmux copy operations publish through OSC 52. Home tabs use the local WSL home
in local panes and the remote user's home in SSH domains. `Alt-h` / `Alt-l`
switch tabs without the leader. tmux session/workspace navigation is
intentionally not mapped in WezTerm. The old tmux `Prefix+Shift-v`
scrollback-in-Neovim binding is replaced by the command-block copy action.

The Windows PowerShell 7 profile is also owned from WSL. A WSL-only
`run_after` script asks `pwsh.exe` for `$PROFILE`, converts that result to a
WSL path, and atomically overwrites the file with the managed Yazi `y` wrapper
and zoxide initialization. The profile also emits OSC 133 boundaries around
PowerShell prompts, complete submitted input, and command output so the shared
WezTerm command-block shortcut has the same behavior there. It creates the
profile directory when needed and no-ops when WSL interop or PowerShell 7 is
unavailable.

All WSL-to-Windows configuration writes compare before replacing and retry up
to four times with short backoff. Persistent Windows filesystem or interop
failures do not abort Linux bootstrap: they are collected into a prominent
warning summary at the end of the run. Because these scripts check on every
chezmoi apply, a later run retries any Windows update that remained stale.

The git config is deployed on every machine from `home/dot_gitconfig`,
`home/dot_gitconfig_nexdep`, `home/dot_gitconfig_marco` and
`home/dot_gitignore_global` — plain static files, identical everywhere. The
top-level `~/.gitconfig` picks a per-account identity file with
`includeIf "hasconfig:remote.*.url:…"`, so a repo whose remote is under
`nexdep/**` uses `~/.gitconfig_nexdep` and one under `marco-de-pietri/**` uses
`~/.gitconfig_marco` (each sets its own name/email and a `core.sshCommand`
selecting that account's key). Only config is versioned, never the
`~/.ssh/marco-dev-*` keys those `sshCommand`s point at (same policy as the SSH
config). An ephemeral VS Code dev-container credential helper that had been
injected into the marco identity was intentionally dropped, since its path
only exists inside that throwaway container.

`home/dot_prompts/shared/` deploys to `~/.prompts/shared/` on every
machine — personal reference prompts for research reading/writing (paper
proofreading, replication, summarization, etc.), plain static markdown
files with no associated program.

`home/dot_scripts/` deploys to `~/.scripts/` on every machine — handy
standalone scripts that are **not** used by `bootstrap.sh`, organized into
category subfolders: `gpg/` (GPG key backup/import tools), `hetzner_mount/` (SSHFS
Storage Box user-systemd mount), `openmc_scripts/` (conda/OpenMC build +
neutronics tooling + data fetcher), `restic_b2_backups/`
(restic→Backblaze systemd backup, plus a restore script for pulling a
backed-up folder back after redeploying a system), and `deploy_secrets/`
(writes API-key env files from gopass secrets, e.g. `~/.hermes/.env` and
`~/.openclaw/.env`, deploys Restic/Backblaze credentials as root-owned files
under `/etc/restic`, deploys multiline SSH private keys with matching
derived public keys, authenticates GitHub CLI for the `marco-de-pietri`
and `nexdep` accounts, and writes the per-workspace Codex homes
`~/.codex-mit-{research,enterprise}/config.toml`).
Unlike the `lib/` install scripts they are
self-contained and do not source `lib/common.sh`, since they run from
`~/.scripts/` rather than the repo. Secrets are never committed — the Restic
config creator writes only `CHANGE_ME` placeholders into `/etc/restic`, and
the separately run `deploy_secrets/restic_b2.sh` replaces the credential
files from the user's unlocked gopass store. Likewise,
`deploy_secrets/gh_tokens.sh` pipes the two `gh/*-token-1` entries directly
from gopass into `gh auth login`; it uses the deliberately requested
plaintext gh credential storage, attempts both accounts, and leaves `nexdep`
active after a successful run. `deploy_secrets/deploy_codex.sh` reads the
`codex/mit-*-workspace-id` entries and writes a `config.toml` per workspace
(ChatGPT login forced to that workspace, file-based credential store) into a
0700 dir with a 0600 file; on re-runs it replaces only those top-level keys and
keeps whatever Codex itself added (e.g. project trust). Use a workspace with
the `codex-mr` / `codex-me` aliases from `~/.zsh/codex.zsh`.

The core `.zshrc` sources every file in `~/.zsh/` (a drop-in dir that is
not chezmoi-managed apart from `codex.zsh` and `neutronics.zsh`): put machine-local shell snippets there instead of
editing the generated `~/.zshrc`. For example
`~/.scripts/openmc_scripts/openmc_data_fetcher.sh` downloads nuclear data and
writes the `OPENMC_CROSS_SECTIONS` / `OPENMC_CHAIN_FILE` exports to
`~/.zsh/openmc.zsh`.

A few empty quiet-login markers (`~/.hushlogin`, `~/.motd_shown`,
`~/.sudo_as_admin_successful`) are deployed **only on wsl**, gated by
`home/.chezmoiignore` (which ignores them on server/laptop). They carry the
`empty_` attribute so chezmoi keeps the zero-byte files; no program is
associated with them.
