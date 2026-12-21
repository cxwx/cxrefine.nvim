-- 入口: setup / 检查入口(整缓冲/选择/行范围) / 命令动作 / statusline
local config = require("cxrefine.config")
local hl = require("cxrefine.hl")
local state = require("cxrefine.state")

local M = {}

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "cxRefine" })
end

function M.setup(opts)
  config.setup(opts)
  hl.define_all()
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("cxrefine.hl", { clear = true }),
    callback = function()
      hl.define_all()
    end,
  })
end

local function ensure_setup()
  if next(config.options) == nil then
    M.setup({})
  end
end

-- ---------- 文本收集 ----------

-- (row,col) 0-based → 缓冲全文 byte 偏移
local function byte_offset(lines, row, col)
  local off = 0
  for i = 0, row - 1 do
    off = off + #lines[i + 1] + 1
  end
  return off + col
end

local function utf8_char_bytes(s, i)
  local b = s:byte(i)
  if not b then
    return 1
  end
  if b < 128 then
    return 1
  elseif b < 224 then
    return 2
  elseif b < 240 then
    return 3
  end
  return 4
end

-- 可视选择 → text, base_byte; 块选返回 nil
function M.selection_text()
  local bufnr = vim.api.nvim_get_current_buf()
  local mode = vim.fn.visualmode()
  local sp, ep = vim.fn.getpos("'<"), vim.fn.getpos("'>")
  local srow, scol = sp[2] - 1, sp[3] - 1
  local erow = ep[2] - 1
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, true)
  local ecol
  if mode == "V" then
    ecol = #lines[erow + 1]
  elseif mode == "\22" then
    return nil, "blockwise selection not supported; use charwise"
  else
    local line = lines[erow + 1]
    local last_start = ep[3] - 1
    ecol = math.min(#line, last_start + utf8_char_bytes(line, last_start + 1))
  end
  local ok, text_parts = pcall(vim.api.nvim_buf_get_text, bufnr, srow, scol, erow, ecol, {})
  if not ok then
    return nil, "bad selection"
  end
  return table.concat(text_parts, "\n"), byte_offset(lines, srow, scol)
end

local function range_text(bufnr, l1, l2)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, true)
  l1 = math.max(1, l1)
  l2 = math.min(#lines, l2)
  local ecol = #lines[l2]
  local ok, parts = pcall(vim.api.nvim_buf_get_text, bufnr, l1 - 1, 0, l2 - 1, ecol, {})
  if not ok then
    return nil
  end
  return table.concat(parts, "\n"), byte_offset(lines, l1 - 1, 0)
end

-- ---------- 检查入口 ----------

local function run_check(bufnr, text, base)
  state.check(bufnr, text, base)
end

function M.check_buffer()
  ensure_setup()
  local bufnr = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, true)
  local text = table.concat(lines, "\n")
  local maxb = config.get().max_bytes
  if #text > maxb then
    notify(("buffer too large (%d > %d bytes); check a visual selection"):format(#text, maxb), vim.log.levels.WARN)
    return
  end
  run_check(bufnr, text, 0)
end

function M.check_visual()
  ensure_setup()
  if vim.fn.mode():find("^[vV\22]") then
    vim.cmd("normal! \27")
  end
  local bufnr = vim.api.nvim_get_current_buf()
  local text, base = M.selection_text()
  if not text then
    notify(base or "no selection", vim.log.levels.WARN)
    return
  end
  if text == "" then
    notify("empty selection", vim.log.levels.WARN)
    return
  end
  run_check(bufnr, text, base)
end

function M.check_lines(l1, l2)
  ensure_setup()
  local bufnr = vim.api.nvim_get_current_buf()
  local text, base = range_text(bufnr, l1, l2)
  if not text or text == "" then
    notify("empty range", vim.log.levels.WARN)
    return
  end
  run_check(bufnr, text, base)
end

-- ---------- 命令动作 ----------

function M.show()
  ensure_setup()
  local bufnr = vim.api.nvim_get_current_buf()
  local card = require("cxrefine.card")
  if card.is_open() then
    pcall(vim.api.nvim_set_current_win, require("cxrefine.card").win or 0)
    return
  end
  local cur = vim.api.nvim_win_get_cursor(0)
  local s = state.find_at(bufnr, cur[1] - 1, cur[2])
  if not s then
    notify("no suggestion under cursor", vim.log.levels.WARN)
    return
  end
  card.open(bufnr, s, true)
end

function M.next()
  ensure_setup()
  state.open_near(vim.api.nvim_get_current_buf(), 1)
end

function M.prev()
  ensure_setup()
  state.open_near(vim.api.nvim_get_current_buf(), -1)
end

function M.apply()
  ensure_setup()
  local bufnr = vim.api.nvim_get_current_buf()
  local card = require("cxrefine.card")
  local s
  if card.is_open() and card.sugg_id then
    s = state.by_id(bufnr, card.sugg_id)
  end
  if not s then
    local cur = vim.api.nvim_win_get_cursor(0)
    s = state.find_at(bufnr, cur[1] - 1, cur[2])
  end
  if not s then
    notify("no suggestion to apply", vim.log.levels.WARN)
    return
  end
  if state.apply(bufnr, s) then
    card.close_for(bufnr)
  end
end

function M.dismiss()
  ensure_setup()
  local bufnr = vim.api.nvim_get_current_buf()
  local card = require("cxrefine.card")
  local s
  if card.is_open() and card.sugg_id then
    s = state.by_id(bufnr, card.sugg_id)
  end
  if not s then
    local cur = vim.api.nvim_win_get_cursor(0)
    s = state.find_at(bufnr, cur[1] - 1, cur[2])
  end
  if not s then
    notify("no suggestion to dismiss", vim.log.levels.WARN)
    return
  end
  state.dismiss(bufnr, s)
  card.close_for(bufnr)
end

function M.apply_all()
  ensure_setup()
  local n = state.apply_all(vim.api.nvim_get_current_buf())
  notify(("applied %d"):format(n))
end

function M.cancel()
  ensure_setup()
  state.cancel_and_keep(vim.api.nvim_get_current_buf())
  notify("cancelled")
end

function M.clear()
  ensure_setup()
  state.clear(vim.api.nvim_get_current_buf())
end

-- ---------- statusline ----------

-- 空闲无建议 → ""; 检查中 → "cxRefine …"; 完成 → "cxRefine N"
function M.statusline()
  local bufnr = vim.api.nvim_get_current_buf()
  if state.is_checking(bufnr) then
    return "cxRefine …"
  end
  local n = state.count(bufnr)
  if n > 0 then
    return ("cxRefine %d"):format(n)
  end
  return ""
end

return M
