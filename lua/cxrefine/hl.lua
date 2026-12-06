-- 高亮定义: buffer 内 underline + 卡片配色 (背景按 Normal 亮度混合, 仿 refine)
local M = {}

local function fg(name)
  local ok, h = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if ok and type(h) == "table" and h.fg then
    return h.fg
  end
end

local function channels(c)
  return math.floor(c / 65536) % 256, math.floor(c / 256) % 256, c % 256
end

local function mix(base, target, amount)
  local br, bg_, bb = channels(base)
  local tr, tg, tb = channels(target)
  local function ch(f, t)
    return math.floor(f + (t - f) * amount + 0.5)
  end
  return ch(br, tr) * 65536 + ch(bg_, tg) * 256 + ch(bb, tb)
end

local function attr_bg(name)
  local ok, h = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  if ok and type(h) == "table" and h.bg then
    return h.bg
  end
end

local function card_background()
  local base = attr_bg("Normal") or attr_bg("Pmenu") or attr_bg("NormalFloat")
  if not base then
    return nil
  end
  local r, g, b = channels(base)
  if (0.299 * r + 0.587 * g + 0.114 * b) / 255 < 0.5 then
    return mix(base, 0xFFFFFF, 0.14)
  end
  return mix(base, 0x000000, 0.07)
end

function M.define_buffer()
  local error_fg = fg("DiagnosticError") or fg("Error") or 0xFF5F5F
  local info_fg = fg("DiagnosticInfo") or fg("DiagnosticHint") or 0x7BAAF7
  vim.api.nvim_set_hl(0, "CxRefineGrammar", { sp = error_fg, undercurl = true })
  vim.api.nvim_set_hl(0, "CxRefineFluency", { sp = info_fg, undercurl = true })
  vim.api.nvim_set_hl(0, "CxRefineActive", { bold = true, underline = true })
  vim.api.nvim_set_hl(0, "CxRefineAdd", { fg = fg("Added") or 0x9CCC65, bold = true })
  vim.api.nvim_set_hl(0, "CxRefineDel", { fg = fg("Removed") or 0xE57373, strikethrough = true })
end

function M.define_card()
  local bg = card_background()
  local border_fg
  if bg and fg("Normal") then
    border_fg = mix(fg("Normal"), bg, 0.5)
  else
    border_fg = fg("FloatBorder") or fg("Comment")
  end
  local normal = bg and { bg = bg } or {}
  vim.api.nvim_set_hl(0, "CxRefineCardNormal", normal)
  vim.api.nvim_set_hl(0, "CxRefineCardBorder", { fg = border_fg, bg = bg })
  vim.api.nvim_set_hl(0, "CxRefineCardTitle", { bg = bg, bold = true })
  vim.api.nvim_set_hl(0, "CxRefineCardKey", { bold = true })
  vim.api.nvim_set_hl(0, "CxRefineCardHint", { link = "Comment" })
end

function M.define_all()
  M.define_buffer()
  M.define_card()
end

return M
