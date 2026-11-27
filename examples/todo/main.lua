local args = {}
local count = 0
while arg[count + 1] ~= nil do
  count = count + 1
  args[count] = arg[count]
end

local tasks = {}
local position = 1
while position <= count do
  local command = args[position]
  if command == "add" then
    local words = {}
    position = position + 1
    while position <= count and args[position] ~= "add" and args[position] ~= "list" and args[position] ~= "done" do
      words[#words + 1] = args[position]
      position = position + 1
    end
    local text = table.concat(words, " ")
    if text == "" then
      print("add needs a task")
      os.exit(1)
    end
    tasks[#tasks + 1] = { text = text, done = false }
    print("added: " .. text)
  elseif command == "done" then
    local number = tonumber(args[position + 1]) or 0
    number = math.floor(number)
    position = position + 2
    if number < 1 or not tasks[number] then
      print("done needs a task number from this run")
      os.exit(1)
    end
    tasks[number].done = true
    print("done: " .. tasks[number].text)
  elseif command == "list" then
    position = position + 1
    if #tasks == 0 then
      print("no tasks")
    else
      for i, task in ipairs(tasks) do
        local mark = " "
        if task.done then mark = "x" end
        print(string.format("%2d  [%s] %s", i, mark, task.text))
      end
    end
  else
    print("usage: todo add <task> | done <n> | list")
    os.exit(1)
  end
end

if count == 0 then print("usage: todo add <task> | done <n> | list") end
