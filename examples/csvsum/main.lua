local totals, counts = {}, {}

local text = io.read("*a") or ""
for line in string.gmatch(text, "[^\n]+") do
  line = string.gsub(line, "%s+$", "")
  local category, amount = string.match(line, "^([^,]+),([%-]?%d+%.?%d*)$")
  if category and amount then
    category = string.gsub(category, "^%s+", "")
    category = string.gsub(category, "%s+$", "")
    if category ~= "category" then
      totals[category] = (totals[category] or 0) + tonumber(amount)
      counts[category] = (counts[category] or 0) + 1
    end
  end
end

local rows = {}
for name, n in pairs(counts) do
  rows[#rows + 1] = { name, n, totals[name] }
end
table.sort(rows, function(a, b) return a[3] > b[3] end)

print(string.format("%-14s %5s %12s", "CATEGORY", "ROWS", "TOTAL"))
for _, row in ipairs(rows) do
  print(string.format("%-14s %5d %12.2f", row[1], row[2], row[3]))
end
