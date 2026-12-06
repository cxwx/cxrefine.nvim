-- headless 端到端测试: 真实 endpoint
-- 跑法: nvim --headless -l scripts/test_headless.lua  (结果写 tmp/test_out.txt)
local out, err = io.open("tmp/test_out.txt", "w")
if not out then
  error("cannot open tmp/test_out.txt")
end
local function log(...)
  local parts = {}
  for _, v in ipairs({ ... }) do
    parts[#parts + 1] = tostring(v)
  end
  out:write(table.concat(parts, " "), "\n")
  out:flush()
end

vim.opt.rtp:prepend(vim.fn.expand("~/software/nvim/cxrefine.nvim"))

-- 静音测试期 notify
local notes = {}
vim.notify = function(msg, level)
  notes[#notes + 1] = tostring(msg)
end

local cx = require("cxrefine")
cx.setup({ url = "http://127.0.0.1:3425", model = "group/cxres", timeout = 60 })

local bufnr = vim.api.nvim_create_buf(true, false)
vim.api.nvim_set_current_buf(bufnr)
local lines = {
  "I has went to the store yesterdate, and boughted three apple which was more cheap then usual.",
  "",
  "Teh moon is more bright then it was yesterdate.",
}
vim.api.nvim_buf_set_lines(bufnr, 0, -1, true, lines)
vim.api.nvim_buf_set_option(bufnr, "filetype", "text")

log("== 1. check_buffer (live LLM)")
cx.check_buffer()
local ok = vim.wait(70000, function()
  local st = require("cxrefine.state").get(bufnr)
  return st and st.status ~= "checking"
end, 200)
log("check finished:", ok)
local state = require("cxrefine.state")
local n = state.count(bufnr)
log("suggestions:", n)
log("notes:", table.concat(notes, " | "))
if n == 0 then
  log("FAIL: no suggestions")
  out:close()
  return
end

-- 2. 定位正确性: 每个 suggestion 的 extmark 范围文本 == original
local oklocate = true
local suggs = state.ordered(bufnr)
for _, s in ipairs(suggs) do
  local rr = state.read_range(bufnr, s)
  if not rr then
    oklocate = false
    log("locate FAIL: no range for", s.original)
  else
    local cur = table.concat(vim.api.nvim_buf_get_text(bufnr, rr.srow, rr.scol, rr.erow, rr.ecol, {}), "\n")
    if cur ~= s.original then
      oklocate = false
      log("locate FAIL: got '", cur, "' want '", s.original, "'")
    end
  end
end
log("== 2. locate ranges:", oklocate and "PASS" or "FAIL")

-- 3. 卡片: 光标放第一个建议上 → show
local s1 = suggs[1]
vim.api.nvim_win_set_cursor(0, { s1.row + 1, s1.col })
cx.show()
local card = require("cxrefine.card")
vim.wait(300, function()
  return false
end)
local card_open = card.is_open() and card.win and vim.api.nvim_win_is_valid(card.win)
log("== 3. card open:", card_open and "PASS" or "FAIL")
if card_open then
  local clines = vim.api.nvim_buf_get_lines(card.buf, 0, -1, true)
  local has_footer = false
  for _, l in ipairs(clines) do
    if l:find("%[a%] Apply") then
      has_footer = true
    end
  end
  log("card lines:", #clines, "footer:", has_footer and "PASS" or "FAIL")
  log("card focused:", vim.api.nvim_get_current_win() == card.win and "PASS" or "FAIL")
end

-- 4. apply 第一个建议 → 文本替换
local before = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, true), "\n")
local applied = state.apply(bufnr, s1)
local after = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0 - 1, -1, true), "\n")
log("== 4. apply:", applied and "PASS" or "FAIL", "text changed:", before ~= after and "PASS" or "FAIL")
log("count after apply:", state.count(bufnr))

-- 5. dismiss 第二个
local s2 = state.ordered(bufnr)[1]
local dismissed = state.dismiss(bufnr, s2)
log("== 5. dismiss:", dismissed and "PASS" or "FAIL", "count:", state.count(bufnr))

-- 6. 导航 next/prev 环回
local nav = state.open_near(bufnr, 1)
vim.wait(200, function()
  return false
end)
log("== 6. navigate+open:", card.is_open() and "PASS" or "FAIL")
-- 光标应落在 owner 窗口的某 suggestion 上 (卡片聚焦时 cursor(0) 是卡片窗口!)
local owner_win = nil
for _, w in ipairs(vim.fn.win_findbuf(bufnr)) do
  if w ~= card.win then
    owner_win = w
  end
end
local cur = vim.api.nvim_win_get_cursor(owner_win)
local under = state.find_at(bufnr, cur[1] - 1, cur[2])
log("cursor on suggestion:", under and ("PASS " .. under.original) or "FAIL")

-- 7. statusline
log("== 7. statusline:", ("[%s]"):format(cx.statusline()))

-- 8. diff 单元
local d = require("cxrefine.diff")
local runs = d.runs("more cheap then", "cheaper than")
local kk = {}
for _, r in ipairs(runs) do
  kk[#kk + 1] = r.kind .. "(" .. r.text .. ")"
end
log("== 8. diff runs:", table.concat(kk, " "))
local runs2 = d.runs("的 逻辑 有 问题", "的逻辑有问题")
local kk2 = {}
for _, r in ipairs(runs2) do
  kk2[#kk2 + 1] = r.kind .. "(" .. r.text .. ")"
end
log("    diff cjk:", table.concat(kk2, " "))

-- 9. explain 流式 (卡片开着)
if card.is_open() then
  local s_now = state.by_id(bufnr, card.sugg_id)
  if s_now then
    card.action("explain")
    local explained = vim.wait(70000, function()
      return card.feedback and #card.feedback > 0 and card.feedback[1] ~= "Explaining…"
    end, 300)
    log("== 9. explain stream:", explained and "PASS" or "FAIL")
    if explained then
      log("    explain text:", table.concat(card.feedback, " "):sub(1, 120))
    end
  end
end

log("all notes:", table.concat(notes, " | "))
log("DONE")
out:close()
