-- Local save and replay storage for Powderline. Decoded data is memoized until
-- the next write, so HUD reads never reopen or reparse the file every frame.

local save = {}

local default_path = os.getenv("POWDERLINE_SAVE_PATH") or "powderline.save"
local cached_path = nil
local cached_data = nil

save.read_count = 0
save.write_count = 0

local function empty_data()
  return { best = 0, runs = 0, last = 0, replay = {} }
end

local function copy_data(source)
  local copy = empty_data()
  copy.best = source.best or 0
  copy.runs = source.runs or 0
  copy.last = source.last or 0
  for index = 1, #source.replay do
    local frame = source.replay[index]
    copy.replay[index] = {
      mask = frame.mask or 0,
      aim_x = frame.aim_x or 0,
      aim_y = frame.aim_y or 0,
      affix = frame.affix or 0,
    }
  end
  return copy
end

-- Signed aim coordinates need the optional minus sign; plain %d+ silently
-- turns -120 into 120 and breaks replay determinism.
local function parse_frame(line)
  local values = {}
  for value in string.gmatch(line, "%-?%d+") do
    values[#values + 1] = tonumber(value)
  end
  if #values < 3 then return nil end
  return {
    mask = values[1],
    aim_x = values[2],
    aim_y = values[3],
    affix = values[4] or 0,
  }
end

local function decode(text)
  local data = empty_data()
  for line in string.gmatch(text or "", "[^\r\n]+") do
    local key, value = string.match(line, "^(%a+)=(%-?%d+)$")
    if key then
      data[key] = tonumber(value)
    else
      local frame = parse_frame(line)
      if frame then data.replay[#data.replay + 1] = frame end
    end
  end
  return data
end

local function load(path)
  path = path or default_path
  if cached_path == path and cached_data then return cached_data end

  save.read_count = save.read_count + 1
  cached_path = path
  local file = io.open(path, "r")
  if not file then
    cached_data = empty_data()
    return cached_data
  end

  local text = file:read("*a")
  file:close()
  cached_data = decode(text)
  return cached_data
end

local function write_data(path, data)
  path = path or default_path
  local lines = {
    "best=" .. math.floor(data.best or 0),
    "runs=" .. math.floor(data.runs or 0),
    "last=" .. math.floor(data.last or 0),
  }
  for index = 1, #data.replay do
    local frame = data.replay[index]
    lines[#lines + 1] = string.format("frame %d %d %d %d",
      math.floor(frame.mask or 0), math.floor(frame.aim_x or 0),
      math.floor(frame.aim_y or 0), math.floor(frame.affix or 0))
  end

  local file, message = io.open(path, "w")
  if not file then return false, message end
  file:write(table.concat(lines, "\n"), "\n")
  file:close()

  save.write_count = save.write_count + 1
  cached_path = nil
  cached_data = nil
  return true
end

function save.path()
  return default_path
end

function save.set_path(path)
  default_path = path
  cached_path = nil
  cached_data = nil
end

function save.invalidate()
  cached_path = nil
  cached_data = nil
end

function save.reset_counters()
  save.read_count = 0
  save.write_count = 0
end

function save.best(path)
  return load(path).best or 0
end

function save.history_count(path)
  return load(path).runs or 0
end

function save.replay_write(path, frames)
  local data = copy_data(load(path))
  data.replay = {}
  for index = 1, #frames do
    local frame = frames[index]
    data.replay[index] = {
      mask = frame.mask or 0,
      aim_x = frame.aim_x or 0,
      aim_y = frame.aim_y or 0,
      affix = frame.affix or 0,
    }
  end
  return write_data(path, data)
end

function save.replay_read(path)
  local data = copy_data(load(path))
  return data.replay, #data.replay
end

-- One read and one write at run end: history, best score, and replay frames
-- are all committed together.
function save.finish_run(path, summary)
  local data = load(path)
  local score = math.floor(summary.score or 0)
  data.best = math.max(data.best or 0, score)
  data.runs = (data.runs or 0) + 1
  data.last = score
  data.replay = {}
  local frames = summary.frames or {}
  for index = 1, #frames do
    local frame = frames[index]
    data.replay[index] = {
      mask = frame.mask or 0,
      aim_x = frame.aim_x or 0,
      aim_y = frame.aim_y or 0,
      affix = frame.affix or 0,
    }
  end
  return write_data(path, data)
end

return save
