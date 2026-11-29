return {
  {
    'pmizio/typescript-tools.nvim',
    dependencies = {
      'nvim-lua/plenary.nvim',
      'neovim/nvim-lspconfig',
    },
    ft = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact' },
    init = function()
      -- The eslint server comes from vim.lsp.enable in init.lua; its
      -- LspEslintFixAll command is buffer-local, so map it on attach.
      vim.api.nvim_create_autocmd('LspAttach', {
        group = vim.api.nvim_create_augroup('eslint-attach', { clear = true }),
        callback = function(event)
          local client = vim.lsp.get_client_by_id(event.data.client_id)
          if not client or client.name ~= 'eslint' then return end
          vim.keymap.set('n', '<leader>cE', '<cmd>LspEslintFixAll<CR>', { buffer = event.buf, desc = 'ESLint: fix all' })
        end,
      })
    end,
    config = function()
      require('typescript-tools').setup {
        settings = {
          tsserver_file_preferences = {
            includeInlayParameterNameHints = 'all',
            includeInlayParameterNameHintsWhenArgumentMatchesName = true,
            includeInlayFunctionParameterTypeHints = true,
            includeInlayVariableTypeHints = true,
            includeInlayPropertyDeclarationTypeHints = true,
            includeInlayFunctionLikeReturnTypeHints = true,
            includeInlayEnumMemberValueHints = true,
          },
        },
        on_attach = function(client, bufnr)
          client.server_capabilities.documentFormattingProvider = false

          local map = function(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = bufnr, desc = desc }) end

          map('<leader>co', '<cmd>TSToolsOrganizeImports<CR>', 'TS: organize imports')
          map('<leader>cR', '<cmd>TSToolsRenameFile<CR>', 'TS: rename file and imports')
          map('<leader>cu', '<cmd>TSToolsRemoveUnusedImports<CR>', 'TS: remove unused imports')
          map('<leader>cM', '<cmd>TSToolsAddMissingImports<CR>', 'TS: add missing imports')
          map('<leader>cF', '<cmd>TSToolsFixAll<CR>', 'TS: fix all diagnostics')
          map('gD', '<cmd>TSToolsGoToSourceDefinition<CR>', 'TS: go to source definition')
        end,
      }
    end,
  },

  {
    'stevearc/conform.nvim',
    opts = function(_, opts)
      opts.formatters_by_ft = opts.formatters_by_ft or {}
      -- Biome projects (biome.json[c] above the file) format with biome;
      -- everything else keeps prettier.
      local function js_formatters(bufnr)
        if vim.fs.root(bufnr, { 'biome.json', 'biome.jsonc' }) then return { 'biome' } end
        return { 'prettierd', 'prettier', stop_after_first = true }
      end
      for _, ft in ipairs { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact' } do
        opts.formatters_by_ft[ft] = js_formatters
      end

      local previous = opts.format_on_save
      opts.format_on_save = function(bufnr)
        local ft = vim.bo[bufnr].filetype
        if ft == 'javascript' or ft == 'javascriptreact' or ft == 'typescript' or ft == 'typescriptreact' then
          return {
            timeout_ms = 500,
            lsp_format = 'never',
          }
        end

        if type(previous) == 'function' then return previous(bufnr) end

        return previous
      end
    end,
  },

  {
    'mfussenegger/nvim-lint',
    event = { 'BufReadPre', 'BufNewFile' },
    config = function()
      local lint = require 'lint'
      lint.linters_by_ft = lint.linters_by_ft or {}
      -- JS/TS: ESLint runs as a language server (see `eslint` in init.lua),
      -- which also supplies its fixes as code actions.

      -- Prose: Vale (on PATH via mise). markdownlint removed in favour of Vale rules.
      lint.linters_by_ft.markdown = { 'vale' }
      lint.linters_by_ft.text = { 'vale' }
      lint.linters_by_ft.rst = { 'vale' }

      local lint_autocmd_ft = {
        markdown = true,
        text = true,
        rst = true,
      }

      local lint_augroup = vim.api.nvim_create_augroup('lint-prose', { clear = true })
      vim.api.nvim_create_autocmd({ 'BufEnter', 'BufWritePost', 'InsertLeave' }, {
        group = lint_augroup,
        callback = function()
          if not vim.bo.modifiable or not lint_autocmd_ft[vim.bo.filetype] then return end
          lint.try_lint()
        end,
      })
    end,
  },

  {
    'folke/trouble.nvim',
    cmd = 'Trouble',
    keys = {
      {
        '<leader>xx',
        '<cmd>Trouble diagnostics toggle<CR>',
        desc = 'Diagnostics: toggle trouble',
      },
      {
        '<leader>xw',
        '<cmd>Trouble diagnostics toggle filter.buf=0<CR>',
        desc = 'Diagnostics: trouble (buffer)',
      },
      {
        '<leader>xs',
        '<cmd>Trouble symbols toggle focus=false<CR>',
        desc = 'Symbols: trouble',
      },
    },
    opts = {},
  },

  {
    'dmmulroy/ts-error-translator.nvim',
    ft = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact' },
    opts = {},
  },

  {
    'windwp/nvim-ts-autotag',
    ft = { 'javascriptreact', 'typescriptreact', 'html' },
    opts = {},
  },
}
