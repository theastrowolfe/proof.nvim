-- proof.config: g: variables, their defaults, and the system prompt.
--
-- Options are read from g: every time they are needed, so changing one at
-- runtime (or toggling with :ProofAuto) takes effect on the next check.

local M = {}

M.defaults = {
  proof_model = 'sonnet',
  proof_effort = 'low',
  proof_auto = true,
  proof_filetypes = { 'markdown', 'text', 'tex', 'plaintex', 'mail', 'gitcommit', 'rst', 'asciidoc' },
  proof_max_bytes = 40000,
  proof_no_maps = false,
  proof_hover = true,
  proof_instructions = '',
}

M.system_prompt = table.concat({
  'You are a copy editor reviewing a document written in Markdown.',
  'Find problems of spelling, grammar, punctuation, repeated words and awkward phrasing.',
  'Respond with ONLY a JSON array and nothing else: no prose, no code fence.',
  'Each element is an object with three string fields:',
  '  "original":    the exact faulty text, copied verbatim from the document, character for character, kept within one line and short (the smallest span that contains the problem, usually 1 to 8 words)',
  '  "replacement": the corrected text that should replace "original"',
  '  "reason":      a short explanation, under 12 words',
  'Do not flag Markdown syntax, code, URLs, file names or proper nouns.',
  'Do not rewrite for style when the text is already correct.',
  'Return [] if there is nothing to fix.',
}, '\n')

--- Fill in any g: variable the user has not set, as the Vim plugin does.
function M.init()
  for k, v in pairs(M.defaults) do
    if vim.g[k] == nil then
      vim.g[k] = v
    end
  end
end

--- Vim truthiness: v:true, true and non-zero numbers are true.
local function truthy(v)
  if type(v) == 'number' then
    return v ~= 0
  end
  if type(v) == 'string' then
    return v ~= '' and v ~= '0'
  end
  return v == true
end
M.truthy = truthy

local function get(name)
  local v = vim.g[name]
  if v == nil then
    v = M.defaults[name]
  end
  return v
end

function M.model() return tostring(get('proof_model')) end
function M.effort() return tostring(get('proof_effort')) end
function M.auto() return truthy(get('proof_auto')) end
function M.no_maps() return truthy(get('proof_no_maps')) end
function M.hover() return truthy(get('proof_hover')) end

local function as_text(v)
  if type(v) == 'table' then
    v = table.concat(vim.tbl_map(tostring, v), '\n')
  end
  return vim.trim(type(v) == 'string' and v or '')
end

--- g:proof_instructions as one string: a list is joined with newlines.
function M.instructions()
  return as_text(get('proof_instructions'))
end

--- b:proof_instructions of `buf` as one string ('' if unset).
function M.buf_instructions(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return ''
  end
  return as_text(vim.b[buf].proof_instructions)
end

--- The system prompt sent to Claude for `buf`: the built-in prompt, then the
--- global instructions, then the buffer's own instructions, then a closing
--- reminder of the reply format so the user's text cannot accidentally break
--- the JSON contract. Later sections win where they conflict.
function M.prompt(buf)
  local global, local_ = M.instructions(), M.buf_instructions(buf)
  if global == '' and local_ == '' then
    return M.system_prompt
  end
  local parts = { M.system_prompt }
  if global ~= '' then
    vim.list_extend(parts, {
      '',
      'Additional instructions from the writer. Follow them where they conflict with the guidance above:',
      global,
    })
  end
  if local_ ~= '' then
    vim.list_extend(parts, {
      '',
      'Instructions for this document only. Follow them where they conflict with anything above:',
      local_,
    })
  end
  vim.list_extend(parts, {
    '',
    'Whatever these instructions say, still respond with ONLY the JSON array described above.',
  })
  return table.concat(parts, '\n')
end

function M.max_bytes()
  return tonumber(get('proof_max_bytes')) or M.defaults.proof_max_bytes
end

function M.filetypes()
  local fts = get('proof_filetypes')
  if type(fts) == 'string' then
    fts = vim.split(fts, ',', { trimempty = true })
  end
  return type(fts) == 'table' and fts or M.defaults.proof_filetypes
end

--- True if `ft` (or any part of a dotted filetype such as
--- "markdown.pandoc") is one of g:proof_filetypes.
function M.is_prose(ft)
  if not ft or ft == '' then
    return false
  end
  local wanted = {}
  for _, f in ipairs(M.filetypes()) do
    wanted[f] = true
  end
  if wanted[ft] then
    return true
  end
  for part in ft:gmatch('[^.]+') do
    if wanted[part] then
      return true
    end
  end
  return false
end

return M
