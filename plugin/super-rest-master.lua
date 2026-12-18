-- super-rest-master.nvim — Neovim plugin entry point
-- Only handles filetype detection. Call setup() from your plugin manager config.

if vim.g.loaded_super_rest_master then
  return
end
vim.g.loaded_super_rest_master = true

vim.filetype.add({
  extension = {
    http = "http",
    rest = "http",
  },
})
