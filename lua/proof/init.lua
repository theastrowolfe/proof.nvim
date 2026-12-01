-- proof: Word-style grammar underlines for Neovim, powered by `claude -p`.
--
-- Public API (used by plugin/proof.lua):
--   run(buf)      check a buffer now (:Proof)
--   clear(buf)    remove the underlines (:ProofClear)
--   toggle_auto() toggle automatic checking (:ProofAuto)
--   show()        float with the reason and fix under the cursor (gh)
--   fix()         apply the fix under the cursor (gy)
--   jump(dir)     next ('f') / previous ('b') suggestion (]g / [g)
--   wait(ms)      block until the current check finishes (headless tests)
--   setup(opts)   set options from a table (lazy.nvim `opts`); optional
--   set_instructions(buf, text)  set or clear (nil/'') b:proof_instructions
--   edit_instructions(buf)       popup editor for b:proof_instructions

local config = require('proof.config')
local claude = require('proof.claude')
local marks = require('proof.marks')
local ui = require('proof.ui')

local M = {}

M.ns = marks.ns

-- jobs[buf]  = { obj = vim.SystemObj, seq = n, tick = changedtick at start }
-- ticks[buf] = changedtick of the last check started (or of our own fix),
--              so automatic checks skip unchanged buffers.
local jobs = {}
local ticks = {}
local seq = 0

local function valid(buf)
  return type(buf) == 'number' and vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf)
end

local function changedtick(buf)
  return vim.api.nvim_buf_get_changedtick(buf)
end

-- A job counts as running until on_done has handled it (the process may
-- already have exited while its result waits in the event queue).
local function running(buf)
  return jobs[buf] ~= nil
end

local function cancel(buf)
  local j = jobs[buf]
  jobs[buf] = nil
  if j and j.obj and not j.obj:is_closing() then
    pcall(j.obj.kill, j.obj, 15)
  end
end

local function on_done(buf, my_seq, code, out, err, signal)
  local j = jobs[buf]
  -- A newer check started, or this one was cancelled: ignore.
  if not j or j.seq ~= my_seq then
    return
  end
  jobs[buf] = nil
  if not valid(buf) then
    return
  end
  if code ~= 0 then
    if signal and signal ~= 0 then
      return -- killed
    end
    local msg = (err ~= '' and err or out):gsub('%s+$', '')
    ui.message('claude failed: ' .. msg:sub(1, 200), 'ErrorMsg')
    return
  end
  if changedtick(buf) ~= j.tick then
    -- The text changed while Claude was reading it. With automatic checking
    -- on, the next pause rechecks (ticks[buf] no longer matches).
    if not config.auto() then
      ui.message('buffer changed during the check; run :Proof again')
    end
    return
  end
  local items, perr = claude.parse(out)
  if not items then
    ui.message(perr, 'ErrorMsg')
    return
  end
  local n = marks.mark(buf, items)
  vim.b[buf].proof_done = 1
  ui.message(n == 0 and 'nothing to fix' or (n .. ' suggestion' .. (n == 1 and '' or 's') .. '  (]g to review)'))
end

