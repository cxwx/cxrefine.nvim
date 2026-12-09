-- 建议状态机: 定位/画 extmark/应用/驳回/导航
-- 定位策略: 按 original 逐字 byte find, 顺序游标 + 环回去重 (拒绝重叠区间)
-- 位置用 extmark 跟随编辑; apply 前读回校验, 不匹配视为 stale
local llm = require("cxrefine.llm")

local M = {}

local NS, ACTIVE_NS -- 延迟创建, 见 ns()

local function ns()
  if not NS then
    NS = vim.api.nvim_create_namespace("cxrefine")
    ACTIVE_NS = vim.api.nvim_create_namespace("cxrefine.active")
  end
  return NS
end

local by_buf = {} -- bufnr → state; 强引用! 弱表会被 GC 偷走 (踩过), 清理由 BufWipeout 负责
local next_id = 0

local function get_state(bufnr)
  return by_buf[bufnr]
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "cxRefine" })
end

-- ---------- byte offset ↔ (row,col) ----------

local function line_offsets(lines)
  local offs, total = {}, 0
  for i = 0, #lines - 1 do
    offs[i] = total
    total = total + #lines[i + 1] + 1
  end
  return offs
end

local function offset_to_pos(offs, nlines, byte)
  local row = 0
  for i = 0, nlines - 1 do
    if offs[i] <= byte then
      row = i
    else
      break
    end
  end
  return row, byte - offs[row]
end

local function full_text(lines)
  return table.concat(lines, "\n")
end

-- ---------- 定位 ----------

