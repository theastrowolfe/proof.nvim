# proof.nvim

Word-style grammar underlines for Neovim, powered by Claude Code.

proof.nvim sends the buffer you are writing to `claude -p` in the background,
asks for a list of spelling, grammar and phrasing problems, and underlines
each one in the buffer. Rest the cursor on an underline to see the reason and
the suggested fix, and press a key to accept it. It is the half of Grammarly
that rule-based checkers miss, inside the editor you already use.

It needs no language server and no API key. It runs on a Claude Pro or Max
subscription through the `claude` command-line tool.

> [!IMPORTANT]
> Claude ported `https://github.com/mtelvers/proof.vim` to Neovim

## Requirements

- Neovim 0.10 or later. Check with `:version`.
- [Claude Code](https://claude.com/claude-code) installed and logged in, so
  that `claude -p` works from a shell.

## Install

With a plugin manager, point it at the GitHub path. No `setup()` call is
needed. For example, with lazy.nvim:

```lua
{ 'theastrowolfe/proof.nvim' }
```

Or use Neovim's built-in package support:

```sh
git clone https://github.com/theastrowolfe/proof.nvim ~/.local/share/nvim/site/pack/plugins/start/proof.nvim
```

The plugin is `plugin/proof.lua` plus the modules in `lua/proof/`, so install
the whole repository rather than a single file.

## Use

Open a Markdown file and write. When you pause for `'updatetime'`
milliseconds (4 seconds by default), or when you save, the buffer is checked
and problems are underlined in orange. You can keep working while the check
runs; it takes a few seconds.

| Key | Action |
|-----|--------|
| `]g` / `[g` | jump to the next / previous suggestion |
| `gh` | show the reason and suggested fix for the suggestion under the cursor |
| `gy` | accept the suggested fix under the cursor |

Resting the cursor on an underline pops the suggestion up automatically.

| Command | Action |
|---------|--------|
| `:Proof` | check the current buffer now, whatever its filetype |
| `:ProofClear` | remove the underlines |
| `:ProofAuto` | toggle automatic checking on idle and on save |
| `:ProofInstructions` | edit extra instructions for this buffer only (see below) |

Each automatic check is one call to Claude, so one call per pause after
editing. If you would rather control when that happens, set
`vim.g.proof_auto = false` and run `:Proof` yourself.

If you edit the buffer while a check runs, its result is thrown away,
because its spans refer to the old text. With automatic checking on, the
next pause starts a fresh check. Running `:Proof` again after an edit
cancels the check in progress and starts a new one. Editing the text of a
suggestion yourself removes that suggestion.

## Configuration

Set these in `init.lua` before the plugin loads. The values shown are the
defaults.

```lua
vim.g.proof_model = 'sonnet'      -- 'haiku' is faster, 'opus' more thorough
vim.g.proof_effort = 'low'
vim.g.proof_auto = true           -- false: check only with :Proof
vim.g.proof_filetypes = { 'markdown', 'text', 'tex', 'plaintex', 'mail',
                          'gitcommit', 'rst', 'asciidoc' }
vim.g.proof_max_bytes = 40000     -- refuse to check buffers larger than this
vim.g.proof_no_maps = false       -- true: define no key mappings
vim.g.proof_hover = true          -- false: popup only on gh, not on CursorHold
vim.g.proof_instructions = ''     -- extra guidance appended to the prompt
```

They are ordinary global variables, so `let g:proof_model = 'haiku'` in
`init.vim` works too.

### Setting options from your plugin spec

Instead of global variables you can pass the same options, without the
`proof_` prefix, to `setup()`. lazy.nvim calls it for you with the spec's
`opts`:

```lua
{
  'theastrowolfe/proof.nvim',
  opts = {
    model = 'haiku',
    instructions = 'Use British English spelling. Do not flag the passive voice.',
  },
}
```

`setup()` only writes the matching `vim.g.proof_*` variables, so the two
styles mix freely, and an unknown key gets a warning. It is optional:
without `opts` the plugin works as before.

### Extra instructions

`instructions` (`vim.g.proof_instructions`) adds your own guidance to the
built-in system prompt. Use it for house style, a dialect, or words to
leave alone:

```lua
vim.g.proof_instructions = {
  'Use British English spelling.',
  'Allow sentence fragments in bullet lists.',
  'Never flag these product names: Kubernetes, Grafana, proof.nvim.',
}
```

It may be a string or a list of strings (joined with newlines). Your text
goes *after* the built-in prompt, and the prompt tells Claude to follow it
where the two conflict. A final line then repeats the reply-format rule, so
a stray instruction cannot break the JSON that proof.nvim parses. You
refine the copy editor; you do not replace it. As with the other options,
a change takes effect on the next check.

### Instructions for one buffer

`:ProofInstructions` opens a popup to edit instructions for the current
buffer only, such as "This is a cover letter; keep the tone formal". The
global instructions are shown at the top, read-only, for reference.

| In the popup | Action |
|--------------|--------|
| `:w` | save (the popup stays open) |
| `<CR>` | save and close |
| `q` / `<Esc>` | close |

If there are unsaved edits when you close the popup or move to another
window, you are asked to Save, Discard or Cancel. Cancel keeps the popup
open (or takes you back to it). Once saved, it closes without asking.

`:ProofInstructions {text}` sets them without the popup, and
`:ProofInstructions!` clears them, as does saving an empty popup.

They go into the prompt *after* the global instructions, so where the two
conflict the buffer's own win. Saving cancels any check in progress and,
with automatic checking on, starts a fresh one, because the current
underlines came from the old prompt. Nothing is saved to disk: the
instructions last as long as the buffer.

They are stored in `b:proof_instructions` (a string or a list of strings),
so you can also set them from an autocmd, for example for every Git commit
message:

```lua
vim.api.nvim_create_autocmd('FileType', {
  pattern = 'gitcommit',
  callback = function(ev)
    vim.b[ev.buf].proof_instructions = 'Imperative mood. Subject line under 50 characters.'
  end,
})
```

With `vim.g.proof_no_maps = true`, map the functions yourself:

```lua
local proof = require('proof')
vim.keymap.set('n', ']g', function() proof.jump('f') end)
vim.keymap.set('n', '[g', function() proof.jump('b') end)
vim.keymap.set('n', 'gh', proof.show)
vim.keymap.set('n', 'gy', proof.fix)
```

### Underline colour

The underline is the `ProofError` highlight group, reapplied whenever a
colour scheme loads. To change it, give a table for `nvim_set_hl()`:

```lua
vim.g.proof_highlight = { undercurl = true, sp = 'Blue' }
```

or the arguments you would pass to `:highlight`:

```lua
vim.g.proof_highlight = 'gui=undercurl guisp=Blue'
```

The underline colour comes from `sp` (`guisp`) and shows only with
`'termguicolors'` on. Neovim 0.10 turns that on by itself in terminals that
support it.

## Diagnostics

Each suggestion is also a diagnostic in the `proof` namespace, with severity
HINT and source `proof`. That means `vim.diagnostic.get()`,
`vim.diagnostic.setqflist()` and diagnostic counts in a statusline include
them:

```vim
:lua vim.diagnostic.setqflist({ namespace = require('proof').ns })
```

proof draws its own `ProofError` underline, so it turns off the built-in
underline, signs and virtual text for its namespace. Your global
`vim.diagnostic.config()` does not add a second underline or a sign column
entry. The automatic popup stays closed while another float is showing,
such as an LSP hover or `vim.diagnostic.open_float()`.

## Pairing with the built-in spell checker

proof.nvim is for grammar and phrasing. For instant spelling on every
keystroke, use Neovim's built-in checker alongside it:

```lua
vim.opt.spell = true
vim.opt.spelllang = 'en_gb'
```

Neovim's default colour scheme already undercurls spelling mistakes. With
another scheme, redefine the four spell groups to get coloured underlines
that match proof.nvim:

```lua
vim.api.nvim_set_hl(0, 'SpellBad',   { undercurl = true, sp = 'Red' })
vim.api.nvim_set_hl(0, 'SpellCap',   { undercurl = true, sp = 'Blue' })
vim.api.nvim_set_hl(0, 'SpellRare',  { undercurl = true, sp = 'Magenta' })
vim.api.nvim_set_hl(0, 'SpellLocal', { undercurl = true, sp = 'Cyan' })
```

## Curly underlines in a terminal

Undercurl needs three things to line up: the terminal emulator must support
it (kitty, WezTerm, Alacritty, foot, iTerm2 and recent GNOME Terminal do;
macOS Terminal.app does not), Neovim must know the escape codes, and anything
in between, such as tmux, must pass them through. Where any of these is
missing you get a plain straight underline instead, which still works.

Neovim reads these capabilities from terminfo and fills in the undercurl
codes for common terminals. Inside tmux (3.2 or later), tell tmux that the
outer terminal supports underline styles, in `~/.tmux.conf`:

```
set -as terminal-features ",xterm-256color:usstyle"
```

If you still get straight underlines, add the codes to tmux's terminfo
overrides:

```
set -as terminal-overrides ',*:Smulx=\E[4::%p1%dm'
set -as terminal-overrides ',*:Setulc=\E[58::2::%p1%{65536}%/%d::%p1%{256}%/%{255}%&%d::%p1%{255}%&%d%;m'
```

Detach and reattach for these to take effect.

## How it works

The buffer is piped to `claude -p` with a system prompt that asks for a JSON
array of `{original, replacement, reason}` objects, where `original` is a
short span copied verbatim from the document. Each span is located in the
buffer with a plain substring search and marked with an extmark, which is
published as a diagnostic. There is no line-number arithmetic for the model
to get wrong. Extmarks move with edits, so accepting a fix replaces only
that span and the other underlines on the line stay on their text.

For headless testing, `ProofWait([timeout_ms])` blocks until the current
buffer's check finishes and returns whether it succeeded:

```sh
nvim --headless -c Proof -c 'call ProofWait()' -c 'lua print(#vim.diagnostic.get(0))' -c 'qa!' notes.md
```

## Licence

MIT. See [LICENSE](LICENSE).
