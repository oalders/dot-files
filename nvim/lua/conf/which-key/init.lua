local wk = require('which-key')
wk.add({
    {
        '<leader>ff',
        '<cmd>Files<cr>',
        desc = 'open FZF file finder',
    },
    {
        '<leader>fc',
        function()
            require('ufo').closeAllFolds()
        end,
        desc = 'close all folds',
    },
    {
        '<leader>fo',
        function()
            require('ufo').openAllFolds()
        end,
        desc = 'open all folds',
    },
    { '<leader>gd', '<cmd>GDomo<cr>', desc = 'git domo' },
    { '<leader>gf', '<cmd>GFiles?<cr>', desc = 'git changed files' },
    {
        '<leader>gl',
        function()
            require('fzf-lua').git({ 'git domo' })
        end,
        desc = 'git changed files',
    },
    {
        '<leader>gj',
        function()
            require('treesj').join()
        end,
        desc = 'join the object under cursor',
    },
    {
        '<leader>gs',
        function()
            require('treesj').split()
        end,
        desc = 'split the object under cursor',
    },
    { '<leader>gw', 'Vgw<cr>', desc = 'wrap long lines' },
    {
        '<leader>lc',
        function()
            vim.opt.colorcolumn = '78'
        end,
        desc = 'set colorcolumn to 78',
    },
    {
        '<leader>ll',
        '<cmd>Lspsaga code_action<cr>',
        desc = 'Lspsaga code_action',
    },
    {
        '<leader>ln',
        -- ':Lspsaga diagnostic_jump_next<cr>',
        function()
            require('telescope.builtin').diagnostics()
        end,
        desc = 'Next diagnostic issue',
    },
    {
        '<leader>lp',
        ':Lspsaga diagnostic_jump_prev<cr>',
        desc = 'Previous diagnostic issue',
    },
    {
        '<leader>ls',
        ':FzfLua lsp_document_symbols<cr>',
        desc = 'List symbols in document',
    },
    { '<leader>sp', "'[V']", desc = 'Select last paste' },
    {
        '<leader>ot',
        function()
            OpenThis(vim.fn.input('ot: ', '', 'file'))
        end,
        desc = 'open files via ot',
    },
    { '<leader>sv', ':source $MYVIMRC<cr>', desc = 'Source VimRC' },
    {
        '<leader>to',
        function()
            local line = vim.api.nvim_get_current_line()
            local patterns = {
                { 'test.describe.only', 'test.describe' },
                { 'test.only', 'test' },
                { 'it.only', 'it' },
                { 'test.describe', 'test.describe.only' },
                { 'test', 'test.only' },
                { 'it', 'it.only' },
            }

            for _, pattern in ipairs(patterns) do
                if string.find(line, pattern[1]) then
                    vim.api.nvim_command(
                        's/' .. pattern[1] .. '/' .. pattern[2] .. '/'
                    )
                    break
                end
            end
        end,
        desc = 'Toggle test.only',
    },
    { '<leader>tt', '<cmd>ToggleTerm<cr>', desc = 'toggle terminal' },
    { '<leader>ui', '<Plug>Nuuid', desc = 'Generate UUID' },
    {
        '<leader>vt',
        ':ToggleTerm direction=vertical size=145<cr>',
        desc = 'vertical terminal',
    },
    {
        '<leader>ca',
        '<cmd>lua vim.lsp.buf.code_action()<cr>',
        desc = 'Code Action (LSP)',
        mode = 'n',
    },
    {
        'hh',
        ':s/_/-/g<cr>',
        desc = 'change underscores to hyphens',
        mode = 'v',
    },
    {
        'jq',
        ':!jq -S .<cr>',
        desc = 'Format selected JSON via jq',
        mode = 'v',
    },
    {
        'su',
        ':!sort -d --ignore-case -u',
        desc = 'Sort and remove duplicates',
        mode = 'v',
    },
    {
        'uu',
        ':s/-/_/g<cr>',
        desc = 'change hyphens to underscores',
        mode = 'v',
    },
    {
        '<leader>qs',
        function()
            require('persistence').load()
        end,
        desc = 'load the session for the current directory',
        mode = 'n',
    },
    {
        '<leader>qS',
        function()
            require('persistence').select()
        end,
        desc = 'select a session to load',
        mode = 'n',
    },
    {
        '<leader>ql',
        function()
            require('persistence').load({ last = true })
        end,
        desc = 'load the last session',
        mode = 'n',
    },
    {
        '<leader>qd',
        function()
            require('persistence').stop()
        end,
        desc = 'do not save session on exit',
        mode = 'n',
    },
    {
        '<space>ww',
        function()
            for _, buf in ipairs(vim.api.nvim_list_bufs()) do
                -- Check if the buffer is writable, not 'nofile', and has unsaved changes
                local buftype = vim.api.nvim_buf_get_option(buf, 'buftype')
                local is_readonly =
                    vim.api.nvim_buf_get_option(buf, 'readonly')
                local is_modified =
                    vim.api.nvim_buf_get_option(buf, 'modified') -- Check if the buffer is modified

                -- Only write if the buffer is writable, has changes, and is not 'nofile'
                if
                    buftype ~= 'nofile'
                    and not is_readonly
                    and is_modified
                then
                    -- Write the buffer if it has unsaved changes
                    vim.api.nvim_command('buf ' .. buf) -- Switch to the buffer
                    vim.api.nvim_command('write') -- Write the buffer
                end
            end
        end,
        desc = 'write all non-readonly buffers',
        mode = 'n',
    },
})

wk.setup({})
