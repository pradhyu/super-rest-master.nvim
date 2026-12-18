-- Buffer-local settings for .http / .rest files
if vim.b.did_ftplugin_super_rest_master then
  return
end
vim.b.did_ftplugin_super_rest_master = true

vim.bo.commentstring = "# %s"
vim.bo.textwidth     = 0
vim.wo.wrap          = false
vim.wo.linebreak     = false
vim.wo.number        = true
vim.wo.relativenumber = false

-- Activate syntax if not already loaded
if vim.bo.syntax ~= "http" then
  vim.bo.syntax = "http"
end
