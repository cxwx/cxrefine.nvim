-- 词级(Latin)/字符级(CJK) LCS diff, 输出 unchanged/delete/insert runs
-- 仿 refine.nvim 卡片内联 diff 的数据形态
local M = {}

local MAX_TOKENS = 500 -- 任一侧超限直接整段替换, 防 DP 爆内存

local function is_letter(b)
  return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
end

local function tokenize(text)
  local toks, i, n = {}, 1, #text
  while i <= n do
    local b = text:byte(i)
    if is_letter(b) then
      -- ascii 词: 字母 + 撇号
      local j = i + 1
      while j <= n and (is_letter(text:byte(j)) or text:byte(j) == 39) do
        j = j + 1
      end
      toks[#toks + 1] = text:sub(i, j - 1)
      i = j
    elseif b >= 192 then
      -- utf8 多字节单字符 (CJK/punct 一个字一个 token)
      local j = i + 1
      while j <= n and text:byte(j) >= 128 and text:byte(j) <= 191 do
        j = j + 1
      end
      toks[#toks + 1] = text:sub(i, j - 1)
      i = j
    else
      toks[#toks + 1] = text:sub(i, i)
      i = i + 1
    end
  end
  return toks
end

-- 返回 { {kind=..., text=...}, ... } kind ∈ unchanged|delete|insert
function M.runs(a_text, b_text)
  local a, b = tokenize(a_text), tokenize(b_text)
  local m, n = #a, #b
  if m == 0 and n == 0 then
    return {}
  end
  if m > MAX_TOKENS or n > MAX_TOKENS or m * n > 250000 then
    return { { kind = "delete", text = a_text }, { kind = "insert", text = b_text } }
  end

  -- LCS DP (边界行列显式置 0)
  local grid = {}
  for i = 0, m do
    grid[i] = {}
    grid[i][n] = 0
  end
  for j = 0, n do
    grid[m][j] = 0
  end
  for i = m - 1, 0, -1 do
    for j = n - 1, 0, -1 do
      if a[i + 1] == b[j + 1] then
        grid[i][j] = grid[i + 1][j + 1] + 1
      else
        local d, r = grid[i + 1][j], grid[i][j + 1]
        grid[i][j] = d > r and d or r
      end
    end
  end

  local seq, i, j = {}, 0, 0
  while i < m and j < n do
    if a[i + 1] == b[j + 1] then
      seq[#seq + 1] = { kind = "unchanged", text = a[i + 1] }
      i, j = i + 1, j + 1
    elseif grid[i + 1][j] >= grid[i][j + 1] then
      seq[#seq + 1] = { kind = "delete", text = a[i + 1] }
      i = i + 1
    else
      seq[#seq + 1] = { kind = "insert", text = b[j + 1] }
      j = j + 1
    end
  end
  while i < m do
    seq[#seq + 1] = { kind = "delete", text = a[i + 1] }
    i = i + 1
  end
  while j < n do
    seq[#seq + 1] = { kind = "insert", text = b[j + 1] }
    j = j + 1
  end

  -- 合并相邻同 kind
  local runs = {}
  for _, t in ipairs(seq) do
    local last = runs[#runs]
    if last and last.kind == t.kind then
      last.text = last.text .. t.text
    else
      runs[#runs + 1] = { kind = t.kind, text = t.text }
    end
  end
  return runs
end

return M
