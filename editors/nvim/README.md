# kreate in Neovim

Tried with Neovim 0.13.0 on Linux, by a script on the `stair` sample: everything below, except where
it says otherwise. The language server's part needs Neovim 0.11, the grammar's part 0.12, which
nvim-treesitter asks for.

`kreate` and `ziggy` must be on your PATH ([editors/README.md](../README.md)).

## The language server

In your `init.lua`:

```lua
vim.filetype.add({
  extension = {
    krt = "kreate",
    kreate = "kreate",
    ziggy = "ziggy",
    ["ziggy-schema"] = "ziggy_schema",
  },
})

vim.lsp.config("kreate", {
  cmd = { "kreate", "lsp" },
  filetypes = { "kreate", "ziggy", "ziggy_schema" },
  root_markers = { ".git" },
})
vim.lsp.enable("kreate")

-- Format on save.
vim.api.nvim_create_autocmd("BufWritePre", {
  pattern = { "*.krt", "*.kreate", "*.ziggy", "*.ziggy-schema" },
  callback = function(event)
    vim.lsp.buf.format({ bufnr = event.buf, name = "kreate" })
  end,
})
```

Take out the autocommands that start `ziggy lsp`, if you have them from Ziggy's own setup: kreate's
server starts one itself.

`K` is hover, `ctrl-]` goes to a declaration, `grr` lists the places that name it and `grn` renames
it, `gra` offers the fixes for an error, `gO` lists what the file declares, `ctrl-x ctrl-o` completes
in a script, a document or a schema, `]d` and `[d` go to the next and the previous error.

## The grammar

With nvim-treesitter's `main` branch:

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "TSUpdate",
  callback = function()
    require("nvim-treesitter.parsers").kreate = {
      install_info = {
        url = "https://github.com/KreaturaArt/kreate",
        revision = "dc68cd4c9218c3dcd93ee1cdfd32da54022b97be",
        location = "tree-sitter-kreate",
        queries = "tree-sitter-kreate/queries",
      },
    }
  end,
})
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "kreate", "ziggy", "ziggy_schema" },
  -- Without its parser, 'start' is an error for every file that is opened.
  callback = function() pcall(vim.treesitter.start) end,
})
```

Then `:TSInstall kreate ziggy ziggy_schema`, which needs `curl`, `tar`, a C compiler and the
`tree-sitter` command line tool, 0.26.1 or later. Blocks fold with:

```lua
vim.opt.foldmethod = "expr"
vim.opt.foldexpr = "v:lua.vim.treesitter.foldexpr()"
vim.opt.foldlevelstart = 99
```

`indents.scm` uses Helix's capture names (`@indent`, `@outdent`);
Neovim reads `@indent.begin` and `@indent.end`, so indentation needs its own query there.