--- Check `buf` (default: current buffer) now.
function M.run(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if not valid(buf) then
    return
  end
  local tick = changedtick(buf)
  if running(buf) then
    if jobs[buf].tick == tick then
      ui.message('already checking')
      return
    end
    cancel(buf) -- the text has changed since that check started
  end

  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local text = table.concat(lines, '\n')
  if not text:find('%S') then
    return
  end
  local limit = config.max_bytes()
  if #text > limit then
    ticks[buf] = tick -- warn once per change, not on every pause
    ui.message(('buffer too large to check (%d bytes, limit g:proof_max_bytes)'):format(#text), 'WarningMsg')
    return
  end

  ticks[buf] = tick
  vim.b[buf].proof_done = nil
  seq = seq + 1
  local my_seq = seq
  local obj, err = claude.start(buf, text .. '\n', function(code, out, stderr, signal)
    on_done(buf, my_seq, code, out, stderr, signal)
  end)
  if not obj then
    local why = (err or ''):find('ENOENT') and 'is it on $PATH?' or (err or '')
    ui.message('could not start claude (' .. why .. ')', 'ErrorMsg')
    return
  end
  jobs[buf] = { obj = obj, seq = my_seq, tick = tick }
  ui.message('checking...')
end

function M.clear(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  ui.close()
  marks.clear(buf)
end

--- Cleanup when a buffer is wiped out: stop its check and drop all state.
function M.detach(buf)
  cancel(buf)
  ticks[buf] = nil
  marks.detach(buf)
end

local function at_cursor()
  local buf = vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(0)
  return marks.at(buf, pos[1] - 1, pos[2]), buf
end

function M.show()
  local f = at_cursor()
  if not f then
    return
  end
  ui.show({ f.reason, 'Fix: ' .. f.replacement, '(gy to accept)' }, f.id)
end

function M.fix()
  local f, buf = at_cursor()
  if not f then
    ui.message('no suggestion under the cursor')
    return
  end
  if not vim.bo[buf].modifiable then
    ui.message('buffer is not modifiable', 'WarningMsg')
    return
  end
  ui.close()
  local before = changedtick(buf)
  -- Remove this finding first so its extmark does not stretch over the
  -- replacement. The other extmarks on the line move with the edit.
  marks.remove(buf, f.id)
  local ok, err = pcall(vim.api.nvim_buf_set_text, buf, f.row, f.col, f.end_row, f.end_col,
    vim.split(f.replacement, '\n', { plain = true }))
  if not ok then
    ui.message('could not apply fix: ' .. tostring(err), 'ErrorMsg')
    marks.sync(buf)
    return
  end
  marks.sync(buf)
  -- Our own edit should not trigger another check, nor make a check that is
  -- already running look stale.
  local now = changedtick(buf)
  if ticks[buf] == before then
    ticks[buf] = now
  end
  if jobs[buf] and jobs[buf].tick == before then
    jobs[buf].tick = now
  end
end

function M.jump(dir)
  local buf = vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1] - 1, pos[2]
  local list = marks.list(buf)
  local target
  if dir == 'f' then
    for _, e in ipairs(list) do
      if e.row > row or (e.row == row and e.col > col) then
        target = e
        break
      end
    end
  else
    for i = #list, 1, -1 do
      local e = list[i]
      if e.row < row or (e.row == row and e.col < col) then
        target = e
        break
      end
    end
  end
  if not target then
    ui.message('no ' .. (dir == 'f' and 'further' or 'earlier') .. ' suggestions')
    return
  end
  vim.api.nvim_win_set_cursor(0, { target.row + 1, target.col })
end

--- CursorHold / BufWritePost: check if enabled, prose, and changed.
function M.auto(buf)
  if not config.auto() or not valid(buf) then
    return
  end
  if not config.is_prose(vim.bo[buf].filetype) or not vim.bo[buf].modifiable then
    return
  end
  if ticks[buf] == changedtick(buf) then
    return
  end
  if running(buf) then
    return -- one call at a time; the next pause picks up later changes
  end
  M.run(buf)
end

--- CursorHold: pop up the suggestion under the cursor.
function M.hover()
  if not config.hover() then
    return
  end
  local buf = vim.api.nvim_get_current_buf()
  if not config.is_prose(vim.bo[buf].filetype) or not marks.has_findings(buf) then
    return
  end
  local mode = vim.api.nvim_get_mode().mode
  if mode:sub(1, 1) ~= 'n' then
    return
  end
  local f = at_cursor()
  if not f or ui.is_open(f.id) or ui.other_float_open() then
    return
  end
  M.show()
end

--- TextChanged / InsertLeave: drop findings whose text was edited away and
--- republish diagnostics at the positions the extmarks have moved to.
function M.resync(buf)
  if valid(buf) and marks.has_findings(buf) then
    marks.sync(buf)
  end
end

--- Set (or with nil/'' clear) the instructions for `buf` only, then recheck:
--- the current underlines came from the old prompt.
function M.set_instructions(buf, text)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if not valid(buf) then
    return
  end
  if type(text) == 'table' then
    text = table.concat(text, '\n')
  end
  text = vim.trim(text or '')
  if text == config.buf_instructions(buf) then
    return
  end
  vim.b[buf].proof_instructions = text ~= '' and text or nil
  -- Any check in flight used the old prompt, and the unchanged-buffer skip
  -- must not stop the recheck.
  cancel(buf)
  ticks[buf] = nil
  local what = text ~= '' and 'instructions set for this buffer' or 'instructions cleared for this buffer'
  if config.auto() and config.is_prose(vim.bo[buf].filetype) then
    ui.message(what .. '; rechecking')
    M.run(buf)
  else
    ui.message(what .. '; run :Proof to recheck')
  end
end

function M.edit_instructions(buf)
  require('proof.instructions').open(buf)
end

function M.toggle_auto()
  vim.g.proof_auto = not config.auto()
  ui.message('automatic checking ' .. (vim.g.proof_auto and 'on' or 'off'))
end

function M.setup_buffer(buf)
  if config.no_maps() or not valid(buf) then
    return
  end
  local function map(lhs, rhs, desc)
    vim.keymap.set('n', lhs, rhs, { buffer = buf, silent = true, desc = 'proof: ' .. desc })
  end
  map(']g', function() M.jump('f') end, 'next suggestion')
  map('[g', function() M.jump('b') end, 'previous suggestion')
  map('gh', M.show, 'show suggestion')
  map('gy', M.fix, 'accept suggestion')
end

--- Block until the current buffer's check has finished. Returns true if it
--- completed successfully (b:proof_done is set). For headless testing.
function M.wait(timeout_ms)
  local buf = vim.api.nvim_get_current_buf()
  vim.wait(timeout_ms or 60000, function()
    return vim.b[buf].proof_done ~= nil or not running(buf)
  end, 100)
  return vim.b[buf].proof_done ~= nil
end

--- Define ProofError: g:proof_highlight (a :highlight argument string, or a
--- table for nvim_set_hl) or the default orange undercurl.
--- Optional: set options from a table instead of g: variables. Each key is
--- a g:proof_* name without the prefix, e.g. { model = 'haiku',
--- instructions = 'Use British spelling.' }. lazy.nvim calls this with the
--- spec's `opts`. Options keep being read from g: at check time, so this
--- just writes them there.
function M.setup(opts)
  opts = opts or {}
  if type(opts) ~= 'table' then
    ui.message('setup() expects a table', 'ErrorMsg')
    return
  end
  local known = { highlight = true }
  for k in pairs(config.defaults) do
    known[k:gsub('^proof_', '')] = true
  end
  local unknown = {}
  for k, v in pairs(opts) do
    if known[k] then
      vim.g['proof_' .. k] = v
    else
      table.insert(unknown, tostring(k))
    end
  end
  if #unknown > 0 then
    table.sort(unknown)
    ui.message('unknown setup() option(s): ' .. table.concat(unknown, ', '), 'WarningMsg')
  end
  if opts.highlight ~= nil then
    M.set_highlight()
  end
end

function M.set_highlight()
  local spec = vim.g.proof_highlight
  if type(spec) == 'table' then
    local ok, err = pcall(vim.api.nvim_set_hl, 0, 'ProofError', spec)
    if ok then
      return
    end
    ui.message('bad g:proof_highlight: ' .. tostring(err), 'ErrorMsg')
  elseif type(spec) == 'string' and spec ~= '' then
    -- Neovim's :highlight rejects ctermul= (Vim only); drop it.
    local args = spec:gsub('%f[%w]ctermul=%S+', ''):gsub('%s+', ' ')
    local ok, err = pcall(vim.cmd, 'highlight ProofError ' .. args)
    if ok then
      return
    end
    ui.message('bad g:proof_highlight: ' .. tostring(err), 'ErrorMsg')
  end
  vim.api.nvim_set_hl(0, 'ProofError', {
    default = true,
    undercurl = true,
    sp = '#ffaf00',
    cterm = { undercurl = true },
  })
end

return M
