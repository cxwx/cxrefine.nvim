-- 配置默认值; setup() 覆盖
local M = {}

M.defaults = {
  url = "http://127.0.0.1:3425", -- openai_responses 后端, 结尾不带 '/'
  model = "group/cxres",
  api_key = nil, -- nil 时用 env OPENAI_API_KEY, 本地服务一般忽略
  timeout = 90, -- curl --max-time 秒
  max_bytes = 30000, -- 单次检查文本上限, 超过提示改用选择
  explain_context = 300, -- explain 时附带前后文, 留档: 目前未用, 只发 original/replacement/message
}

M.options = {}

function M.setup(opts)
  M.options = vim.tbl_deep_extend("force", M.defaults, opts or {})
  -- 防呆: 去掉 url 尾部 '/'
  M.options.url = (M.options.url:gsub("/$", ""))
  return M.options
end

function M.get()
  if next(M.options) == nil then
    return M.setup({})
  end
  return M.options
end

return M
