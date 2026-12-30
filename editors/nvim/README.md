# kreate in Neovim

**Untried:** written from the documentation of Neovim 0.11 and of nvim-treesitter's `main` branch,
and never run. Corrections are welcome.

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
  pattern = "kreate",
  callback = function() vim.treesitter.start() end,
})
```

Then `:TSInstall kreate`. `indents.scm` uses Helix's capture names (`@indent`, `@outdent`);
Neovim reads `@indent.begin` and `@indent.end`, so indentation needs its own query there.
