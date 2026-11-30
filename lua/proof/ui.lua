-- proof.ui: the suggestion float and messages.

local M = {}

function M.message(msg, hl)
  vim.api.nvim_echo({ { 'proof: ' .. msg, hl or 'None' } }, true, {})
end

local float = { win = nil, buf = nil, augroup = nil, key = nil }

function M.close()
  if float.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, float.augroup)
    float.augroup = nil
  end
  if float.win and vim.api.nvim_win_is_valid(float.win) then
    pcall(vim.api.nvim_win_close, float.win, true)
  end
  if float.buf and vim.api.nvim_buf_is_valid(float.buf) then
    pcall(vim.api.nvim_buf_delete, float.buf, { force = true })
  end
  float.win, float.buf, float.key = nil, nil, nil
end

--- True if our float is open for the finding identified by `key`.
function M.is_open(key)
  return float.win ~= nil and vim.api.nvim_win_is_valid(float.win) and (key == nil or float.key == key)
end

--- True if some other plugin's float (an LSP hover or a
--- vim.diagnostic.open_float() window) is showing for the current buffer.
function M.other_float_open()
  local ok, win = pcall(function() return vim.b.lsp_floating_preview end)
  if ok and type(win) == 'number' and vim.api.nvim_win_is_valid(win) and win ~= float.win then
    return true
  end
  return false
end

--- Show `lines` in a float at the cursor. It closes when the cursor moves,
--- on entering insert mode, or on leaving the buffer or window.
function M.show(lines, key)
  M.close()
  local src = vim.api.nvim_get_current_buf()
  local width = 1
  for i, l in ipairs(lines) do
    lines[i] = ' ' .. l:gsub('\n', ' ') .. ' '
    width = math.max(width, vim.fn.strdisplaywidth(lines[i]))
  end
  width = math.min(width, math.max(20, vim.o.columns - 4))

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = 'wipe'

  local ok, win = pcall(vim.api.nvim_open_win, buf, false, {
    relative = 'cursor',
    row = 1,
    col = 0,
    width = width,
    height = #lines,
    style = 'minimal',
    border = 'single',
    focusable = false,
    noautocmd = true,
    zindex = 60,
  })
  if not ok then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    return
  end
  vim.wo[win].wrap = true
  vim.wo[win].winhighlight = 'NormalFloat:Pmenu,Normal:Pmenu,FloatBorder:PmenuSel'
  float.win, float.buf, float.key = win, buf, key

  float.augroup = vim.api.nvim_create_augroup('proof_float', { clear = true })
  vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'InsertEnter', 'BufLeave', 'WinLeave' }, {
    group = float.augroup,
    buffer = src,
    once = true,
    callback = function()
      -- Deferred: closing a window inside these events is not always
      -- allowed. Only close this float, not one opened in the meantime.
      vim.schedule(function()
        if float.win == win then
          M.close()
        end
      end)
    end,
  })
end

return M
