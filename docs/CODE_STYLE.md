# Code style

These rules reduce lookalike symbols and dense lines so source is easier to scan, including for dyslexic readers. Apply them to new code and to code you are already changing. They are not a reason to rewrite untouched files.

## Names

- Prefer descriptive names over lookalike short names: `index`, `limit`, `element`, `candidate`, `previous`, `source_path`, `output_path`.
- Never use standalone `I`, `l`, `O`, or `0` as identifiers. Write `line`, `byte_value`, `index`, or another word that says what the value means.
- Keep names distinct at a glance: prefer `source`/`destination` over `s`/`d`, and avoid names that differ only by case or one stroke.
- A short name is acceptable only when the scope is tiny and the meaning is unmistakable. Expand it when the scope grows.

## Layout and flow

- Put a blank line between distinct phases, such as parse, validate, and emit, or open, transform, and close.
- Keep lines moderate, around 100 columns or fewer. Wrap earlier if the line requires mental backtracking.
- Keep expressions shallow. Bind an intermediate result to a descriptive name instead of nesting calls, conditionals, and matches several levels deep.
- Keep guard checks early and visible. Add a short comment when a check protects an invariant, an encoding, an ordering, or a fallback. Do not comment the obvious.

## Scope and safety

- Do not mass-rename untouched code. Small, mechanical cleanup in a file you are already editing is welcome.
- Readability changes must not add work to compiled hot paths. Renaming, formatting, and commenting are fine; avoid new branches, allocations, indirections, or repeated work in runtime code and generated code.
- A style-only edit must leave behavior and performance unchanged. If a change affects either, keep it in a separate functional commit.

## Example

```ocaml
(* Hard to scan: *)
let rec go i = i + m <= n && (String.sub s i m = sub || go (i + 1))

(* Clearer: *)
let rec matches_at offset =
  offset + needle_length <= text_length
  && (String.sub text offset needle_length = needle || matches_at (offset + 1))
```

The clearer version says what each length and offset means, and the guarded bound sits on its own line.
