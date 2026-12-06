# cxrefine.nvim

A free, refine-style AI grammar checker for Neovim. Check a buffer or selection,
review each suggestion in a floating card, click or press keys to apply —
powered by your **own OpenAI-compatible endpoint** (`/v1/responses`), no
subscription, no license.

<p align="center">
  <img src="assets/cxrefine-demo.gif" alt="cxrefine.nvim demo: check, review card, streaming explanation, apply" width="720">
</p>

## Credits

The interaction is modeled after
[refine.nvim](https://github.com/refine-sh/refine.nvim) — underlined
suggestions, a focused floating card with an inline diff, mouse-clickable
footer, `a`/`d`/`e` quick keys. **Refine itself is a paid macOS app** (7-day
trial, then a license); cxRefine borrows only that interaction style, does not
depend on the Refine app at all, and sends text to whatever local/self-hosted
LLM endpoint you point it at. Everything here is free.

## Features

- Grammar + fluency suggestions as buffer highlights (undercurl by default)
- Floating card anchored on the suggestion: inline diff (strikethrough deletions,
  bold insertions), reason line, streaming explanation (`e`)
- **Mouse**: click an underlined range to open its card, click the card footer
  to apply / dismiss / explain / close
- **Keyboard**: card opens focused — `a` apply, `d` dismiss, `e` explain,
  `n`/`p` navigate, `q` close
- Apply verifies the buffer text first; a changed buffer refuses to apply
  (stale) instead of writing to the wrong place
- Works on whole buffer, a line range, or a visual selection (charwise/linewise)
- Optional statusline component

## Requirements

- Neovim 0.10+
- `curl` on PATH
- An OpenAI-compatible **Responses API** endpoint (`POST {url}/v1/responses`),
  e.g. a local gateway serving any model. Tested with a local
  `http://127.0.0.1:3425` gateway. The model must be able to follow the
  structured-output prompt (return a JSON array of suggestions).

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "cxwx/cxrefine.nvim",
  keys = {
    { ",wd", "", desc = "cxRefine", mode = { "n", "x" } },
    { ",wdr", "<Plug>(CxRefineCheck)", desc = "check", mode = { "n", "x" } },
  },
  config = function()
    require("cxrefine").setup({ url = "http://127.0.0.1:3425", model = "group/cxres" })
    vim.keymap.set("n", ",wds", "<Plug>(CxRefineShow)", { desc = "show" })
    vim.keymap.set("n", "]w", "<Plug>(CxRefineNext)", { desc = "next" })
    vim.keymap.set("n", "[w", "<Plug>(CxRefinePrevious)", { desc = "prev" })
    vim.keymap.set("n", ",wda", "<Plug>(CxRefineApply)", { desc = "apply" })
    vim.keymap.set("n", ",wdd", "<Plug>(CxRefineDismiss)", { desc = "dismiss" })
    vim.keymap.set("n", ",wdA", "<Plug>(CxRefineApplyAll)", { desc = "apply all" })
    vim.keymap.set("n", ",wdc", "<Plug>(CxRefineCancel)", { desc = "cancel" })
  end,
},
```

The plugin installs no permanent keymaps of its own — only `<Plug>` mappings
and commands; you wire the keys.

## Setup options

```lua
require("cxrefine").setup({
  url = "http://127.0.0.1:3425", -- no trailing '/'
  model = "group/cxres",
  api_key = nil,                -- nil → env OPENAI_API_KEY (local gateways usually ignore it)
  timeout = 90,                 -- curl --max-time, seconds
  max_bytes = 30000,            -- whole-buffer check cap; larger buffers ask for a selection
  explain_context = 300,        -- reserved (explain currently sends original/replacement/reason)
})
```

## Commands and `<Plug>` mappings

| Command | `<Plug>` | Modes | Action |
| --- | --- | --- | --- |
| `:CxRefineCheck` | `<Plug>(CxRefineCheck)` | n, x | whole buffer / line range / visual selection |
| `:CxRefineShow` | `<Plug>(CxRefineShow)` | n | open + focus the card under the cursor |
| `:CxRefineNext` / `:CxRefinePrevious` | `<Plug>(CxRefineNext)` / `<Plug>(CxRefinePrevious)` | n | jump (wraps) and open the card |
| `:CxRefineApply` | `<Plug>(CxRefineApply)` | n | apply open card or suggestion under cursor |
| `:CxRefineDismiss` | `<Plug>(CxRefineDismiss)` | n | dismiss open card or suggestion under cursor |
| `:CxRefineApplyAll` | `<Plug>(CxRefineApplyAll)` | n | apply everything |
| `:CxRefineCancel` | `<Plug>(CxRefineCancel)` | n | cancel a running check |
| `:CxRefineClear` | `<Plug>(CxRefineClear)` | n | drop all suggestions and highlights |

## Card keys

| Key | Action |
| --- | --- |
| `a` | apply |
| `d` | dismiss |
| `e` | explain (streams into the card) |
| `n` / `p` | next / previous suggestion |
| `q` / `<Esc>` | close |

The footer `[a] Apply  [d] Dismiss  [e] Explain  [q] Close` is also
mouse-clickable. Moving the cursor off the suggestion closes the card.

## Statusline

`require("cxrefine").statusline()` returns `""`, `cxRefine …` (checking) or
`cxRefine N` (N suggestions) for the current buffer — drop it into your
statusline however you like.

## How it works

`CxRefineCheck` sends the text (plus a strict "return ONLY a JSON array"
system prompt) to `{url}/v1/responses`, non-streaming. Each suggestion is
located in the buffer by verbatim substring search (document-order cursor with
overlap rejection), then tracked with an extmark so it follows edits. Apply
re-reads the extmark range and compares against the original before writing.

The model prompt asks for verbatim `original` substrings in document order, so
CJK and mixed-language text work. See `doc/cxrefine.txt` (`:h cxrefine`) for
the full reference.

## Testing

```sh
nvim --headless -l scripts/test_headless.lua   # needs the configured endpoint up
# results: tmp/test_out.txt
```

Covers: live check, location accuracy, card open/focus/footer, apply, dismiss,
navigation, CJK + English diff, streaming explain.

## Not implemented (yet)

- Blockwise selections (charwise/linewise only — same as refine.nvim)
- Automatic checks on idle; everything is manual for now
- A `report` action; `e` explain uses the same LLM
- Quick-apply inline tip at the cursor (use `,wda` instead)

## License

MIT
