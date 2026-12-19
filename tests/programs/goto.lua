-- backward goto: a simple loop
local i, total = 1, 0
::again::
total = total + i
i = i + 1
if i <= 5 then goto again end
print(total)

-- forward goto skipping statements
do
  goto skip
  print("never")
  ::skip::
  print("skipped")
end

-- continue idiom: label at end of loop body
for j = 1, 6 do
  if j % 2 == 0 then goto continue end
  print("odd", j)
  ::continue::
end

-- jumping out of nested blocks
do
  do
    do
      goto out
    end
  end
  print("inner never")
  ::out::
  print("out")
end

-- label at end of block is allowed even with locals after the goto
do
  goto finish
  local unused = 99
  ::finish::
end
print("done")
