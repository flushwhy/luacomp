from pathlib import Path

count = 2000
floor_size = 100
kinds = ("ruin", "moss", "forge", "void")
out = Path(__file__).with_name("world.lua")

lines = ["local world = {}", "world.rooms = {"]
for i in range(1, count + 1):
    floor = (i - 1) // floor_size + 1
    slot = (i - 1) % floor_size + 1
    north = i - 1 if slot > 1 else 0
    south = i + 1 if slot < floor_size and i < count else 0
    east = i + floor_size if i + floor_size <= count else 0
    west = i - floor_size if i > floor_size else 0
    gate = (floor * floor_size) + 1 if floor * floor_size < count else 0
    kind = kinds[i % len(kinds)]
    enemies = i % 4
    loot = i % 3 + 1
    lines.append(
        f'  {{ id={i}, floor={floor}, name="{kind} hall {i}", kind="{kind}", '
        f'enemies={enemies}, loot={loot}, north={north}, south={south}, '
        f'east={east}, west={west}, gate={gate} }},'
    )
lines += ["}", "return world", ""]
out.write_text("\n".join(lines), encoding="utf-8")
print(f"{out.name}: {count} rooms, {out.stat().st_size} bytes")
