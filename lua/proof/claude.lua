-- proof.claude: run `claude -p` asynchronously and parse its reply.

local config = require('proof.config')

local M = {}

--- The command line, matching the Vim plugin. `buf` selects the buffer whose
--- b:proof_instructions go into the system prompt.
function M.command(buf)
  return {
    'claude', '-p', '--no-session-persistence', '--tools', '',
    '--model', config.model(), '--effort', config.effort(),
    '--output-format', 'text', '--system-prompt', config.prompt(buf),
  }
end

--- Start a check of `text` from buffer `buf`. `on_done(code, stdout, stderr)` is called on the main loop
--- (not in a fast context). Returns the vim.SystemObj, or nil and an error
--- message if the process could not be started (e.g. claude not on $PATH).
function M.start(buf, text, on_done)
  local ok, obj = pcall(vim.system, M.command(buf), { stdin = text, text = true }, function(res)
    vim.schedule(function()
      on_done(res.code, res.stdout or '', res.stderr or '', res.signal)
    end)
  end)
  if not ok then
    return nil, tostring(obj)
  end
  return obj
end

local function as_string(v)
  local t = type(v)
  if t == 'string' then
    return v
  elseif t == 'number' or t == 'boolean' then
    return tostring(v)
  end
  return '' -- nil, vim.NIL, tables
end

local function decode(s)
  if not s or s == '' then
    return nil
  end
  local ok, val = pcall(vim.json.decode, s, { luanil = { object = true, array = true } })
  if ok and type(val) == 'table' then
    return val
  end
  return nil
end

--- Parse the reply into a list of {original, replacement, reason} tables.
--- Tolerates a code fence or prose around the array. Returns nil and a
--- message if no JSON array can be found.
function M.parse(out)
  out = out or ''
  -- Greedy: from the first '[' to the last ']', like the Vim plugin's
  -- matchstr(out, '\[\_.*\]'). Lua's '.' matches newlines.
  local candidates = { out:match('%[.*%]') }
  -- Fallback: the contents of a ``` fence, in case prose around it has brackets.
  local fenced = out:match('```%w*%s*\n(.-)\n%s*```')
  if fenced then
    table.insert(candidates, fenced:match('%[.*%]'))
  end

  local list
  for _, c in ipairs(candidates) do
    list = decode(c)
    if list then
      break
    end
  end
  if not list then
    return nil, 'unparseable reply: ' .. out:sub(1, 120)
  end
  if not vim.islist(list) then
    return nil, 'unexpected reply: ' .. out:sub(1, 120)
  end

  local items = {}
  for _, f in ipairs(list) do
    if type(f) == 'table' then
      table.insert(items, {
        original = as_string(f.original),
        replacement = as_string(f.replacement),
        reason = as_string(f.reason),
      })
    end
  end
  return items
end

return M
