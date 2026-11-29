-- Rust: rustaceanvim owns rust-analyzer (do not also enable `rust_analyzer`
-- through vim.lsp.enable). rust-analyzer comes from rustup:
--   rustup component add rust-analyzer rust-src
return {
  {
    'mrcjkb/rustaceanvim',
    version = '^9',
    lazy = false, -- the plugin lazy-loads itself on the rust filetype
    init = function()
      -- rustaceanvim probes PATH for cargo-nextest while building its
      -- defaults (config/internal.lua), before vim.g.rustaceanvim is merged,
      -- so `tools.enable_nextest` cannot skip it. On WSL a miss walks every
      -- /mnt/c PATH entry (~80 ms on the first .rs buffer). Answer from
      -- cargo's bin dir instead, for this one module load only. If the plugin
      -- renames the module this hook never fires and the slow probe returns.
      package.preload['rustaceanvim.config.internal'] = function(modname)
        local path = vim.api.nvim_get_runtime_file('lua/rustaceanvim/config/internal.lua', false)[1]
        local executable = vim.fn.executable
        vim.fn.executable = function(name)
          if name ~= 'cargo-nextest' then return executable(name) end
          local cargo_home = vim.env.CARGO_HOME or (vim.env.HOME .. '/.cargo')
          return vim.uv.fs_stat(cargo_home .. '/bin/cargo-nextest') and 1 or 0
        end
        local ok, mod = pcall(function() return assert(loadfile(path))(modname) end)
        vim.fn.executable = executable -- restored even if the load failed
        if not ok then error(mod, 0) end
        return mod
      end

      -- A function so blink.cmp is only required when the first Rust buffer opens.
      vim.g.rustaceanvim = function()
        return {
          server = {
            capabilities = require('blink.cmp').get_lsp_capabilities(),
            on_attach = function(_, bufnr)
              local map = function(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = bufnr, desc = desc }) end

              map('<leader>rr', function() vim.cmd.RustLsp 'runnables' end, 'Rust: runnables')
              map('<leader>rR', function() vim.cmd.RustLsp { 'runnables', bang = true } end, 'Rust: rerun last runnable')
              map('<leader>rt', function() vim.cmd.RustLsp 'testables' end, 'Rust: testables')
              map('<leader>rd', function() vim.cmd.RustLsp 'debuggables' end, 'Rust: debuggables')
              map('<leader>rm', function() vim.cmd.RustLsp 'expandMacro' end, 'Rust: expand macro')
              map('<leader>re', function() vim.cmd.RustLsp 'explainError' end, 'Rust: explain error')
              map('<leader>rD', function() vim.cmd.RustLsp 'renderDiagnostic' end, 'Rust: render diagnostic')
              map('<leader>rc', function() vim.cmd.RustLsp 'openCargo' end, 'Rust: open Cargo.toml')
              map('<leader>rp', function() vim.cmd.RustLsp 'parentModule' end, 'Rust: parent module')
              map('<leader>rj', function() vim.cmd.RustLsp 'joinLines' end, 'Rust: join lines')
              map('K', function() vim.cmd.RustLsp { 'hover', 'actions' } end, 'Rust: hover actions')
            end,
            default_settings = {
              ['rust-analyzer'] = {
                -- Run clippy instead of `cargo check` on save.
                check = { command = 'clippy' },
                cargo = { allFeatures = true },
                procMacro = { enable = true },
              },
            },
          },
        }
      end
    end,
  },

  {
    -- Crate versions, features and docs inside Cargo.toml, served through an
    -- in-process language server so completion reaches blink.cmp and code
    -- actions show up under gra.
    'saecki/crates.nvim',
    version = '^0.7',
    event = { 'BufRead Cargo.toml' },
    opts = {
      lsp = {
        enabled = true,
        actions = true,
        completion = true,
        hover = true,
      },
    },
  },

  {
    'folke/which-key.nvim',
    optional = true,
    opts = function(_, opts)
      opts.spec = opts.spec or {}
      table.insert(opts.spec, { '<leader>r', group = '[R]ust/Cargo' })
    end,
  },

  {
    'stevearc/conform.nvim',
    opts = function(_, opts)
      opts.formatters_by_ft = opts.formatters_by_ft or {}
      opts.formatters_by_ft.rust = { 'rustfmt' }
    end,
  },
}
