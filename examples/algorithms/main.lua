local function sieve(limit)
  local flags = {}
  for i = 2, limit do flags[i] = true end
  local primes = {}
  for i = 2, limit do
    if flags[i] then
      primes[#primes + 1] = i
      local multiple = i + i
      while multiple <= limit do
        flags[multiple] = false
        multiple = multiple + i
      end
    end
  end
  return primes
end

local function sort_numbers(values)
  local stack = { { 1, #values } }
  while #stack > 0 do
    local part = table.remove(stack)
    local lo, hi = part[1], part[2]
    if lo < hi then
      local pivot = values[math.floor((lo + hi) / 2)]
      local left, right = lo, hi
      while left <= right do
        while values[left] < pivot do left = left + 1 end
        while values[right] > pivot do right = right - 1 end
        if left <= right then
          local tmp = values[left]
          values[left] = values[right]
          values[right] = tmp
          left = left + 1
          right = right - 1
        end
      end
      if lo < right then stack[#stack + 1] = { lo, right } end
      if left < hi then stack[#stack + 1] = { left, hi } end
    end
  end
end

math.randomseed(os.time())
local started = os.clock()
local primes = sieve(20000)
local after_sieve = os.clock()

local values = {}
for i = 1, 3000 do values[i] = math.random(1, 100000) end
sort_numbers(values)
local after_sort = os.clock()

local bad = 0
for i = 2, #values do
  if values[i] < values[i - 1] then bad = bad + 1 end
end

print(string.format("SIEVE  primes <= 20000: %d, first %d, last %d (%.3fs)",
  #primes, primes[1], primes[#primes], after_sieve - started))
print(string.format("SORT   %d numbers, %d out-of-order pairs (%.3fs)",
  #values, bad, after_sort - after_sieve))
