-- proof.instructions: a popup editor for b:proof_instructions, the extra
-- prompt text for one buffer. It is sent after g:proof_instructions, so it
-- wins where the two conflict. Nothing is persisted: it lives as long as the
-- buffer does.
--
--   :w      save (the popup stays open)
--   <CR>    save and close (normal mode)
--   q/<Esc> close (normal mode); unsaved edits prompt Save/Discard/Cancel

local config = require('proof.config')

local M = {}

local ns = vim.api.nvim_create_namespace('proof_instructions')

-- popups[src buf] = { win = popup window, buf = popup buffer }
local popups = {}

local function is_open(p)
  return p and vim.api.nvim_win_is_valid(p.win)
end

--- Greedy word wrap of `text` (which may contain newlines) to `width` cells.
local function wrap(text, width)
  local out = {}
  for _, para in ipairs(vim.split(text, '\n', { plain = true })) do
    local line = ''
    for word in para:gmatch('%S+') do
      if line == '' then
        line = word
      elseif vim.fn.strdisplaywidth(line .. ' ' .. word) <= width then
        line = line .. ' ' .. word
      else
        table.insert(out, line)
        line = word
      end
    end
    table.insert(out, line)
  end
  return out
end

--- Read-only header lines shown above the editable text.
local function header(width)
  local global = config.instructions()
  local lines = {}
  if global == '' then
    table.insert(lines, { { 'No global instructions. Your text is added after proof\'s own prompt.', 'Comment' } })
  else
    table.insert(lines, { { 'Global instructions (read-only). Your text is added after these:', 'Comment' } })
    for _, l in ipairs(wrap(global, width - 2)) do
      table.insert(lines, { { '  ' .. l, 'Comment' } })
    end
  end
  table.insert(lines, { { string.rep('─', width), 'FloatBorder' } })
  return lines
end

local function close(src)
  local p = popups[src]
  popups[src] = nil
  if p and vim.api.nvim_win_is_valid(p.win) then
    pcall(vim.api.nvim_win_close, p.win, true)
  end
  if p and vim.api.nvim_buf_is_valid(p.buf) then
    pcall(vim.api.nvim_buf_delete, p.buf, { force = true })
  end
end

local function save(src, buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  vim.bo[buf].modified = false
  require('proof').set_instructions(src, lines)
end

--- Close the popup, first asking what to do with unsaved edits. Returns
--- false if the user chose Cancel (the popup is left open).
local function confirm_close(src, buf)
  if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].modified then
    local choice = vim.fn.confirm('proof: save changes to the instructions?', '&Save\n&Discard\n&Cancel', 1)
    if choice == 1 then
      save(src, buf)
    elseif choice ~= 2 then
      return false -- Cancel, or <Esc> at the prompt
    end
  end
  close(src)
  return true
end

--- Open the editor for `src` (0 or nil: the current buffer), or focus it if
--- it is already open.
function M.open(src)
  src = (src == nil or src == 0) and vim.api.nvim_get_current_buf() or src
  if is_open(popups[src]) then
    vim.api.nvim_set_current_win(popups[src].win)
    return
  end
  close(src)

  local width = math.max(20, math.min(80, vim.o.columns - 4))
  local virt = header(width)
  local current = config.buf_instructions(src)
  local lines = current ~= '' and vim.split(current, '\n', { plain = true }) or { '' }
  local height = math.max(1, math.min(vim.o.lines - 6, #virt + math.max(6, #lines + 1)))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = 'acwrite' -- :w runs our BufWriteCmd
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  pcall(vim.api.nvim_buf_set_name, buf, 'proof://instructions/' .. src)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = false
  -- Not 'markdown': proof must not check its own instructions.
  vim.bo[buf].filetype = 'proofinstructions'
  vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { virt_lines = virt, virt_lines_above = true })

  local name = vim.api.nvim_buf_get_name(src)
  name = name ~= '' and vim.fn.fnamemodify(name, ':t') or ('buffer ' .. src)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1),
    col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal',
    border = 'rounded',
    title = ' proof: instructions for ' .. name .. ' ',
    title_pos = 'center',
    footer = ' <CR> save & close · :w save · q close ',
    footer_pos = 'center',
    zindex = 70,
  })
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  -- Virtual lines above line 1 are only drawn as filler at the top.
  vim.api.nvim_win_call(win, function() vim.fn.winrestview({ topline = 1, topfill = #virt }) end)
  popups[src] = { win = win, buf = buf }

  local group = vim.api.nvim_create_augroup('proof_instructions_' .. buf, { clear = true })
  vim.api.nvim_create_autocmd('BufWriteCmd', {
    group = group,
    buffer = buf,
    callback = function() save(src, buf) end,
  })
  -- Leaving the popup closes it, so it never lingers behind other windows.
  -- With unsaved edits the user is asked first; Cancel returns to the popup.
  vim.api.nvim_create_autocmd('WinLeave', {
    group = group,
    buffer = buf,
    callback = function()
      vim.schedule(function()
        local p = popups[src]
        if not p or p.buf ~= buf then
          return -- already closed (q, <CR>, or closed by us)
        end
        if not vim.api.nvim_win_is_valid(p.win) then
          close(src)
          return
        end
        if vim.api.nvim_get_current_win() == p.win then
          return -- came straight back
        end
        if not confirm_close(src, buf) then
          vim.api.nvim_set_current_win(p.win)
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd('BufWipeout', {
    group = group,
    buffer = buf,
    callback = function()
      if popups[src] and popups[src].buf == buf then
        popups[src] = nil
      end
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
  })

  local function map(lhs, rhs)
    vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, silent = true })
  end
  map('<CR>', function()
    save(src, buf)
    close(src)
  end)
  map('q', function() confirm_close(src, buf) end)
  map('<Esc>', function() confirm_close(src, buf) end)

  if current == '' then
    vim.cmd('startinsert')
  end
end

return M
