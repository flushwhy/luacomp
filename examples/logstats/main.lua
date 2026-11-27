local levels = { "INFO", "WARN", "ERROR", "DEBUG" }
local counts, sources = {}, {}

local text = io.read("*a") or ""
for line in string.gmatch(text, "[^\n]+") do
  line = string.gsub(line, "%s+$", "")
  for _, level in ipairs(levels) do
    if string.find(line, level, 1, true) then
      counts[level] = (counts[level] or 0) + 1
      local source = string.match(line, "%[(%w+)%]")
      if source then sources[source] = (sources[source] or 0) + 1 end
      break
    end
  end
end

print("LOG REPORT")
local rows = {}
for _, level in ipairs(levels) do
  rows[#rows + 1] = { level, counts[level] or 0 }
end
table.sort(rows, function(a, b) return a[2] > b[2] end)
for _, row in ipairs(rows) do
  print(string.format("%-8s %4d", row[1], row[2]))
end

local by_source = {}
for name, n in pairs(sources) do
  by_source[#by_source + 1] = { name, n }
end
table.sort(by_source, function(a, b) return a[2] > b[2] end)
print("BY SOURCE")
for _, row in ipairs(by_source) do
  print(string.format("%-12s %4d", row[1], row[2]))
end
