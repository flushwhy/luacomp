local function calculate(limit)
    local total = 0

    for i = 1, limit do
        total = total + i
    end

    return total
end

print(calculate(1000000))
