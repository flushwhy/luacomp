local text = io.read("*a") or ""
local headings, links, words = {}, 0, 0

for line in string.gmatch(text, "[^\n]+") do
  local marks, title = string.match(line, "^(#+)%s+(.+)$")
  if marks then
    headings[#headings + 1] = { #marks, string.gsub(title, "%s+$", "") }
  end
  for _, url in string.gmatch(line, "%[([^%]]+)%]%(([^%)]+)%)") do
    links = links + 1
  end
  for _ in string.gmatch(line, "[^%s]+") do
    words = words + 1
  end
end

print("OUTLINE")
for _, heading in ipairs(headings) do
  print(string.rep("  ", heading[1] - 1) .. heading[2])
end
print(string.format("headings %d   links %d   words %d", #headings, links, words))