-- text 是发给 LLM 的文本, base 是它在缓冲全文里的起始 byte (0-based)
local function locate(state, text, base)
  local lines = vim.api.nvim_buf_get_lines(state.bufnr, 0, -1, true)
  local offs = line_offsets(lines)
  local found, skipped = {}, 0
  local used = {} -- 已占用区间 {s,e}
  local cursor = 1 -- 1-based 搜索游标 (相对 text)

  local function overlaps(s, e)
    for _, r in ipairs(used) do
      if s < r[2] and e > r[1] then
        return true
      end
    end
    return false
  end

  for _, s in ipairs(state.pending) do
    if s.original == s.replacement then
      skipped = skipped + 1 -- no-op 建议
    else
      local from = cursor
      local at = text:find(s.original, from, true)
      if not at then
        at = text:find(s.original, 1, true) -- 环回
      end
      if at then
        local bs, be = base + at - 1, base + at - 1 + #s.original -- 绝对 byte, 0/1-based 混算: bs 0-based
        if not overlaps(bs, be) then
          local srow, scol = offset_to_pos(offs, #lines, bs)
          local erow, ecol = offset_to_pos(offs, #lines, be)
          next_id = next_id + 1
          found[#found + 1] = {
            id = next_id,
            original = s.original,
            replacement = s.replacement,
            message = s.message,
            kind = s.kind,
            row = srow,
            col = scol,
            end_row = erow,
            end_col = ecol,
          }
          used[#used + 1] = { bs, be }
          if at >= cursor then
            cursor = at + #s.original
          end
        else
          skipped = skipped + 1
        end
      else
        skipped = skipped + 1
      end
    end
  end
  state.suggestions = found
  return skipped
end

-- ---------- 绘制 ----------

local function hl_group(kind)
  return kind == "fluency" and "CxRefineFluency" or "CxRefineGrammar"
end

local function draw(state)
  vim.api.nvim_buf_clear_namespace(state.bufnr, ns(), 0, -1)
  for _, s in ipairs(state.suggestions) do
    s.mark = vim.api.nvim_buf_set_extmark(state.bufnr, ns(), s.row, s.col, {
      end_row = s.end_row,
      end_col = s.end_col,
      hl_group = hl_group(s.kind),
      priority = 120,
      right_gravity = false,
      end_right_gravity = true,
      strict = true,
    })
  end
end

-- ---------- 读回 / 操作 ----------

-- 返回 srow, scol, erow, ecol; extmark 没了返回 nil
local function read_range(state, s)
  local ok, pos = pcall(vim.api.nvim_buf_get_extmark_by_id, state.bufnr, ns(), s.mark, { details = true })
  if not ok or type(pos) ~= "table" or not pos[1] or not pos[3] then
    return nil
  end
  return { srow = pos[1], scol = pos[2], erow = pos[3].end_row, ecol = pos[3].end_col }
end

local function remove_entry(state, id)
  for i, s in ipairs(state.suggestions) do
    if s.id == id then
      table.remove(state.suggestions, i)
      break
    end
  end
end

-- 应用: 读回校验 → 替换; 成功 true
function M.apply(bufnr, s)
  local state = get_state(bufnr)
  if not state or not s then
    return false
  end
  local rr = read_range(state, s)
  if not rr then
    remove_entry(state, s.id)
    return false
  end
  local srow, scol, erow, ecol = rr.srow, rr.scol, rr.erow, rr.ecol
  local ok, cur = pcall(vim.api.nvim_buf_get_text, bufnr, srow, scol, erow, ecol, {})
  if not ok or table.concat(cur, "\n") ~= s.original then
    pcall(vim.api.nvim_buf_del_extmark, bufnr, ns(), s.mark)
    remove_entry(state, s.id)
    notify("stale: text changed, suggestion dropped — re-run :CxRefineCheck", vim.log.levels.WARN)
    return false
  end
  vim.api.nvim_buf_set_text(bufnr, srow, scol, erow, ecol, vim.split(s.replacement, "\n", { plain = true }))
  -- 重力标志会让残留 extmark 罩住新文本, 必须显式删 (踩过: apply 后高亮不消失)
  pcall(vim.api.nvim_buf_del_extmark, bufnr, ns(), s.mark)
  remove_entry(state, s.id)
  return true
end

function M.dismiss(bufnr, s)
  local state = get_state(bufnr)
  if not state or not s then
    return false
  end
  pcall(vim.api.nvim_buf_del_extmark, bufnr, ns(), s.mark)
  remove_entry(state, s.id)
  return true
end

function M.apply_all(bufnr)
  local state = get_state(bufnr)
  if not state then
    return 0
  end
  local done = 0
  for _, s in ipairs(vim.deepcopy(state.suggestions)) do
    if M.apply(bufnr, s) then
      done = done + 1
    end
  end
  return done
end

function M.dismiss_all(bufnr)
  local state = get_state(bufnr)
  if not state then
    return 0
  end
  local n = #state.suggestions
  for _, s in ipairs(vim.deepcopy(state.suggestions)) do
    M.dismiss(bufnr, s)
  end
  return n
end

-- 按 (row,col) 排序的副本
function M.ordered(bufnr)
  local state = get_state(bufnr)
  if not state then
    return {}
  end
  local list = vim.deepcopy(state.suggestions)
  table.sort(list, function(a, b)
    if a.row ~= b.row then
      return a.row < b.row
    end
    return a.col < b.col
  end)
  return list
end

-- (row,col) 0-based 命中
function M.find_at(bufnr, row, col)
  local state = get_state(bufnr)
  if not state then
    return nil
  end
  for _, s in ipairs(state.suggestions) do
    if (s.row < row or (s.row == row and s.col <= col)) and (s.end_row > row or (s.end_row == row and s.end_col > col)) then
      return s
    end
  end
  return nil
end

function M.by_id(bufnr, id)
  local state = get_state(bufnr)
  if not state then
    return nil
  end
  for _, s in ipairs(state.suggestions) do
    if s.id == id then
      return s
    end
  end
end

-- 从光标所在 suggestion 出发走 delta 步 (±1, 环回), 返回目标 suggestion
function M.navigate(bufnr, delta)
  local list = M.ordered(bufnr)
  if #list == 0 then
    return nil
  end
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local cur_idx
  for i, s in ipairs(list) do
    if (s.row < row or (s.row == row and s.col <= col)) and (s.end_row > row or (s.end_row == row and s.end_col > col)) then
      cur_idx = i
      break
    end
  end
  if not cur_idx then
    if delta > 0 then
      cur_idx = 0 -- 取第一个 >= cursor 的
      for i, s in ipairs(list) do
        if s.row > row or (s.row == row and s.col >= col) then
          cur_idx = i - 1
          break
        end
      end
      cur_idx = cur_idx or #list
    else
      cur_idx = #list + 1
      for i = #list, 1, -1 do
        local s = list[i]
        if s.row < row or (s.row == row and s.col <= col) then
          cur_idx = i + 1
          break
        end
      end
    end
  end
  return list[((cur_idx - 1 + delta) % #list) + 1]
end

-- ---------- 检查流程 ----------

local function clear_all_extmarks(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, ns(), 0, -1)
    vim.api.nvim_buf_clear_namespace(bufnr, ACTIVE_NS, 0, -1)
  end
end

-- 取消检查 (job kill + generation 失效)
function M.cancel(bufnr)
  local state = get_state(bufnr)
  if not state then
    return
  end
  if state.job then
    llm.cancel_all()
    state.job = nil
  end
  state.gen = state.gen + 1
  state.status = "idle"
end

-- 清空: 取消 + 删 extmark + 关卡片
function M.clear(bufnr)
  M.cancel(bufnr)
  local state = get_state(bufnr)
  if state then
    clear_all_extmarks(bufnr)
    state.suggestions = {}
    state.status = "idle"
  end
  local card = require("cxrefine.card")
  card.close_for(bufnr)
  card.refresh_mouse()
end

function M.cancel_and_keep(bufnr)
  local state = get_state(bufnr)
  if state and state.job then
    llm.cancel_all()
    state.job = nil
    state.gen = state.gen + 1
    state.status = "idle"
  end
end

-- text 已取好 (整缓冲或选择), base 是其在缓冲全文中的 byte 起点
function M.check(bufnr, text, base)
  local card = require("cxrefine.card")
  M.cancel_and_keep(bufnr)
  local state = by_buf[bufnr]
  if not state then
    state = { bufnr = bufnr, suggestions = {}, status = "idle", gen = 0 }
    by_buf[bufnr] = state
  end
  clear_all_extmarks(bufnr)
  state.suggestions = {}
  card.close_for(bufnr)

  state.gen = state.gen + 1
  local gen = state.gen
  state.status = "checking"
  -- 首按无反馈的错觉: 检查是异步的, 这里不发提示用户会以为没生效, 再按一次把首个请求 kill 掉
  notify(("checking %d bytes …"):format(#text))

  state.job = llm.check(text, function(list, skipped, err)
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    state.job = nil
    local live = get_state(bufnr)
    if not live or live.gen ~= gen then
      return -- 已被新检查/取消作废
    end
    if err then
      live.status = "idle"
      notify("check failed: " .. err, vim.log.levels.ERROR)
      return
    end
    live.pending = list
    skipped = skipped + locate(live, text, base or 0)
    draw(live)
    live.status = "done"
    card.refresh_mouse()
    if #live.suggestions == 0 then
      notify("no issues found" .. (skipped > 0 and (" (" .. skipped .. " unusable)") or ""))
    else
      notify(("%d suggestion%s%s"):format(#live.suggestions, #live.suggestions > 1 and "s" or "",
        skipped > 0 and (", " .. skipped .. " skipped") or ""))
    end
  end)

  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = bufnr,
    once = true,
    callback = function()
      by_buf[bufnr] = nil
      llm.cancel_all()
    end,
  })
end

-- ---------- 导航开卡片 ----------

local function win_showing(bufnr)
  if vim.api.nvim_get_current_buf() == bufnr then
    return vim.api.nvim_get_current_win()
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w) == bufnr then
      return w
    end
  end
end

-- 走 delta 步 → 移光标 → 开卡片 (card n/p 键与 :CxRefineNext/Prev 共用)
function M.open_near(bufnr, delta)
  local s = M.navigate(bufnr, delta)
  if not s then
    notify("no suggestions", vim.log.levels.WARN)
    return
  end
  local card = require("cxrefine.card")
  card.close_for(bufnr)
  local win = win_showing(bufnr)
  if not win then
    return
  end
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_cursor(win, { s.row + 1, s.col })
  card.open(bufnr, s, true)
end

-- ---------- 查询 ----------

function M.get(bufnr)
  return get_state(bufnr)
end

function M.count(bufnr)
  local state = get_state(bufnr)
  return state and #state.suggestions or 0
end

function M.is_checking(bufnr)
  local state = get_state(bufnr)
  return state ~= nil and state.status == "checking"
end

-- 给 card 用: 读回 range (card 不直接 require state, 避免环; 经由本模块方法)
M.read_range = function(bufnr, s)
  local state = get_state(bufnr)
  if not state then
    return nil
  end
  return read_range(state, s)
end

function M.hl_group(hl_kind)
  return hl_group(hl_kind)
end

-- card.refresh_mouse 用: 有建议的缓冲快照
function M.states_for_mouse()
  local out = {}
  for bufnr, _ in pairs(by_buf) do
    out[bufnr] = true
  end
  return out
end

function M.active_ns()
  ns()
  return ACTIVE_NS
end

function M.main_ns()
  return ns()
end

return M
