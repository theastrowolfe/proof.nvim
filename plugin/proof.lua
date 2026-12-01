-- proof.nvim - Word-style grammar underlines for Neovim, powered by `claude -p`.
--
-- Needs Neovim 0.10+ and a logged-in Claude Code (`claude`) on $PATH.
-- Vim 9 users get plugin/proof.vim instead; it skips itself under Neovim.
--
-- Commands: :Proof        check the current buffer now
--           :ProofClear   remove the underlines
--           :ProofAuto    toggle automatic checking (on idle and on save)
--           :ProofInstructions [text]  edit (or set) instructions for this
--                         buffer only; with ! clear them
--
-- Keys (normal mode, in prose buffers - see g:proof_filetypes):
--           ]g / [g       jump to the next / previous suggestion
--           gh            show the reason and suggested fix under the cursor
--           gy            accept the suggested fix under the cursor

if vim.g.loaded_proof then
  return
end
if vim.fn.has('nvim-0.10') == 0 then
  vim.api.nvim_echo({ { 'proof: needs Neovim 0.10 or later', 'ErrorMsg' } }, true, {})
  return
end
vim.g.loaded_proof = 1

local config = require('proof.config')
config.init()

local proof = require('proof')

proof.set_highlight()

local hl_group = vim.api.nvim_create_augroup('proof_highlight', { clear = true })
vim.api.nvim_create_autocmd('ColorScheme', {
  group = hl_group,
  callback = function() proof.set_highlight() end,
})

vim.api.nvim_create_user_command('Proof', function() proof.run(0) end,
  { desc = 'proof: check the current buffer now' })
vim.api.nvim_create_user_command('ProofClear', function() proof.clear(0) end,
  { desc = 'proof: remove the underlines' })
vim.api.nvim_create_user_command('ProofAuto', function() proof.toggle_auto() end,
  { desc = 'proof: toggle automatic checking' })

vim.api.nvim_create_user_command('ProofInstructions', function(o)
  if o.bang then
    proof.set_instructions(0, nil)
  elseif o.args ~= '' then
    proof.set_instructions(0, o.args)
  else
    proof.edit_instructions(0)
  end
end, { nargs = '*', bang = true, desc = 'proof: edit (or set, or ! clear) instructions for this buffer' })

local group = vim.api.nvim_create_augroup('proof', { clear = true })

vim.api.nvim_create_autocmd('FileType', {
  group = group,
  callback = function(ev)
    if config.is_prose(ev.match) then
      proof.setup_buffer(ev.buf)
    end
  end,
})

vim.api.nvim_create_autocmd({ 'CursorHold', 'BufWritePost' }, {
  group = group,
  callback = function(ev) proof.auto(ev.buf) end,
})

vim.api.nvim_create_autocmd('CursorHold', {
  group = group,
  callback = function() proof.hover() end,
})

vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave' }, {
  group = group,
  callback = function(ev) proof.resync(ev.buf) end,
})

vim.api.nvim_create_autocmd('BufWipeout', {
  group = group,
  callback = function(ev) proof.detach(ev.buf) end,
})

-- Buffers whose FileType fired before the plugin loaded (lazy loading).
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  if vim.api.nvim_buf_is_loaded(buf) and config.is_prose(vim.bo[buf].filetype) then
    proof.setup_buffer(buf)
  end
end

-- For headless testing: block until the current check has finished.
vim.cmd([[
function! ProofWait(...) abort
  return v:lua.require('proof').wait(get(a:, 1, 60000)) ? v:true : v:false
endfunction
]])
