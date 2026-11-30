# Naïve but fast __git_ps1 replacement for WSL2 and Git for Windows

Born out of annoyance at Git for Windows' ludicrous prompt slowness.
Using only shell builtins, the prompt can render in under 10 ms.

The price is some of the accuracy and detail that `__git_ps1` provides.
Some things git does are just too complex to be worth replicating in the shell.

## Usage

Saving the script in `~/.config/git/git-prompt.sh` makes Git for windows' bash
not load git-completion/__git_ps1, skip one git invocation, and not build PS1.
If you do both in your profile, that's another speedup at starting bash.

Source the script in your `.bashrc` or `.zshrc`, then call `__naive_git_ps1`
the same way you would call `__git_ps1`:

```bash
# fastest: PROMPT_COMMAND mode, with <pre> and <post> (and an optional format)
PROMPT_COMMAND='__naive_git_ps1 "\u@\h:\w" "\\\$ "'

# or bash 5.3+: nofork command substitution, also fast
PS1='\u@\h:\w${ __naive_git_ps1; }\$ '
```

```zsh
# zsh
precmd() { __naive_git_ps1 "%n@%m:%~" "%# " }
```

*Any* `$()` or backticks in `PS1` fork a subshell and slow the prompt down. If
you use PROMPT_COMMAND mode, keep other commands out of your `PS1`, too.

## What it shows

- the branch, or `(shortsha...)` when HEAD is detached
- `BARE:`
- `GIT_DIR!`
- `|SPARSE` or `?`
- `|REBASE n/m`
- `|AM`, `|AM/REBASE`
- `|MERGING`
- `|CHERRY-PICKING`
- `|REVERTING`
- `|BISECTING`
- colors with `GIT_PS1_SHOWCOLORHINTS`

| Variable                 | Symbol | Meaning                                              |
|--------------------------|--------|------------------------------------------------------|
| `GIT_PS1_SHOWSTASHSTATE` | `$`    | something is stashed                                 |
| `GIT_PS1_SHOWDIRTYSTATE` | `#`    | unborn branch (no commit yet). `*` and `+` need git. |
| `GIT_PS1_SHOWUPSTREAM`   | `=`    | the branch and its upstream are the same commit      |
|                          | `<>`   | they differ                                          |

Telling which way they differ (ahead, behind or diverged) needs a commit walk,
which means running git. `GIT_PS1_SHOWUPSTREAM="verbose"` shows `|u=` and `|u<>`
instead, and `"verbose name"` also appends the upstream name, e.g. `origin/main`.

Also honored: `GIT_PS1_STATESEPARATOR`, `GIT_PS1_COMPRESSSPARSESTATE`,
`GIT_PS1_OMITSPARSESTATE`, `GIT_PS1_COLOR_PRE` / `GIT_PS1_COLOR_POST`.

Works in linked worktrees and submodules.

### Features gone compared to `__git_ps1`, because each needs to run git

- `*` and `+` (dirty, staged)
- `%` (untracked)
- `|CONFLICT`
- ahead/behind counts
- `GIT_PS1_DESCRIBE_STYLE` (a detached HEAD always shows the short sha)

### Unsupported

These are all too complex to work out without running git:

- reftable repos (the prompt shows `(reftable)`)
- `GIT_DIR`
- `GIT_WORK_TREE`
- `GIT_CEILING_DIRECTORIES`
- `core.preferSymlinkRefs`
- svn upstreams
- `bash.*` config overrides

### Config

Only the repo's own config (`$GIT_COMMON_DIR/config`) is read, plus the
worktree's `config.worktree` in repos with `extensions.worktreeConfig`.
System and global (user) config is ignored to keep things simple.

Keys used: `core.bare` and `core.sparseCheckout`, plus `branch.<name>.remote`,
`branch.<name>.merge` and `remote.<name>.fetch` when `GIT_PS1_SHOWUPSTREAM` is set.

## Thanks

Improved with help from fellow sufferers' gists:
- https://gist.github.com/wolever/6525437
- https://gist.github.com/Ragnoroct/c4c3bf37913afb9469d8fc8cffea5b2f

Vastly improved after letting an LLM agent loose on it.
