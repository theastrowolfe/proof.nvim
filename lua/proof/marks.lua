-- proof.marks: locate findings in the buffer, track them with extmarks and
-- publish them as diagnostics.
--
-- Each finding is an extmark in the `proof` namespace that spans its
-- `original` text and draws the ProofError highlight. Extmarks move with
-- edits, so after a fix (or any other edit) the remaining findings on the
-- line are still at the right columns. The same namespace carries the
-- diagnostics, which are republished from the extmark positions whenever
-- they change, so vim.diagnostic.get(), :lua vim.diagnostic.setqflist() and
-- statuslines always see current positions.

local M = {}

M.ns = vim.api.nvim_create_namespace('proof')

-- Same priority as diagnostic underlines (vim.hl is 0.11+, vim.highlight 0.10).
local PRIORITY = ((vim.hl or vim.highlight).priorities or {}).diagnostics or 150

-- Our extmarks draw the underline (they track edits exactly and use the
-- ProofError group). Turn off the built-in handlers for this namespace so a
-- user's global vim.diagnostic.config() does not add a second underline,
-- signs or virtual text.
vim.diagnostic.config({
  underline = false,
  virtual_text = false,
  virtual_lines = false,
  signs = false,
  update_in_insert = false,
}, M.ns)

-- Per-buffer state: findings[extmark_id] = {original, replacement, reason}.
local findings = {}

function M.findings(buf)
  return findings[buf] or {}
end

function M.has_findings(buf)
  return next(findings[buf] or {}) ~= nil
end

local function forget(buf, id)
  if findings[buf] then
    findings[buf][id] = nil
  end
  pcall(vim.api.nvim_buf_del_extmark, buf, M.ns, id)
end

--- The current text under an extmark, or nil if the range is invalid.
local function text_at(buf, row, col, end_row, end_col)
  local ok, lines = pcall(vim.api.nvim_buf_get_text, buf, row, col, end_row, end_col, {})
  if not ok then
    return nil
  end
  return table.concat(lines, '\n')
end

--- All live findings, sorted by position. Each entry carries the extmark id,
--- its 0-indexed range and the finding fields. Findings whose text has been
--- edited away (no longer equal to `original`) are dropped.
function M.list(buf)
  local store = findings[buf]
  if not store or not vim.api.nvim_buf_is_valid(buf) then
    return {}
  end
  local out = {}
  local marks = vim.api.nvim_buf_get_extmarks(buf, M.ns, 0, -1, { details = true })
  for _, m in ipairs(marks) do
    local id, row, col, d = m[1], m[2], m[3], m[4]
    local f = store[id]
    local end_row, end_col = d.end_row or row, d.end_col or col
    if not f then
      pcall(vim.api.nvim_buf_del_extmark, buf, M.ns, id)
    elseif d.invalid or text_at(buf, row, col, end_row, end_col) ~= f.original then
      forget(buf, id)
    else
      table.insert(out, {
        id = id,
        row = row, col = col, end_row = end_row, end_col = end_col,
        original = f.original, replacement = f.replacement, reason = f.reason,
      })
    end
  end
  -- Drop store entries whose extmark disappeared.
  local live = {}
  for _, e in ipairs(out) do
    live[e.id] = true
  end
  for id in pairs(store) do
    if not live[id] then
      store[id] = nil
    end
  end
  return out
end

--- Republish diagnostics from the current extmark positions.
function M.sync(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local diags = {}
  for _, e in ipairs(M.list(buf)) do
    local msg = e.reason ~= '' and e.reason or 'suggestion'
    table.insert(diags, {
      lnum = e.row,
      col = e.col,
      end_lnum = e.end_row,
      end_col = e.end_col,
      severity = vim.diagnostic.severity.HINT,
      source = 'proof',
      message = msg .. ' (fix: ' .. e.replacement .. ')',
      user_data = { proof_id = e.id, original = e.original, replacement = e.replacement, reason = e.reason },
    })
  end
  vim.diagnostic.set(M.ns, buf, diags)
end

function M.clear(buf)
  findings[buf] = nil
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
    vim.diagnostic.reset(M.ns, buf)
  end
end

--- Forget a buffer entirely (BufWipeout).
function M.detach(buf)
  findings[buf] = nil
end

--- Replace all findings in `buf` with `items`. Each `original` is located by
--- a plain substring search of the buffer text; model line numbers are never
--- used. Repeated identical spans claim successive occurrences. Returns the
--- number of findings placed.
function M.mark(buf, items)
  M.clear(buf)
  local store = {}
  findings[buf] = store
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local claimed = {}
  local count = 0
  for _, f in ipairs(items) do
    local original = f.original
    if original ~= '' and not original:find('\n', 1, true) then
      local placed = false
      for i, line in ipairs(lines) do
        local start = 1
        while true do
          local s = line:find(original, start, true)
          if not s then
            break
          end
          local key = i .. ':' .. s .. ':' .. #original
          if not claimed[key] then
            claimed[key] = true
            local row, col = i - 1, s - 1
            local id = vim.api.nvim_buf_set_extmark(buf, M.ns, row, col, {
              end_row = row,
              end_col = col + #original,
              hl_group = 'ProofError',
              priority = PRIORITY,
              invalidate = true,
              undo_restore = false,
            })
            store[id] = { original = original, replacement = f.replacement, reason = f.reason }
            count = count + 1
            placed = true
            break
          end
          start = s + 1
        end
        if placed then
          break
        end
      end
    end
  end
  M.sync(buf)
  return count
end

--- The finding under (row, col) (0-indexed), or nil.
function M.at(buf, row, col)
  for _, e in ipairs(M.list(buf)) do
    local after_start = row > e.row or (row == e.row and col >= e.col)
    local before_end = row < e.end_row or (row == e.end_row and col < e.end_col)
    if after_start and before_end then
      return e
    end
  end
  return nil
end

--- Remove one finding (after it has been applied).
function M.remove(buf, id)
  forget(buf, id)
end

return M
