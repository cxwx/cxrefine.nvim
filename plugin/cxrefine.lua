-- 命令 + <Plug> 映射 (不设任何默认键, 键位交给 config)
if vim.g.loaded_cxrefine then
  return
end
vim.g.loaded_cxrefine = true

if vim.fn.has("nvim-0.10") == 0 then
  vim.notify("cxrefine.nvim requires Neovim 0.10+", vim.log.levels.ERROR, { title = "cxRefine" })
  return
end

local function cx()
  return require("cxrefine")
end

-- <Plug> 映射
vim.keymap.set({ "n", "x" }, "<Plug>(CxRefineCheck)", function()
  if vim.fn.mode():find("^[n]") then
    cx().check_buffer()
  else
    cx().check_visual()
  end
end, { desc = "cxRefine check" })
vim.keymap.set("n", "<Plug>(CxRefineShow)", function()
  cx().show()
end, { desc = "cxRefine show" })
vim.keymap.set("n", "<Plug>(CxRefineNext)", function()
  cx().next()
end, { desc = "cxRefine next" })
vim.keymap.set("n", "<Plug>(CxRefinePrevious)", function()
  cx().prev()
end, { desc = "cxRefine previous" })
vim.keymap.set("n", "<Plug>(CxRefineApply)", function()
  cx().apply()
end, { desc = "cxRefine apply" })
vim.keymap.set("n", "<Plug>(CxRefineDismiss)", function()
  cx().dismiss()
end, { desc = "cxRefine dismiss" })
vim.keymap.set("n", "<Plug>(CxRefineApplyAll)", function()
  cx().apply_all()
end, { desc = "cxRefine apply all" })
vim.keymap.set("n", "<Plug>(CxRefineCancel)", function()
  cx().cancel()
end, { desc = "cxRefine cancel" })
vim.keymap.set("n", "<Plug>(CxRefineClear)", function()
  cx().clear()
end, { desc = "cxRefine clear" })

-- 命令
vim.api.nvim_create_user_command("CxRefineCheck", function(o)
  if o.range > 0 then
    if vim.fn.mode():find("^[vV\22]") then
      cx().check_visual()
    else
      cx().check_lines(o.line1, o.line2)
    end
  else
    cx().check_buffer()
  end
end, { range = true, desc = "cxRefine check buffer/range/selection" })
vim.api.nvim_create_user_command("CxRefineShow", function()
  cx().show()
end, { desc = "cxRefine show card under cursor" })
vim.api.nvim_create_user_command("CxRefineNext", function()
  cx().next()
end, { desc = "cxRefine next suggestion" })
vim.api.nvim_create_user_command("CxRefinePrevious", function()
  cx().prev()
end, { desc = "cxRefine previous suggestion" })
vim.api.nvim_create_user_command("CxRefineApply", function()
  cx().apply()
end, { desc = "cxRefine apply suggestion" })
vim.api.nvim_create_user_command("CxRefineDismiss", function()
  cx().dismiss()
end, { desc = "cxRefine dismiss suggestion" })
vim.api.nvim_create_user_command("CxRefineApplyAll", function()
  cx().apply_all()
end, { desc = "cxRefine apply all" })
vim.api.nvim_create_user_command("CxRefineCancel", function()
  cx().cancel()
end, { desc = "cxRefine cancel running check" })
vim.api.nvim_create_user_command("CxRefineClear", function()
  cx().clear()
end, { desc = "cxRefine clear all suggestions" })
