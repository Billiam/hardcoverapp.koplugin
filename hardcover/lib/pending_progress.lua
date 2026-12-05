local Api = require("hardcover/lib/hardcover_api")
local User = require("hardcover/lib/user")

local HARDCOVER = require("hardcover/lib/constants/hardcover")

local PendingProgress = {}
PendingProgress.__index = PendingProgress

function PendingProgress:new(o)
  return setmetatable(o, self)
end

function PendingProgress:save(filename, page)
  local book = self.settings:readBookSettings(filename) or {}
  if not book.book_id then
    return
  end

  self.settings:updateBookSetting(filename, {
    pending_page = { page = page, book_id = book.book_id, edition_id = book.edition_id }
  })
end

function PendingProgress:clear(filename)
  if self.settings:readBookSetting(filename, "pending_page") then
    self.settings:updateBookSetting(filename, { _delete = { "pending_page" } })
  end
end

-- progress only moves forward, so a stale page can't overwrite progress made on another device
function PendingProgress:send(skip_filename)
  local user_id

  for filename, book in pairs(self.settings:readSetting("books") or {}) do
    local pending = book.pending_page

    if pending and filename ~= skip_filename then
      if pending.book_id ~= book.book_id or pending.edition_id ~= book.edition_id
          or not self.settings:fileSyncEnabled(filename) then
        self:clear(filename)
      else
        user_id = user_id or User:getId()

        -- nil: not on the user's shelf, {}: request failed
        local user_book = Api:findUserBook(book.book_id, user_id)
        local reads = user_book and user_book.user_book_reads
        local read = reads and reads[#reads]

        if user_book == nil or (user_book.id and (user_book.status_id ~= HARDCOVER.STATUS.READING or not read
              or (read.progress_pages or 0) >= pending.page)) then
          self:clear(filename)
        elseif read and Api:updatePage(read.id, read.edition_id, pending.page, read.started_at) then
          self:clear(filename)
        end
      end
    end
  end
end

return PendingProgress
