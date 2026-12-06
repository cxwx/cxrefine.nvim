-- 悬浮卡片: refine 风格交互
-- 锚在 suggestion 上方/下方; diff 内联着色; footer 可鼠标点击; 打开即聚焦, a/d/e/n/p/q 直接可用
-- 光标移出 suggestion 自动关闭; 点击下划线打开卡片
local diff = require("cxrefine.diff")
local hl = require("cxrefine.hl")

local M = {
  win = nil,
  buf = nil,
  owner_buf = nil,
  owner_win = nil,
  sugg_id = nil,
  targets = nil,
  feedback = nil,
  aug = nil,
  explain_job = nil,
}

local card_ns -- 卡片内部高亮 ns

local function ns_card()
  if not card_ns then
    card_ns = vim.api.nvim_create_namespace("cxrefine.card")
  end
  return card_ns
end

local state -- lazy: require("cxrefine.state") 放函数里, 避免加载环

local function st()
  state = state or require("cxrefine.state")
  return state
end

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "cxRefine" })
end

local function kind_title(kind)
  return kind == "fluency" and " cxRefine · Fluency " or " cxRefine · Grammar "
end

-- ---------- 内容构建 ----------

-- 返回 lines, highlights({row,start,stop,group}), targets({kind,line,start,stop})
local function card_content(s)
  local lines, highlights, targets = {}, {}, {}
  local function push(l)
    lines[#lines + 1] = l
    return #lines
  end

  if s.message ~= "" then
    for _, l in ipairs(vim.split(s.message, "\n", { plain = true })) do
      push(l)
    end
    push("")
  end

  for _, run in ipairs(diff.runs(s.original, s.replacement)) do
    if run.text ~= "" or run.kind ~= "unchanged" then
      local group = run.kind == "delete" and "CxRefineDel" or run.kind == "insert" and "CxRefineAdd" or nil
      local parts = vim.split(run.text, "\n", { plain = true, trimempty = false })
      for i, part in ipairs(parts) do
        if i > 1 then
          push("")
        elseif #lines == 0 then
          push("")
        end
        local start = #lines[#lines]
        lines[#lines] = lines[#lines] .. part
        if group and part ~= "" then
          highlights[#highlights + 1] = { row = #lines - 1, start = start, stop = #lines[#lines], group = group }
        end
      end
    end
  end

  if M.feedback then
    push("")
    for _, l in ipairs(M.feedback) do
      push(l)
    end
  end

  push("")
  local footer = ""
  local actions = {
    { kind = "apply", key = "a", label = "Apply" },
    { kind = "dismiss", key = "d", label = "Dismiss" },
    { kind = "explain", key = "e", label = "Explain" },
  }
  for _, a in ipairs(actions) do
    local start = #footer
    local text = ("[%s] %s"):format(a.key, a.label)
    footer = footer .. text .. "  "
    targets[#targets + 1] = { kind = a.kind, line = #lines + 1, start = start, stop = start + #text }
    highlights[#highlights + 1] = { row = #lines, start = start, stop = start + 3, group = "CxRefineCardKey" }
  end
  local start = #footer
  targets[#targets + 1] = { kind = "close", line = #lines + 1, start = start, stop = start + 9 }
  highlights[#highlights + 1] = { row = #lines, start = start, stop = start + 3, group = "CxRefineCardKey" }
  push(footer .. "[q] Close")

  return lines, highlights, targets
end

-- ---------- 定位/尺寸 ----------

local function read_range(s)
  local rr = st().read_range(M.owner_buf, s)
  return rr
end

local function window_config(s, lines, content_height)
  local rr = read_range(s)
  if not rr then
    return nil
  end
  local owner = M.owner_win
  if not vim.api.nvim_win_is_valid(owner) then
    return nil
  end
  local owner_pos = vim.api.nvim_win_get_position(owner)
  local owner_w = vim.api.nvim_win_get_width(owner)
  local owner_h = vim.api.nvim_win_get_height(owner)

  -- 首选: 锚到 suggestion 首行(可见时); 不可见退化为相对光标
  local ok, sp = pcall(vim.fn.screenpos, owner, rr.srow + 1, rr.scol + 1)
  local visible = ok and type(sp) == "table" and (sp.row or 0) > 0 and (sp.col or 0) > 0

  local max_w = math.max(1, math.floor(owner_w * 0.8) - 2)
  local max_h = math.max(1, math.floor(owner_h * 0.5) - 2)
  local width = 24
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  width = math.min(width, max_w)
  local height = math.min(content_height or #lines, max_h)

  local cfg
  if visible then
    local anchor_row = sp.row - 1 -- editor 0-based
    local anchor_col = sp.col - 1
    local owner_top = owner_pos[1]
    local owner_bottom = owner_top + owner_h
    local below = owner_bottom - anchor_row - 2
    local above = anchor_row - owner_top - 2
    local place_below = below >= height or (above < height and below >= above)
    local avail = place_below and below or above
    if avail < 1 then
      return nil
    end
    height = math.min(height, avail)
    local col = math.max(owner_pos[2], math.min(anchor_col, owner_pos[2] + owner_w - width - 2))
    cfg = {
      relative = "editor",
      anchor = place_below and "NW" or "SW",
      row = place_below and anchor_row or anchor_row,
      col = col,
      width = width,
      height = height,
    }
  else
    cfg = { relative = "cursor", anchor = "NW", row = 1, col = 0, width = width, height = height }
  end

  cfg.style = "minimal"
  cfg.border = "rounded"
  cfg.title = { { kind_title(s.kind), "CxRefineCardTitle" } }
  cfg.title_pos = "left"
  cfg.focusable = true
  cfg.zindex = 60
  return cfg
end

-- ---------- 渲染 ----------

local function apply_highlights(content)
  vim.api.nvim_buf_clear_namespace(M.buf, ns_card(), 0, -1)
  for _, h in ipairs(content.highlights) do
    vim.api.nvim_buf_set_extmark(M.buf, ns_card(), h.row, h.start, {
      end_col = h.stop,
      hl_group = h.group,
    })
  end
end

function M.render()
  if not M.win or not vim.api.nvim_win_is_valid(M.win) or not M.buf or not vim.api.nvim_buf_is_valid(M.buf) then
    M.close(false)
    return
  end
  local s = st().by_id(M.owner_buf, M.sugg_id)
  if not s then
    M.close(false)
    return
  end
  hl.define_card()
  local lines, highlights, targets = card_content(s)
  vim.bo[M.buf].modifiable = true
  vim.api.nvim_buf_set_lines(M.buf, 0, -1, true, lines)
  apply_highlights({ highlights = highlights })
  vim.bo[M.buf].modifiable = false
  M.targets = targets

  -- 两遍: 先按行数, 再按 wrap 后实际行高
  local cfg = window_config(s, lines)
  if not cfg then
    M.close(false)
    return
  end
  local cur = vim.api.nvim_win_get_config(M.win)
  if cur.width ~= cfg.width then
    vim.api.nvim_win_set_config(M.win, { width = cfg.width })
  end
  local ok, th = pcall(vim.api.nvim_win_text_height, M.win, {})
  if ok and th and th.all then
    cfg = window_config(s, lines, th.all)
    if not cfg then
      M.close(false)
      return
    end
  end
  cur = vim.api.nvim_win_get_config(M.win)
  local dirty = false
  for _, k in ipairs({ "relative", "anchor", "row", "col", "width", "height", "title" }) do
    if cur[k] ~= cfg[k] then
      dirty = true
      break
    end
  end
  if dirty then
    vim.api.nvim_win_set_config(M.win, cfg)
  end
end

-- ---------- 动作 ----------

local function cancel_explain()
  if M.explain_job then
    require("cxrefine.llm").cancel_all()
    M.explain_job = nil
  end
end

function M.action(kind)
  local s = st().by_id(M.owner_buf, M.sugg_id)
  if not s then
    return
  end
  if kind == "apply" then
    if st().apply(M.owner_buf, s) then
      M.close(true)
    else
      M.feedback = { "stale — text changed; re-run check" }
      M.render()
    end
  elseif kind == "dismiss" then
    st().dismiss(M.owner_buf, s)
    M.close(true)
  elseif kind == "explain" then
    cancel_explain()
    M.feedback = { "Explaining…" }
    M.render()
    local llm = require("cxrefine.llm")
    M.explain_job = llm.explain(s, function(text)
      M.feedback = vim.split(text, "\n", { plain = true })
      M.render()
    end, function(_, err)
      M.explain_job = nil
      if err then
        M.feedback = { "Explain failed: " .. err }
      end
      M.render()
    end)
  elseif kind == "close" then
    M.close(true)
  end
end

-- ---------- 打开/关闭/焦点 ----------

local function install_mappings()
  local maps = {
    a = function()
      M.action("apply")
    end,
    d = function()
      M.action("dismiss")
    end,
    e = function()
      M.action("explain")
    end,
    q = function()
      M.close(true)
    end,
    ["<Esc>"] = function()
      M.close(true)
    end,
    n = function()
      st().open_near(M.owner_buf, 1)
    end,
    p = function()
      st().open_near(M.owner_buf, -1)
    end,
  }
  for key, fn in pairs(maps) do
    vim.keymap.set("n", key, fn, { buffer = M.buf, nowait = true, silent = true, desc = "cxRefine card " .. key })
  end
end

local function install_observers()
  M.aug = vim.api.nvim_create_augroup("cxrefine.card", { clear = true })
  -- 光标移出该 suggestion (owner 窗口内) → 关卡片
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    buffer = M.owner_buf,
    group = M.aug,
    callback = function()
      vim.schedule(function()
        if not M.win or not vim.api.nvim_win_is_valid(M.win) then
          return
        end
        if vim.api.nvim_get_current_win() ~= M.owner_win then
          return
        end
        local s = st().by_id(M.owner_buf, M.sugg_id)
        if not s then
          return
        end
        local rr = read_range(s)
        if not rr then
          return
        end
        local cur = vim.api.nvim_win_get_cursor(M.owner_win)
        local row, col = cur[1] - 1, cur[2]
        local inside = (rr.srow < row or (rr.srow == row and rr.scol <= col))
          and (rr.erow > row or (rr.erow == row and rr.ecol > col))
        if not inside then
          M.close(false)
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = M.owner_buf,
    group = M.aug,
    callback = function()
      M.close(false)
    end,
  })
end

function M.open(owner_buf, s, focus)
  local cur_win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(cur_win) ~= owner_buf then
    return false -- 锚定窗口必须正显示该缓冲
  end
  if M.win and M.sugg_id == s.id and M.owner_buf == owner_buf then
    M.render()
    if focus ~= false then
      pcall(vim.api.nvim_set_current_win, M.win)
    end
    return true
  end
  M.close(false)

  M.owner_buf = owner_buf
  M.owner_win = cur_win
  M.sugg_id = s.id

  hl.define_card()
  local content_lines, highlights, targets = card_content(s)
  M.targets = targets

  -- 先建窗口再填内容 (需要 win 才能算 wrap 高度)
  local probe_cfg = window_config(s, content_lines)
  if not probe_cfg then
    M.owner_buf, M.owner_win, M.sugg_id, M.targets = nil, nil, nil, nil
    return false
  end
  M.buf = vim.api.nvim_create_buf(false, true)
  vim.bo[M.buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(M.buf, 0, -1, true, content_lines)
  apply_highlights({ highlights = highlights })
  M.win = vim.api.nvim_open_win(M.buf, false, probe_cfg)
  local wo = vim.wo[M.win]
  wo.wrap = true
  wo.linebreak = true
  wo.spell = false
  wo.winhighlight = "NormalFloat:CxRefineCardNormal,FloatBorder:CxRefineCardBorder,FloatTitle:CxRefineCardTitle,EndOfBuffer:CxRefineCardNormal"
  wo.winblend = 0

  M.render() -- 精确尺寸 + 位置
  install_mappings()
  install_observers()

  -- 活动高亮: 该 suggestion 加粗下划线
  local rr = read_range(s)
  if rr then
    pcall(vim.api.nvim_buf_set_extmark, owner_buf, st().active_ns(), rr.srow, rr.scol, {
      end_row = rr.erow,
      end_col = rr.ecol,
      hl_group = "CxRefineActive",
      priority = 130,
      right_gravity = false,
      end_right_gravity = true,
    })
  end

  if focus ~= false then
    pcall(vim.api.nvim_set_current_win, M.win)
  end
  return true
end

function M.close(restore_focus)
  cancel_explain()
  M.feedback = nil
  M.targets = nil
  if M.aug then
    pcall(vim.api.nvim_del_augroup_by_id, M.aug)
    M.aug = nil
  end
  if M.owner_buf and vim.api.nvim_buf_is_valid(M.owner_buf) then
    pcall(vim.api.nvim_buf_clear_namespace, M.owner_buf, st().active_ns(), 0, -1)
  end
  local had_focus = M.win and vim.api.nvim_win_is_valid(M.win) and vim.api.nvim_get_current_win() == M.win
  if M.win and vim.api.nvim_win_is_valid(M.win) then
    pcall(vim.api.nvim_win_close, M.win, true)
  end
  local owner_win = M.owner_win
  M.win, M.buf, M.owner_buf, M.owner_win, M.sugg_id = nil, nil, nil, nil, nil
  if restore_focus ~= false and had_focus and owner_win and vim.api.nvim_win_is_valid(owner_win) then
    vim.api.nvim_set_current_win(owner_win)
  end
end

-- state.clear 调用: 该缓冲的卡片关闭
function M.close_for(bufnr)
  if M.owner_buf == bufnr then
    M.close(false)
  end
end

function M.is_open()
  return M.win ~= nil
end

-- ---------- 鼠标 ----------

local LEFT = vim.keycode("<LeftMouse>")
local mouse_ns = nil
local mouse_gen = 0

local function handle_click()
  local ok, mp = pcall(vim.fn.getmousepos)
  if not ok or type(mp) ~= "table" then
    return
  end
  -- 卡片内: 点 footer 按钮
  if M.win and vim.api.nvim_win_is_valid(M.win) and mp.winid == M.win then
    for _, t in ipairs(M.targets or {}) do
      if mp.line == t.line and mp.column - 1 >= t.start and mp.column - 1 < t.stop then
        if t.kind == "close" then
          M.close(true)
        else
          M.action(t.kind)
        end
        return
      end
    end
    return
  end
  -- buffer 内: 点下划线 → 打开卡片
  if (mp.line or 0) >= 1 and (mp.column or 0) >= 1 and mp.winid then
    local okb, b = pcall(vim.api.nvim_win_get_buf, mp.winid)
    if okb and b then
      local s = st().find_at(b, mp.line - 1, mp.column - 1)
      if s then
        M.open(b, s, true)
      end
    end
  end
end

-- 有 suggestion 时装观察器, 无则卸载 (state.draw/clear 后调用)
function M.refresh_mouse()
  local any = false
  for bufnr in pairs(require("cxrefine.state").states_for_mouse()) do
    if vim.api.nvim_buf_is_valid(bufnr) and require("cxrefine.state").count(bufnr) > 0 then
      any = true
      break
    end
  end
  if any and not mouse_ns then
    mouse_gen = mouse_gen + 1
    local gen = mouse_gen
    mouse_ns = vim.on_key(function(key)
      if key ~= LEFT then
        return
      end
      vim.schedule(function()
        if mouse_ns and mouse_gen == gen then
          pcall(handle_click)
        end
      end)
    end)
  elseif not any and mouse_ns then
    vim.on_key(nil, mouse_ns)
    mouse_ns = nil
  end
end

return M
