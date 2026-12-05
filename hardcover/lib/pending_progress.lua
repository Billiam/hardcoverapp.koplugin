local Api = require("hardcover/lib/hardcover_api")
local User = require("hardcover/lib/user")

local HARDCOVER = require("hardcover/lib/constants/hardcover")
local SETTING = require("hardcover/lib/constants/settings")

local PendingProgress = {}
PendingProgress.__index = PendingProgress

function PendingProgress:new(o)
  return setmetatable(o, self)
end

-- changes: { page = mapped_page } and/or { status = status_id }
function PendingProgress:save(filename, changes)
  local book = self.settings:readBookSettings(filename) or {}
  if not book.book_id then
    return
  end

  local pending = book.pending_progress
  if not pending or pending.book_id ~= book.book_id or pending.edition_id ~= book.edition_id then
    pending = { book_id = book.book_id, edition_id = book.edition_id }
  end
  for key, value in pairs(changes) do
    pending[key] = value
  end

  self.settings:updateBookSetting(filename, { pending_progress = pending })
end

-- keys: which of "page" and "status" to clear, all by default
function PendingProgress:clear(filename, keys)
  local pending = self.settings:readBookSetting(filename, "pending_progress")
  if not pending then
    return
  end

  for _, key in ipairs(keys or { "page", "status" }) do
    pending[key] = nil
  end

  if pending.page or pending.status then
    self.settings:updateBookSetting(filename, { pending_progress = pending })
  else
    self.settings:updateBookSetting(filename, { _delete = { "pending_progress" } })
  end
end

local function currentRead(user_book)
  local reads = user_book and user_book.user_book_reads
  local read = reads and reads[#reads]
  if read and not read.finished_at then
    return read
  end
end

-- user_book: nil when the book is not on the user's shelf
function PendingProgress:canStartReading(user_book)
  return self.settings:readSetting(SETTING.AUTO_READING) == true
      and (user_book == nil or user_book.status_id == HARDCOVER.STATUS.TO_READ)
end

function PendingProgress:updateProgress(book, user_book, page)
  if not user_book or user_book.status_id ~= HARDCOVER.STATUS.READING then
    if not self:canStartReading(user_book) then
      return
    end

    user_book = Api:updateUserBook(book.book_id, HARDCOVER.STATUS.READING,
      user_book and user_book.privacy_setting_id, book.edition_id)
    if not user_book then
      return
    end
  end

  local read = currentRead(user_book)
  if read then
    return Api:updatePage(read.id, read.edition_id, page, read.started_at)
  end

  return Api:createRead(user_book.id, book.edition_id or user_book.edition_id, page, os.date("%Y-%m-%d"))
end

-- returns true when there is nothing left to send
function PendingProgress:sendBook(book, pending, user_id)
  -- nil: not on the user's shelf, {}: request failed
  local user_book = Api:findUserBook(book.book_id, user_id)
  if user_book and not user_book.id then
    return false
  end

  if pending.page then
    local read = currentRead(user_book)

    -- progress only moves forward, so a stale page can't overwrite progress made on another device
    if not read or (read.progress_pages or 0) < pending.page then
      local result = self:updateProgress(book, user_book, pending.page)
      if result then
        user_book = result
      elseif (user_book and user_book.status_id == HARDCOVER.STATUS.READING) or self:canStartReading(user_book) then
        return false
      end
    end
  end

  if pending.status and (not user_book or user_book.status_id ~= pending.status) then
    return Api:updateUserBook(book.book_id, pending.status,
      user_book and user_book.privacy_setting_id, book.edition_id) ~= nil
  end

  return true
end

-- open_filename: only its status is sent, its page is left to the regular page updates
function PendingProgress:send(open_filename)
  local user_id

  for filename, book in pairs(self.settings:readSetting("books") or {}) do
    local pending = book.pending_progress
    local status_only = filename == open_filename

    if pending and (pending.status or not status_only) then
      if pending.book_id ~= book.book_id or pending.edition_id ~= book.edition_id
          or not self.settings:fileSyncEnabled(filename) then
        self:clear(filename)
      else
        user_id = user_id or User:getId()
        local keys = status_only and { "status" } or nil
        if self:sendBook(book, status_only and { status = pending.status } or pending, user_id) then
          self:clear(filename, keys)
        end
      end
    end
  end
end

return PendingProgress
